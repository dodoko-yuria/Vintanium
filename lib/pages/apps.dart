import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/utils/string_utils.dart';
import 'package:obtainium/components/category_editor.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/utils/locale_utils.dart';
import 'package:obtainium/main.dart';
import 'package:obtainium/pages/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/nav_helper.dart';
import 'package:obtainium/utils/app_list_selection.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

class AppsPage extends StatefulWidget {
  const AppsPage({
    super.key,
    this.onAppSelected,
    this.selectedAppId,
    this.onSelectionChanged,
    this.showSettingsButton = true,
    this.classicPhoneLayout = false,
    this.isActive = true,
  });

  /// In a two-pane layout, called when the user taps an app (instead of pushing
  /// an [AppPage] route). In single-pane mode this is null and taps push a
  /// route as usual.
  final void Function(String appId)? onAppSelected;

  /// The app currently shown in the detail pane (two-pane), used to highlight
  /// the tile.
  final String? selectedAppId;

  /// Called whenever the set of selected app ids changes (e.g. when the user
  /// toggles a row or clears the selection), reporting whether any apps are now
  /// selected. The parent shell uses this to morph the FAB between "Add" and
  /// "Actions".
  final void Function(bool hasSelection)? onSelectionChanged;
  final bool showSettingsButton;
  final bool classicPhoneLayout;
  final bool isActive;

  @override
  State<AppsPage> createState() => AppsPageState();
}

class AppsPageState extends State<AppsPage> {
  late final AppsProvider appsProvider;
  late final SettingsProvider settingsProvider;
  bool _providersInitialized = false;
  bool _autoRefreshTriggered = false;

  AppsFilter filter = AppsFilter();
  final AppsFilter neutralFilter = AppsFilter();
  Set<String> selectedAppIds = {};
  Set<String?> collapsedGroups = {};
  bool _selectionMode = false;
  bool _collapseStateInitDone = false;
  bool _selectionPruneScheduled = false;
  bool _classicSelectionIntent = false;
  bool _searchExpanded = false;

  final FocusNode _searchFocus = FocusNode();
  final TextEditingController searchController = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final GlobalKey<RefreshIndicatorState> refreshIndicatorKey =
      GlobalKey<RefreshIndicatorState>();

  final AppSearchDebouncer _searchDebounce = AppSearchDebouncer();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_providersInitialized) {
      appsProvider = context.read<AppsProvider>();
      settingsProvider = context.read<SettingsProvider>();
      _providersInitialized = true;
    }
    if (!_autoRefreshTriggered &&
        !appsProvider.loadingApps &&
        appsProvider.apps.isNotEmpty &&
        settingsProvider.checkJustStarted() &&
        settingsProvider.checkOnStart) {
      _autoRefreshTriggered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        refreshIndicatorKey.currentState?.show();
      });
    }
  }

  @override
  void didUpdateWidget(covariant AppsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive && !widget.isActive) {
      _applyPendingSearch();
      _searchFocus.unfocus();
    }
  }

  @override
  void dispose() {
    _searchDebounce.cancel();
    _searchFocus.dispose();
    scrollController.dispose();
    searchController.dispose();
    super.dispose();
  }

  void clearSelected() {
    _classicSelectionIntent = false;
    selectedAppIds.clear();
    setState(() {});
    widget.onSelectionChanged?.call(selectedAppIds.isNotEmpty);
  }

  void clearSelectionForNavigation() {
    if (_selectionMode) {
      toggleSelectionMode();
    } else if (selectedAppIds.isNotEmpty || _classicSelectionIntent) {
      clearSelected();
    }
  }

  void selectThese(List<App> apps) {
    if (selectedAppIds.isEmpty && apps.isNotEmpty) {
      for (var a in apps) {
        selectedAppIds.add(a.id);
      }
      if (widget.classicPhoneLayout) _classicSelectionIntent = true;
      if (settingsProvider.isTV) settingsProvider.selectionClick();
      setState(() {
        // On TV the selection is only visible in selection mode, so entering
        // it here keeps "select all" from looking like a no-op.
        if (settingsProvider.isTV) _selectionMode = true;
      });
      widget.onSelectionChanged?.call(selectedAppIds.isNotEmpty);
    }
  }

  void toggleAppSelected(App app) {
    if (selectedAppIds.contains(app.id)) {
      selectedAppIds.remove(app.id);
    } else {
      selectedAppIds.add(app.id);
    }
    if (widget.classicPhoneLayout) {
      _classicSelectionIntent = selectedAppIds.isNotEmpty;
    }
    setState(() {});
    widget.onSelectionChanged?.call(selectedAppIds.isNotEmpty);
  }

  /// Enters or leaves TV multi-select mode. While active, selecting a tile
  /// toggles it instead of opening its details, and the checkboxes become
  /// visible. Leaving the mode clears the selection.
  void toggleSelectionMode() {
    settingsProvider.selectionClick();
    setState(() {
      _selectionMode = !_selectionMode;
      if (!_selectionMode) selectedAppIds.clear();
    });
    widget.onSelectionChanged?.call(selectedAppIds.isNotEmpty);
  }

  List<AppInMemory> getFilteredAndSortedApps(
    List<AppInMemory> listedApps,
    Set<String> existingUpdates,
  ) {
    var result = AppListBuilder.filter(listedApps, filter, settingsProvider);
    result = AppListBuilder.sort(
      result,
      settingsProvider.sortColumn,
      settingsProvider.sortOrder,
    );
    result = AppListBuilder.reorder(
      result,
      settingsProvider.pinUpdates,
      settingsProvider.buryNonInstalled,
      existingUpdates,
    );
    return result;
  }

  (List<String>, List<String>, List<String>) _computeUpdateIdSets(
    AppsProvider appsProvider,
    Set<String> existingUpdates,
    Set<String> targetIds,
  ) {
    var existingUpdateIdsAllOrSelected =
        existingUpdates.where(targetIds.contains).toList();
    var newInstallIdsAllOrSelected = appsProvider
        .findAppIdsWithPendingUpdates(nonInstalledOnly: true)
        .where(targetIds.contains)
        .toList();

    final List<String> trackOnlyUpdateIdsAllOrSelected = [];
    for (var id in existingUpdateIdsAllOrSelected) {
      if (appsProvider.apps[id]!.app.settings.getBool('trackOnly')) {
        trackOnlyUpdateIdsAllOrSelected.add(id);
      }
    }
    for (var id in newInstallIdsAllOrSelected) {
      if (appsProvider.apps[id]!.app.settings.getBool('trackOnly') &&
          !trackOnlyUpdateIdsAllOrSelected.contains(id)) {
        trackOnlyUpdateIdsAllOrSelected.add(id);
      }
    }
    existingUpdateIdsAllOrSelected = existingUpdateIdsAllOrSelected
        .where((id) => !trackOnlyUpdateIdsAllOrSelected.contains(id))
        .toList();
    newInstallIdsAllOrSelected = newInstallIdsAllOrSelected
        .where((id) => !trackOnlyUpdateIdsAllOrSelected.contains(id))
        .toList();

    return (
      existingUpdateIdsAllOrSelected,
      newInstallIdsAllOrSelected,
      trackOnlyUpdateIdsAllOrSelected,
    );
  }

  (Map<String?, List<int>>, List<String?>) _buildGroups(
    List<AppInMemory> listedApps,
    String groupBy,
    SourceProvider sourceProvider,
  ) {
    final grouped = <String?, List<int>>{};
    if (groupBy == GroupByMode.category.name) {
      for (var i = 0; i < listedApps.length; i++) {
        final app = listedApps[i];
        if (app.app.categories.isEmpty) {
          grouped.putIfAbsent(null, () => []).add(i);
        } else {
          for (final cat in app.app.categories) {
            grouped.putIfAbsent(cat, () => []).add(i);
          }
        }
      }
    } else if (groupBy == GroupByMode.source.name) {
      final sourceNames = {
        for (final s in sourceProvider.sources) s.sourceIdentifier: s.name,
      };
      for (var i = 0; i < listedApps.length; i++) {
        final label =
            sourceNames[listedApps[i].sourceType] ??
            listedApps[i].sourceType ??
            tr('noSource');
        grouped.putIfAbsent(label, () => []).add(i);
      }
    }
    final listedGroups = grouped.keys.toList();
    listedGroups.sort((a, b) {
      if (a == null && b == null) return 0;
      if (a == null) return 1;
      if (b == null) return -1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return (grouped, listedGroups);
  }

  Future<List<App>> refresh() {
    settingsProvider.lightImpact();
    setState(() {});
    final ctx = context;
    final np = context.read<NotificationsProvider>();
    return appsProvider
        .checkUpdates(forceAll: true)
        .then((updates) {
          unawaited(
            clearStaleUpdateNotification(
              np,
              appsProvider.findAppIdsWithPendingUpdates(installedOnly: true),
            ),
          );
          return updates;
        })
        .catchError((e) {
          if (ctx.mounted) {
            showError(e is CheckUpdatesException ? e.errors : e, ctx);
          }
          return <App>[];
        })
        .whenComplete(() {
          if (mounted) {
            setState(() {});
          }
        });
  }

  VoidCallback? massObtainCallback(
    BuildContext context,
    List<String> existingUpdateIdsAllOrSelected,
    List<String> newInstallIdsAllOrSelected,
    List<String> trackOnlyUpdateIdsAllOrSelected,
  ) {
    return appsProvider.areDownloadsRunning() ||
            (existingUpdateIdsAllOrSelected.isEmpty &&
                newInstallIdsAllOrSelected.isEmpty &&
                trackOnlyUpdateIdsAllOrSelected.isEmpty)
        ? null
        : () {
            settingsProvider.heavyImpact();
            if (settingsProvider.skipBulkUpdateConfirmation) {
              // The setting is "skip update/install confirmation dialog", so
              // new installs must be included too, not only updates.
              final ids = <String>{
                ...existingUpdateIdsAllOrSelected,
                ...newInstallIdsAllOrSelected,
                ...trackOnlyUpdateIdsAllOrSelected,
              };
              _obtainApps(ids.toList(), context);
            } else {
              _showObtainDialog(
                context,
                existingUpdateIdsAllOrSelected,
                newInstallIdsAllOrSelected,
                trackOnlyUpdateIdsAllOrSelected,
              );
            }
          };
  }

  void _obtainApps(List<String> selectedIds, BuildContext context) {
    if (selectedIds.isEmpty) return;
    unawaited(
      appsProvider
          .downloadAndInstallLatestApps(
            selectedIds,
            appNavigatorKey.currentContext,
          )
          .then((value) {
            if (value.isNotEmpty) {
              if (context.mounted) {
                showMessage(tr('appsUpdated'), context);
                final np = context.read<NotificationsProvider>();
                np.cancel(updateNotificationId);
                np.cancel(
                  SilentUpdateAttemptNotification([], id: value[0].hashCode).id,
                );
              }
            }
          })
          .catchError((e) {
            if (context.mounted) showError(e, context);
          }),
    );
  }

  void _showObtainDialog(
    BuildContext context,
    List<String> existingUpdateIds,
    List<String> newInstallIds,
    List<String> trackOnlyUpdateIds,
  ) {
    final totalApps =
        existingUpdateIds.length +
        newInstallIds.length +
        trackOnlyUpdateIds.length;
    showDialog<Set<String>>(
      context: context,
      builder: (BuildContext ctx) {
        return _BulkUpdateDialog(
          existingUpdateIds: existingUpdateIds,
          newInstallIds: newInstallIds,
          trackOnlyUpdateIds: trackOnlyUpdateIds,
          totalApps: totalApps,
          apps: appsProvider.apps,
        );
      },
    ).then((selectedIds) {
      if (selectedIds != null) {
        if (!context.mounted) return;
        _obtainApps(selectedIds.toList(), context);
      }
    });
  }

  void _applyPendingSearch() {
    _searchDebounce.cancel();
    filter.nameFilter = searchController.text;
  }

  Future<void> showFilterDialog(BuildContext context) async {
    _applyPendingSearch();
    if (mounted) setState(() {});
    var pendingCategories = {...filter.categoryFilter};
    Map<String, dynamic> values = filter.toFormValuesMap();
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext ctx) {
        final vals = filter.toFormValuesMap();
        return TvInitialFocus(
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('filterApps'),
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    GeneratedForm(
                      tileMode: true,
                      items: [
                        [
                          GeneratedFormTextField(
                            'appName',
                            label: tr('appName'),
                            required: false,
                            value: vals['appName'],
                          ),
                        ],
                        [
                          GeneratedFormTextField(
                            'author',
                            label: tr('author'),
                            required: false,
                            value: vals['author'],
                          ),
                        ],
                        [
                          GeneratedFormTextField(
                            'appId',
                            label: tr('appId'),
                            required: false,
                            value: vals['appId'],
                          ),
                        ],
                        [
                          GeneratedFormSwitch(
                            'upToDateApps',
                            label: tr('upToDateApps'),
                            value: vals['upToDateApps'],
                          ),
                        ],
                        [
                          GeneratedFormSwitch(
                            'nonInstalledApps',
                            label: tr('nonInstalledApps'),
                            value: vals['nonInstalledApps'],
                          ),
                        ],
                        [
                          GeneratedFormDropdown(
                            'sourceFilter',
                            label: tr('appSource'),
                            value: filter.sourceFilter,
                            [
                              MapEntry('', tr('none')),
                              ...ctx.read<SourceProvider>().sources.map(
                                (e) => MapEntry(e.sourceIdentifier, e.name),
                              ),
                            ],
                          ),
                        ],
                      ],
                      onValueChanges: (v, valid, isBuilding) {
                        values = v;
                      },
                    ),
                    const SizedBox(height: 16),
                    CategorySelector(
                      selected: {...filter.categoryFilter},
                      allowCreate: false,
                      onChanged: (categories) {
                        pendingCategories = categories;
                      },
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: Text(tr('cancel')),
                        ),
                        const SizedBox(width: AppSpacings.elementGap),
                        FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(true),
                          child: Text(tr('continue')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (result == true) {
      _searchDebounce.cancel();
      filter.setFormValuesFromMap(values);
      filter.categoryFilter = pendingCategories;
      // Keep the search bar in sync with the name filter the dialog just set,
      // otherwise it shows stale text and the next keystroke overwrites it.
      if (searchController.text != filter.nameFilter) {
        searchController.text = filter.nameFilter;
      }
      if (mounted) setState(() {});
    }
  }

  void onSearchChanged(String value) {
    _searchDebounce.schedule(value, (value) {
      filter.nameFilter = value;
      if (mounted) setState(() {});
    });
  }

  void clearSearchAndFilter() {
    _searchDebounce.cancel();
    filter = AppsFilter();
    searchController.clear();
    if (widget.classicPhoneLayout) {
      _searchExpanded = false;
      _searchFocus.unfocus();
    }
    setState(() {});
  }

  Future<void> Function() launchCategorizeDialogCallback(
    BuildContext context,
    Set<App> selectedApps,
  ) {
    return () async {
      try {
        Set<String>? preselected;
        var showPrompt = false;
        for (var element in selectedApps) {
          final currentCats = element.categories.toSet();
          if (preselected == null) {
            preselected = currentCats;
          } else {
            if (!settingsProvider.setEqual(currentCats, preselected)) {
              showPrompt = true;
              break;
            }
          }
        }
        var cont = true;
        if (showPrompt) {
          cont = await showContinueCancelDialog(
            context,
            title: tr('categorize'),
            message: tr('selectedCategorizeWarning'),
          );
        }
        if (cont && context.mounted) {
          var pendingCategories = !showPrompt
              ? (preselected ?? <String>{})
              : <String>{};
          var categoriesChanged = false;
          await showDialog<Map<String, dynamic>?>(
            context: context,
            builder: (BuildContext ctx) {
              return GeneratedFormModal(
                title: tr('categorize'),
                items: const [],
                initValid: true,
                singleNullReturnButton: tr('continue'),
                additionalWidgets: [
                  CategorySelector(
                    selected: !showPrompt ? (preselected ?? {}) : {},
                    onChanged: (categories) {
                      pendingCategories = categories;
                      categoriesChanged = true;
                    },
                  ),
                ],
              );
            },
          );
          if (categoriesChanged) {
            final categories = pendingCategories.toList();
            // Persist only the category change against the latest app data, so
            // a concurrent update check isn't clobbered by the stale snapshot
            // captured when the sheet opened.
            final changed = selectedApps
                .map((e) => appsProvider.apps[e.id]?.app)
                .whereType<App>()
                .map((a) => a.copyWith(categories: categories))
                .toList();
            unawaited(appsProvider.saveApps(changed));
            if (mounted) clearSelected();
          }
        }
      } catch (err) {
        if (context.mounted) showError(err, context);
      }
    };
  }

  Future<void> showMassMarkDialog(
    BuildContext context,
    Set<App> selectedApps,
  ) async {
    try {
      final confirmed = await showConfirmDialog(
        context,
        title: tr(
          'markXSelectedAppsAsUpdated',
          args: [selectedAppIds.length.toString()],
        ),
        content: Text(
          tr('onlyWorksWithNonVersionDetectApps'),
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontStyle: FontStyle.italic,
          ),
        ),
        autofocusConfirm: context.read<SettingsProvider>().isTV,
      );
      if (!confirmed) return;
      settingsProvider.selectionClick();
      // Re-read the current app data so marking updated doesn't overwrite
      // fields a concurrent update check may have refreshed.
      final changed = <App>[];
      for (final selected in selectedApps) {
        final current = appsProvider.apps[selected.id]?.app;
        if (current == null) continue;
        changed.add(
          current.installedVersion != null &&
                  !appsProvider.isVersionDetectionPossible(
                    appsProvider.apps[current.id],
                  )
              ? current.copyWith(installedVersion: current.latestVersion)
              : current,
        );
      }
      unawaited(appsProvider.saveApps(changed));
    } catch (e) {
      if (context.mounted) showError(e, context);
    }
  }

  void pinSelectedApps(Set<App> selectedApps) {
    // Base the target pin state on the latest data, and copy it onto the latest
    // app objects so a concurrent update check isn't clobbered.
    final current = selectedApps
        .map((e) => appsProvider.apps[e.id]?.app)
        .whereType<App>()
        .toList();
    if (current.isEmpty) return;
    final pinStatus = current.every((a) => !a.pinned);
    unawaited(
      appsProvider.saveApps(
        current.map((a) => a.copyWith(pinned: pinStatus)).toList(),
      ),
    );
  }

  void setSelectedAppsDisabled(Set<App> selectedApps, bool disabled) {
    final current = selectedApps
        .map((e) => appsProvider.apps[e.id]?.app)
        .whereType<App>()
        .toList();
    if (current.isEmpty) return;
    unawaited(
      appsProvider.saveApps(
        current.map((a) => a.copyWith(disabled: disabled)).toList(),
      ),
    );
  }

  /// Splits [apps] into existing updates, new installs, and track-only
  /// updates. Track-only apps never appear in the other two groups.
  (List<String>, List<String>, List<String>) _classifyForUpdate(
    Iterable<App> apps,
  ) {
    final existingUpdateIds = <String>[];
    final newInstallIds = <String>[];
    final trackOnlyUpdateIds = <String>[];
    for (final app in apps) {
      if (app.disabled) continue;
      final trackOnly = app.settings.getBool('trackOnly');
      if (trackOnly) {
        if (isAppUpdateable(app, settingsProvider)) {
          trackOnlyUpdateIds.add(app.id);
        }
      } else if (app.installedVersion == null) {
        newInstallIds.add(app.id);
      } else if (isAppUpdateable(app, settingsProvider)) {
        existingUpdateIds.add(app.id);
      }
    }
    return (existingUpdateIds, newInstallIds, trackOnlyUpdateIds);
  }

  void showMoreOptionsBottomSheet(
    BuildContext context,
    Set<App> selectedApps, {
    bool classic = false,
  }) {
    final isPinned = selectedApps.where((e) => e.pinned).isNotEmpty;
    final isDisabled = selectedApps.where((e) => e.disabled).isNotEmpty;

    final (existingUpdateIds, newInstallIds, trackOnlyUpdateIds) =
        _classifyForUpdate(selectedApps);
    final hasObtainActions =
        existingUpdateIds.isNotEmpty ||
        newInstallIds.isNotEmpty ||
        trackOnlyUpdateIds.isNotEmpty;
    final (mainUpdates, mainInstalls, mainTrackOnly) = _computeUpdateIdSets(
      appsProvider,
      appsProvider.findAppIdsWithPendingUpdates(installedOnly: true).toSet(),
      selectedApps.map((app) => app.id).toSet(),
    );
    bool sameIds(List<String> a, List<String> b) =>
        a.length == b.length && a.toSet().containsAll(b);
    final duplicateObtain = classic &&
        sameIds(existingUpdateIds, mainUpdates) &&
        sameIds(newInstallIds, mainInstalls) &&
        sameIds(trackOnlyUpdateIds, mainTrackOnly);

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (BuildContext ctx) {
        Widget optionTile({
          required IconData icon,
          required String label,
          required VoidCallback? onTap,
        }) => ActionListTile(
          icon: icon,
          label: label,
          onTap: onTap,
          autoPop: true,
        );

        return TvInitialFocus(
          child: SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!classic) optionTile(
                    icon: Icons.delete_outline,
                    label: tr('remove'),
                    onTap: () {
                      appsProvider.removeAppsWithModal(
                        context,
                        selectedApps.toList(),
                      );
                    },
                  ),
                  if (!classic) optionTile(
                    icon: Icons.category_outlined,
                    label: tr('categorize'),
                    onTap: launchCategorizeDialogCallback(
                      context,
                      selectedApps,
                    ),
                  ),
                  optionTile(
                    icon: isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                    label: isPinned ? tr('unpinFromTop') : tr('pinToTop'),
                    onTap: () {
                      settingsProvider.selectionClick();
                      pinSelectedApps(selectedApps);
                    },
                  ),
                  optionTile(
                    icon: isDisabled
                        ? Icons.play_arrow_rounded
                        : Icons.block_outlined,
                    label: isDisabled ? tr('enableApp') : tr('disableApp'),
                    onTap: () {
                      settingsProvider.selectionClick();
                      setSelectedAppsDisabled(selectedApps, !isDisabled);
                    },
                  ),
                  if (hasObtainActions && !duplicateObtain && !appsProvider.areDownloadsRunning())
                    optionTile(
                      icon: Icons.download_rounded,
                      label: tr('installUpdateSelectedApps'),
                      onTap: () {
                        settingsProvider.heavyImpact();
                        _showObtainDialog(
                          context,
                          existingUpdateIds,
                          newInstallIds,
                          trackOnlyUpdateIds,
                        );
                      },
                    ),
                  optionTile(
                    icon: Icons.share_outlined,
                    label: tr('shareSelectedAppURLs'),
                    onTap: () => shareAppURLs(selectedApps),
                  ),
                  optionTile(
                    icon: Icons.link_outlined,
                    label: tr('shareAppConfigLinks'),
                    onTap: () => shareConfigLinks(selectedApps),
                  ),
                  optionTile(
                    icon: Icons.file_download_outlined,
                    label: '${tr('share')} - ${tr('obtainiumExport')}',
                    onTap: () => shareExport(selectedApps),
                  ),
                  optionTile(
                    icon: Icons.download_outlined,
                    label: tr(
                      'downloadX',
                      args: [lowerCaseIfEnglish(tr('releaseAsset'))],
                    ),
                    onTap: () {
                      appsProvider
                          .downloadAppAssets(
                            selectedApps.map((e) => e.id).toList(),
                            context,
                          )
                          .catchError((e) {
                            if (context.mounted) showError(e, context);
                            return <String>[];
                          });
                    },
                  ),
                  optionTile(
                    icon: Icons.done_all,
                    label: tr('markSelectedAppsUpdated'),
                    onTap: appsProvider.areDownloadsRunning()
                        ? null
                        : () => showMassMarkDialog(context, selectedApps),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void shareAppURLs(Set<App> selectedApps) {
    final buf = StringBuffer();
    for (var a in selectedApps) {
      buf.writeln(a.url);
    }
    final urls = buf.toString().trimRight();
    unawaited(
      SharePlus.instance.share(
        ShareParams(text: urls, subject: 'Obtainium - ${tr('appsString')}'),
      ),
    );
  }

  void shareConfigLinks(Set<App> selectedApps) {
    final buf = StringBuffer();
    for (var a in selectedApps) {
      buf.writeln(
        'https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/${Uri.encodeComponent(jsonEncode({'id': a.id, 'url': a.url, 'author': a.author, 'name': a.name, 'preferredApkIndex': a.preferredApkIndex, 'additionalSettings': jsonEncode(a.additionalSettings), 'overrideSource': a.overrideSource}))}',
      );
    }
    unawaited(
      SharePlus.instance.share(
        ShareParams(
          text: buf.toString(),
          subject: 'Obtainium - ${tr('appsString')}',
        ),
      ),
    );
  }

  void shareExport(Set<App> selectedApps) {
    const encoder = JsonEncoder.withIndent('    ');
    final exportJSON = encoder.convert(
      appsProvider.generateExportJSON(
        appIds: selectedApps.map((e) => e.id).toList(),
        overrideExportSettings: 0,
      ),
    );
    final String fn =
        '${tr('obtainiumExportHyphenatedLowercase')}-${DateTime.now().toIso8601String().replaceAll(':', '-')}-count-${selectedApps.length}';
    final XFile f = XFile.fromData(
      Uint8List.fromList(utf8.encode(exportJSON)),
      mimeType: 'application/json',
      name: fn,
    );
    unawaited(
      SharePlus.instance.share(
        ShareParams(files: [f], fileNameOverrides: ['$fn.json']),
      ),
    );
  }

  void toggleGroupCollapse(String? group) {
    if (collapsedGroups.contains(group)) {
      collapsedGroups.remove(group);
    } else {
      collapsedGroups.add(group);
    }
    setState(() {});
  }

  Widget _buildTile(
    int index,
    BuildContext context,
    List<AppInMemory> listedApps,
    SettingsProvider settingsProvider,
    AppsProvider appsProvider, {
    BorderRadius? borderRadius,
    bool autofocus = false,
  }) {
    final aim = listedApps[index];
    final app = aim.app;
    return AppListTile(
      appInMemory: aim,
      settingsProvider: settingsProvider,
      appsProvider: appsProvider,
      borderRadius: borderRadius,
      multiSelected: selectedAppIds.contains(app.id),
      detailSelected: widget.selectedAppId == app.id,
      autofocus: autofocus && settingsProvider.isTV,
      selectionMode: _selectionMode,
      classicPhoneStyle: widget.classicPhoneLayout,
      onToggleSelected: () => toggleAppSelected(app),
      onTap: () {
        if (_selectionMode || selectedAppIds.isNotEmpty ||
            (widget.classicPhoneLayout && _classicSelectionIntent)) {
          toggleAppSelected(app);
        } else if (widget.onAppSelected != null) {
          widget.onAppSelected!(app.id);
        } else {
          NavHelper.pushAppPage(context, app.id);
        }
      },
    );
  }

  Widget _appTileCard(
    int index,
    BuildContext context,
    List<AppInMemory> listedApps,
    SettingsProvider settingsProvider,
    AppsProvider appsProvider,
  ) {
    if (widget.classicPhoneLayout) {
      return _buildTile(index, context, listedApps, settingsProvider, appsProvider);
    }
    return AppListRowCard(
      child: _buildTile(
        index,
        context,
        listedApps,
        settingsProvider,
        appsProvider,
        autofocus: index == 0,
        borderRadius: BorderRadius.circular(connectedTileBigRadius),
      ),
    );
  }

  Widget _getGroupCollapsibleTile(
    int index,
    BuildContext context,
    List<AppInMemory> listedApps,
    String groupBy,
    List<String?> listedGroups,
    Map<String?, List<int>> grouped,
    SettingsProvider settingsProvider,
    AppsProvider appsProvider,
  ) {
    final group = listedGroups[index];
    final appIndices = grouped[group] ?? [];
    final expanded = !collapsedGroups.contains(group);
    final title = groupBy == GroupByMode.source.name
        ? (group ?? tr('noSource'))
        : capitalizeFirst(group ?? tr('noCategory'));
    if (widget.classicPhoneLayout) {
      return Semantics(
        button: true,
        expanded: expanded,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => toggleGroupCollapse(group),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Icon(expanded ? Icons.expand_more : Icons.chevron_right),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    Text(appIndices.length.toString()),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return AppListGroupSection(
      title: title,
      expanded: expanded,
      appCount: appIndices.length,
      onToggle: () => toggleGroupCollapse(group),
      buildTiles: () => [
        for (var j = 0; j < appIndices.length; j++)
          _buildTile(
            appIndices[j],
            context,
            listedApps,
            settingsProvider,
            appsProvider,
            // Only the very first tile of the first group autofocuses, so an
            // app that appears in several categories doesn't create multiple
            // autofocus requests.
            autofocus: index == 0 && j == 0,
            // Header occupies the top slot, so tiles are never first; the last
            // tile gets the group's rounded bottom.
            borderRadius: positionalTileRadius(
              isFirst: false,
              isLast: j == appIndices.length - 1,
            ),
          ),
      ],
    );
  }

  List<App> _classicVisibleApps() => AppListBuilder.filter(
    appsProvider.getAppValues().toList(), filter, settingsProvider,
  ).map((entry) => entry.app).toList();

  Set<App> _classicSelectedApps() {
    if (!_classicSelectionIntent && selectedAppIds.isEmpty) return {};
    return _classicVisibleApps()
        .where((app) => selectedAppIds.contains(app.id)).toSet();
  }

  void _obtainClassicVisible(BuildContext context, {required bool wasSelecting}) {
    if (!mounted || (wasSelecting && !_classicSelectionIntent && selectedAppIds.isEmpty)) {
      return;
    }
    final ids = appListActionIds(
      visibleIds: _classicVisibleApps().map((app) => app.id),
      selectedIds: selectedAppIds,
      selectionActive: _classicSelectionIntent || selectedAppIds.isNotEmpty,
    );
    final updates = appsProvider
        .findAppIdsWithPendingUpdates(installedOnly: true).toSet();
    final (existing, installs, tracked) = _computeUpdateIdSets(appsProvider, updates, ids);
    massObtainCallback(context, existing, installs, tracked)?.call();
  }

  void _openClassicSearch() {
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isActive && _searchExpanded) _searchFocus.requestFocus();
    });
  }

  void _closeClassicSearch() {
    _applyPendingSearch();
    _searchFocus.unfocus();
    setState(() => _searchExpanded = false);
  }

  Widget _getClassicSearchSliver() {
    final active = !filter.isIdenticalTo(neutralFilter, settingsProvider);
    final conditions = <String>[
      if (filter.nameFilter.isNotEmpty) filter.nameFilter,
      if (filter.authorFilter.isNotEmpty) tr('author') + ': ' + filter.authorFilter,
      if (filter.idFilter.isNotEmpty) tr('appId') + ': ' + filter.idFilter,
      if (filter.sourceFilter.isNotEmpty) tr('appSource') + ': ' + filter.sourceFilter,
      ...filter.categoryFilter,
      if (!filter.includeUptodate) '− ' + tr('upToDateApps'),
      if (!filter.includeNonInstalled) '− ' + tr('nonInstalledApps'),
    ];
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_searchExpanded)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: searchController,
                      focusNode: _searchFocus,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: tr('search'),
                        suffixIcon: IconButton(
                          tooltip: tr('remove') + ' · ' + tr('searchQuery'),
                          onPressed: () {
                            searchController.clear();
                            onSearchChanged('');
                          },
                          icon: const Icon(Icons.clear_rounded),
                        ),
                      ),
                      onChanged: onSearchChanged,
                      onSubmitted: (_) => _closeClassicSearch(),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('filterApps'),
                    onPressed: () => showFilterDialog(context),
                    icon: const Icon(Icons.filter_list_rounded),
                  ),
                  IconButton(
                    tooltip: tr('close'),
                    onPressed: _closeClassicSearch,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                ],
              ),
            if (active)
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () => showFilterDialog(context),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: [
                        const Icon(Icons.filter_list_rounded),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            conditions.join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Tooltip(
                          message: tr('changeX', args: [tr('filter')]),
                          child: const Icon(Icons.edit_outlined),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _getClassicCommandBar(
    BuildContext context,
    List<AppInMemory> listedApps,
    List<String> updates,
    List<String> installs,
    List<String> tracked,
  ) {
    final active = !filter.isIdenticalTo(neutralFilter, settingsProvider);
    final selecting = _classicSelectionIntent || selectedAppIds.isNotEmpty;
    final visibleSelection = appListActionIds(
      visibleIds: listedApps.map((entry) => entry.app.id),
      selectedIds: selectedAppIds,
      selectionActive: true,
    );
    final obtain = massObtainCallback(context, updates, installs, tracked);
    final cs = Theme.of(context).colorScheme;
    Widget command(
      IconData icon,
      String tooltip,
      VoidCallback? onPressed, {
      Color? color,
    }) => IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      color: color,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      icon: Icon(icon),
    );
    final search = active
        ? Tooltip(
            message: tr('remove') + ' · ' + tr('filter') + ' · ' + tr('changeX', args: [tr('filter')]),
            triggerMode: TooltipTriggerMode.manual,
            child: Semantics(
              button: true,
              label: tr('remove') + ' · ' + tr('filter'),
              onTap: clearSearchAndFilter,
              onLongPress: () => showFilterDialog(context),
              child: InkResponse(
                excludeFromSemantics: true,
                onTap: clearSearchAndFilter,
                onLongPress: () => showFilterDialog(context),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Icon(Icons.search_off_rounded, color: cs.primary),
                ),
              ),
            ),
          )
        : command(Icons.search_rounded, tr('search'), _openClassicSearch, color: cs.primary);
    final commands = [
      command(
        Icons.file_download_outlined,
        selecting ? tr('installUpdateSelectedApps') : tr('installUpdateApps'),
        obtain == null ? null : () => _obtainClassicVisible(
          context, wasSelecting: selecting,
        ),
      ),
      command(Icons.delete_outline, tr('removeSelectedApps'),
        visibleSelection.isEmpty ? null : () {
          final apps = _classicSelectedApps();
          if (apps.isNotEmpty) {
            appsProvider.removeAppsWithModal(context, apps.toList());
          }
        },
      ),
      command(Icons.category_outlined, tr('categorize'),
        visibleSelection.isEmpty ? null : () {
          final apps = _classicSelectedApps();
          if (apps.isNotEmpty) launchCategorizeDialogCallback(context, apps)();
        },
      ),
      command(Icons.more_horiz, tr('more'),
        visibleSelection.isEmpty ? null : () {
          final apps = _classicSelectedApps();
          if (apps.isNotEmpty) {
            showMoreOptionsBottomSheet(context, apps, classic: true);
          }
        },
      ),
    ];
    return Material(
      color: cs.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: cs.outlineVariant, width: 0.5)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 380 ||
                  MediaQuery.textScalerOf(context).scale(14) > 18;
              final select = _getSelectAllButton(
                context,
                listedApps,
                compactClassic: compact,
              );
              if (constraints.maxWidth < 310) {
                return Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [select, search, ...commands],
                );
              }
              return Padding(
                padding: EdgeInsets.only(right: compact ? 4 : 16),
                child: Row(
                  children: [
                    select,
                    search,
                    SizedBox(width: compact ? 2 : 10),
                    SizedBox(
                      height: 40,
                      child: VerticalDivider(
                        width: compact ? 4 : 12,
                        thickness: 1,
                        color: cs.outlineVariant,
                      ),
                    ),
                    SizedBox(width: compact ? 4 : 10),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: commands,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _getSelectAllButton(
    BuildContext context,
    List<AppInMemory> listedApps, {
    bool compactClassic = false,
  }) {
    if (widget.classicPhoneLayout) {
      final selecting = !_classicSelectionIntent && selectedAppIds.isEmpty;
      final visible = listedApps.map((entry) => entry.app.id).toSet();
      final count = selecting ? visible.length : visible.intersection(selectedAppIds).length;
      final label = selecting ? tr('selectAll') : tr('deselectAll');
      void toggle() {
        if (selecting) {
          selectThese(_classicVisibleApps());
        } else {
          clearSelected();
        }
      }
      final enabled = !selecting || visible.isNotEmpty;
      final cs = Theme.of(context).colorScheme;
      return Semantics(
        button: true,
        enabled: enabled,
        label: '$label ($count)',
        excludeSemantics: true,
        onTap: enabled ? toggle : null,
        child: Tooltip(
          message: label,
          child: SizedBox(
            width: compactClassic ? 48 : 64,
            height: 48,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: cs.primary,
                disabledForegroundColor: cs.onSurface.withValues(alpha: 0.38),
                padding: compactClassic
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: enabled ? toggle : null,
              icon: Icon(
                selecting ? Icons.select_all_outlined : Icons.deselect_outlined,
                size: compactClassic ? 20 : 24,
              ),
              label: SizedBox(
                width: compactClassic ? 20 : 16,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(count > 999 ? '999+' : count.toString()),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final selecting = selectedAppIds.isEmpty;
    final count = selecting ? listedApps.length : selectedAppIds.length;
    void toggle() {
      if (selecting) {
        selectThese(listedApps.map((e) => e.app).toList());
      } else {
        clearSelected();
      }
    }

    return Semantics(
      container: true,
      button: true,
      label: '${selecting ? tr('selectAll') : tr('deselectAll')} ($count)',
      excludeSemantics: true,
      onTap: toggle,
      child: TextButton.icon(
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        onPressed: toggle,
        icon: Icon(
          selecting ? Icons.select_all_outlined : Icons.deselect_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        label: Text(count.toString()),
      ),
    );
  }

  Widget _getDisplayedList(
    BuildContext context,
    List<AppInMemory> listedApps,
    String groupBy,
    List<String?> listedGroups,
    Map<String?, List<int>> grouped,
    SettingsProvider settingsProvider,
    AppsProvider appsProvider,
  ) {
    if (widget.classicPhoneLayout &&
        groupBy != GroupByMode.none.name &&
        listedGroups.isNotEmpty) {
      final rows = <({int groupIndex, int? appIndex})>[];
      for (var i = 0; i < listedGroups.length; i++) {
        rows.add((groupIndex: i, appIndex: null));
        if (!collapsedGroups.contains(listedGroups[i])) {
          for (final appIndex in grouped[listedGroups[i]] ?? const <int>[]) {
            rows.add((groupIndex: i, appIndex: appIndex));
          }
        }
      }
      return SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final row = rows[index];
            final appIndex = row.appIndex;
            if (appIndex == null) {
              return _getGroupCollapsibleTile(
                row.groupIndex, context, listedApps, groupBy, listedGroups,
                grouped, settingsProvider, appsProvider,
              );
            }
            return _buildTile(
              appIndex, context, listedApps, settingsProvider, appsProvider,
            );
          },
          childCount: rows.length,
          addAutomaticKeepAlives: false,
        ),
      );
    }
    return groupBy != GroupByMode.none.name &&
            !(listedGroups.isEmpty ||
                (listedGroups.length == 1 && listedGroups[0] == null))
        ? SliverList(
            delegate: SliverChildBuilderDelegate(
              (BuildContext context, int index) {
                return _getGroupCollapsibleTile(
                  index,
                  context,
                  listedApps,
                  groupBy,
                  listedGroups,
                  grouped,
                  settingsProvider,
                  appsProvider,
                );
              },
              childCount: listedGroups.length,
              addAutomaticKeepAlives: false,
            ),
          )
        : SliverList(
            delegate: SliverChildBuilderDelegate(
              (BuildContext context, int index) {
                return _appTileCard(
                  index,
                  context,
                  listedApps,
                  settingsProvider,
                  appsProvider,
                );
              },
              childCount: listedApps.length,
              addAutomaticKeepAlives: false,
            ),
          );
  }

  Widget _getSearchBarSliver(
    BuildContext context,
    SettingsProvider settingsProvider,
    List<AppInMemory> listedApps,
  ) {
    final isFilterOff = filter.isIdenticalTo(neutralFilter, settingsProvider);
    final trailing = <Widget>[
      _getSelectAllButton(context, listedApps),
      if (!isFilterOff)
        IconButton(
          tooltip: '${tr('filter')} - ${tr('remove')}',
          onPressed: () => clearSearchAndFilter(),
          icon: const Icon(Icons.filter_alt_off_outlined),
        ),
      IconButton(
        tooltip: tr('filterApps'),
        onPressed: () => showFilterDialog(context),
        icon: const Icon(Icons.filter_list_rounded),
      ),
    ];
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: settingsProvider.isTV
            ? _TVSearchBar(
                controller: searchController,
                onChanged: onSearchChanged,
                trailing: trailing,
                hintText: tr('search'),
              )
            : SearchBar(
                controller: searchController,
                hintText: tr('search'),
                padding: const WidgetStatePropertyAll(
                  AppPaddings.pageHorizontal,
                ),
                leading: const Icon(Icons.search_rounded),
                trailing: trailing,
                onChanged: (value) {
                  onSearchChanged(value);
                },
              ),
      ),
    );
  }

  Widget? _getUpdateBannerSliver(
    BuildContext context,
    AppsProvider appsProvider,
    SettingsProvider settingsProvider,
    List<String> existingUpdateIdsAllOrSelected,
    List<String> newInstallIdsAllOrSelected,
    List<String> trackOnlyUpdateIdsAllOrSelected,
  ) {
    final mode = settingsProvider.actionBannerMode;
    if (mode == ActionBannerMode.none) {
      return widget.classicPhoneLayout
          ? null
          : const SliverToBoxAdapter(child: SizedBox(width: double.infinity));
    }
    final pendingCount =
        existingUpdateIdsAllOrSelected.length +
        newInstallIdsAllOrSelected.length +
        trackOnlyUpdateIdsAllOrSelected.length;
    if (pendingCount < 2) {
      return widget.classicPhoneLayout
          ? null
          : const SliverToBoxAdapter(child: SizedBox(width: double.infinity));
    }
    final onObtain =
        mode == ActionBannerMode.updatesOnly &&
            existingUpdateIdsAllOrSelected.isEmpty
        ? null
        : massObtainCallback(
            context,
            existingUpdateIdsAllOrSelected,
            newInstallIdsAllOrSelected,
            trackOnlyUpdateIdsAllOrSelected,
          );
    final cs = Theme.of(context).colorScheme;
    if (widget.classicPhoneLayout) {
      if (onObtain == null) return null;
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Icon(Icons.system_update_alt_rounded, color: cs.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _classicSelectionIntent
                      ? tr('installUpdateSelectedApps')
                      : tr('installUpdateApps'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return SliverToBoxAdapter(
      child: AnimatedSize(
        duration: ExpressiveMotion.medium,
        curve: ExpressiveMotion.emphasized,
        alignment: Alignment.topCenter,
        child: onObtain == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: ConnectedCard(
                  color: cs.primaryContainer,
                  child: Padding(
                    padding: AppPaddings.cardInner,
                    child: Row(
                      children: [
                        Icon(
                          Icons.system_update_alt_rounded,
                          color: cs.onPrimaryContainer,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            selectedAppIds.isEmpty
                                ? tr('installUpdateApps')
                                : tr('installUpdateSelectedApps'),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  color: cs.onPrimaryContainer,
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        FilledButton(
                          onPressed: onObtain,
                          child: Text(tr('update')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  List<Widget> _getLoadingWidgets(
    BuildContext context,
    AppsProvider appsProvider,
    List<AppInMemory> listedApps,
  ) {
    if (appsProvider.loadingApps && appsProvider.apps.isEmpty) {
      return [
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: CircularProgressIndicator(
              strokeCap: StrokeCap.round,
              strokeWidth: 6,
            ),
          ),
        ),
      ];
    }
    return [
      if (appsProvider.loadingApps && listedApps.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(32, 0, 32, 8),
            child: LinearProgressIndicator(),
          ),
        ),
      if (listedApps.isEmpty)
        SliverFillRemaining(
          child: EmptyState(
            icon: appsProvider.apps.isEmpty
                ? Icons.apps_outlined
                : Icons.search_off_rounded,
            message: appsProvider.apps.isEmpty
                ? tr('noApps')
                : tr('noAppsForFilter'),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // context.watch does NOT rebuild on per-app download progress ticks
    // because DownloadState.progress is a ValueNotifier (no notifyListeners()).
    final appsProvider = context.watch<AppsProvider>();
    final settingsProvider = context.watch<SettingsProvider>();
    final sourceProvider = context.read<SourceProvider>();

    final apps = appsProvider.getAppValues().toList();

    final existingUpdates = appsProvider
        .findAppIdsWithPendingUpdates(installedOnly: true)
        .toSet();
    // If a category that is currently filtered on was deleted, drop it from
    // the filter so the list doesn't stay stuck on "no apps for filter".
    final validCategories = settingsProvider.categories.keys.toSet();
    if (filter.categoryFilter.isNotEmpty &&
        !validCategories.containsAll(filter.categoryFilter)) {
      filter.categoryFilter = filter.categoryFilter.intersection(
        validCategories,
      );
    }
    final listedApps = getFilteredAndSortedApps(
      List<AppInMemory>.from(apps),
      existingUpdates,
    );

    final listedAppIdSet = listedApps.map((e) => e.app.id).toSet();
    final allowedIds = widget.classicPhoneLayout
        ? listedAppIdSet
        : apps.map((e) => e.app.id).toSet();
    if (!allowedIds.containsAll(selectedAppIds) && !_selectionPruneScheduled) {
      _selectionPruneScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _selectionPruneScheduled = false;
        if (!mounted) return;
        final freshIds = widget.classicPhoneLayout
            ? _classicVisibleApps().map((app) => app.id).toSet()
            : appsProvider.getAppValues().map((entry) => entry.app.id).toSet();
        setState(() {
          selectedAppIds = selectedAppIds.where(freshIds.contains).toSet();
        });
        widget.onSelectionChanged?.call(selectedAppIds.isNotEmpty);
      });
    }
    final selectionActive = selectedAppIds.isNotEmpty ||
        (widget.classicPhoneLayout && _classicSelectionIntent);
    final targetIds = widget.classicPhoneLayout
        ? appListActionIds(
            visibleIds: listedAppIdSet,
            selectedIds: selectedAppIds,
            selectionActive: selectionActive,
          )
        : selectionActive ? selectedAppIds : listedAppIdSet;
    final (
      existingUpdateIdsAllOrSelected,
      newInstallIdsAllOrSelected,
      trackOnlyUpdateIdsAllOrSelected,
    ) = _computeUpdateIdSets(appsProvider, existingUpdates, targetIds);

    final groupBy = settingsProvider.groupBy;
    final (grouped, listedGroups) = _buildGroups(
      listedApps,
      groupBy,
      sourceProvider,
    );
    if (!_collapseStateInitDone &&
        !appsProvider.loadingApps &&
        appsProvider.apps.isNotEmpty) {
      _collapseStateInitDone = true;
      if (settingsProvider.collapseGroupsOnStartup) {
        collapsedGroups = Set<String?>.from(listedGroups);
      }
    }

    final banner = appsProvider.apps.isEmpty ? null : _getUpdateBannerSliver(
      context, appsProvider, settingsProvider,
      existingUpdateIdsAllOrSelected, newInstallIdsAllOrSelected,
      trackOnlyUpdateIdsAllOrSelected,
    );
    final appBarActions = <Widget>[
      if (settingsProvider.isTV)
        IconButton(
          onPressed: toggleSelectionMode,
          icon: Icon(
            _selectionMode
                ? Icons.close_rounded
                : Icons.checklist_rounded,
          ),
          tooltip: _selectionMode
              ? tr('close')
              : plural('action', 2),
        ),
      if (settingsProvider.isTV ||
          settingsProvider.useRefreshButton)
        ValueListenableBuilder<double?>(
          valueListenable: appsProvider.refreshProgress,
          builder: (context, refreshProgress, _) =>
              refreshProgress == null
              ? IconButton(
                  onPressed: () =>
                      refreshIndicatorKey.currentState?.show(),
                  icon: const Icon(Icons.refresh_rounded),
                  tooltip: tr('refresh'),
                )
              : IconButton(
                  onPressed: appsProvider.cancelUpdateCheck,
                  icon: const Icon(Icons.stop_rounded),
                  tooltip: tr('cancel'),
                ),
        ),
      if (widget.showSettingsButton)
        IconButton(
          onPressed: () {
            NavHelper.pushSettingsPage(context);
          },
          icon: const Icon(Icons.settings_outlined),
          tooltip: tr('settings'),
        ),
    ];
    return PopScope(
      canPop: !widget.isActive ||
          (selectedAppIds.isEmpty && !_selectionMode &&
              !(widget.classicPhoneLayout && (_searchExpanded || _classicSelectionIntent))),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || !widget.isActive) return;
        if (widget.classicPhoneLayout && _searchExpanded) {
          if (MediaQuery.viewInsetsOf(context).bottom > 0) {
            _searchFocus.unfocus();
          } else {
            _closeClassicSearch();
          }
          return;
        }
        // The first BACK while editing dismisses the keyboard only.
        if (isEditingTextField()) return;
        if (_selectionMode) {
          toggleSelectionMode();
        } else {
          clearSelected();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        bottomNavigationBar: settingsProvider.isTV
            ? _TvAppListFooter(
                selectionMode: _selectionMode,
                selectedCount: selectedAppIds.length,
                onAddApp: () => NavHelper.pushAddAppPage(context),
                onSelectedActions: selectedAppIds.isEmpty
                    ? null
                    : () => showSelectedAppActions(),
              )
            : widget.classicPhoneLayout && appsProvider.apps.isNotEmpty
            ? _getClassicCommandBar(
                context, listedApps, existingUpdateIdsAllOrSelected,
                newInstallIdsAllOrSelected, trackOnlyUpdateIdsAllOrSelected,
              )
            : null,
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: RefreshIndicator(
            key: refreshIndicatorKey,
            onRefresh: refresh,
            notificationPredicate: settingsProvider.useRefreshButton
                ? (_) => false
                : defaultScrollNotificationPredicate,
            child: Scrollbar(
              interactive: true,
              controller: scrollController,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                controller: scrollController,
                slivers: <Widget>[
                  if (widget.classicPhoneLayout)
                    SliverAppBar(
                      pinned: true,
                      automaticallyImplyLeading: false,
                      expandedHeight: 100,
                      actions: appBarActions,
                      flexibleSpace: FlexibleSpaceBar(
                        expandedTitleScale: 1.5,
                        titlePadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 16,
                        ),
                        title: Text(
                          tr('appsString'),
                          style: TextStyle(
                            color: Theme.of(context).textTheme.bodyMedium?.color,
                          ),
                        ),
                      ),
                    )
                  else
                    CustomAppBar(
                      title: tr('appsString'),
                      actions: appBarActions,
                    ),
                  if (!widget.classicPhoneLayout && appsProvider.apps.isNotEmpty)
                    _getSearchBarSliver(context, settingsProvider, listedApps),
                  if (banner != null) banner,
                  if (widget.classicPhoneLayout && appsProvider.apps.isNotEmpty &&
                      (_searchExpanded || !filter.isIdenticalTo(neutralFilter, settingsProvider)))
                    _getClassicSearchSliver(),
                  ..._getLoadingWidgets(context, appsProvider, listedApps),
                  const _RefreshProgressBar(),
                  _getDisplayedList(
                    context,
                    listedApps,
                    groupBy,
                    listedGroups,
                    grouped,
                    settingsProvider,
                    appsProvider,
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: widget.classicPhoneLayout
                          ? 16
                          : MediaQuery.of(context).padding.bottom +
                          (settingsProvider.isTV
                              ? 160
                              : widget.showSettingsButton ||
                                    selectedAppIds.isNotEmpty
                              ? 96
                              : 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void openAppById(String appId) {
    final AppInMemory? app = context.read<AppsProvider>().apps[appId];

    if (app == null) {
      return;
    }

    if (widget.onAppSelected != null) {
      widget.onAppSelected!(app.app.id);
    } else {
      NavHelper.pushAppPage(context, app.app.id);
    }
  }

  void showSelectedAppActions() {
    if (!mounted) return;
    if (widget.classicPhoneLayout) {
      final selected = _classicSelectedApps();
      if (selected.isNotEmpty) showMoreOptionsBottomSheet(context, selected, classic: true);
      return;
    }
    final listedApps = context.read<AppsProvider>().getAppValues().toList();
    final selectedApps = listedApps
        .map((e) => e.app)
        .where((a) => selectedAppIds.contains(a.id))
        .toSet();
    if (selectedApps.isNotEmpty) {
      showMoreOptionsBottomSheet(context, selectedApps);
    }
  }
}

class _RefreshProgressBar extends StatelessWidget {
  const _RefreshProgressBar();

  @override
  Widget build(BuildContext context) {
    final progressNotifier = context.read<AppsProvider>().refreshProgress;
    return ValueListenableBuilder<double?>(
      valueListenable: progressNotifier,
      builder: (context, refreshProgress, _) {
        if (refreshProgress == null) {
          return const SliverToBoxAdapter(child: SizedBox.shrink());
        }
        return SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 8),
            child: LinearProgressIndicator(value: refreshProgress),
          ),
        );
      },
    );
  }
}

class _BulkUpdateDialog extends StatefulWidget {
  final List<String> existingUpdateIds;
  final List<String> newInstallIds;
  final List<String> trackOnlyUpdateIds;
  final int totalApps;
  final Map<String, AppInMemory> apps;

  const _BulkUpdateDialog({
    required this.existingUpdateIds,
    required this.newInstallIds,
    required this.trackOnlyUpdateIds,
    required this.totalApps,
    required this.apps,
  });

  @override
  State<_BulkUpdateDialog> createState() => _BulkUpdateDialogState();
}

class _BulkUpdateDialogState extends State<_BulkUpdateDialog> {
  late Set<String> selectedIds;

  @override
  void initState() {
    super.initState();
    selectedIds = {...widget.existingUpdateIds, ...widget.trackOnlyUpdateIds};
    if (widget.existingUpdateIds.isEmpty) {
      selectedIds.addAll(widget.newInstallIds);
    }
  }

  bool get allSelected => selectedIds.length == widget.totalApps;

  void _toggleAll() {
    setState(() {
      if (allSelected) {
        selectedIds.clear();
      } else {
        selectedIds = {
          ...widget.existingUpdateIds,
          ...widget.newInstallIds,
          ...widget.trackOnlyUpdateIds,
        };
      }
    });
  }

  Widget _sectionHeader(String label, List<String> ids, ColorScheme cs) {
    if (ids.isEmpty) return const SizedBox.shrink();
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Row(
        children: [
          const SizedBox(width: AppSpacings.elementGap),
          Text(
            label,
            style: tt.bodySmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: cs.primary,
            ),
          ),
          Text(
            ' (${ids.length})',
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _appCheckRow(String id, ColorScheme cs) {
    final aim = widget.apps[id];
    final tt = Theme.of(context).textTheme;
    if (aim == null) return const SizedBox.shrink();
    final isNewInstall = aim.app.installedVersion == null;
    final isUpdate =
        aim.app.installedVersion != null &&
        aim.app.installedVersion != aim.app.latestVersion;
    final versionLabel = isUpdate
        ? '${aim.app.installedVersion} → ${aim.app.latestVersion}'
        : aim.app.latestVersion;
    return CheckboxListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 4, right: 4),
      visualDensity: VisualDensity.compact,
      value: selectedIds.contains(id),
      onChanged: (checked) {
        context.read<SettingsProvider>().selectionClick();
        setState(() {
          if (checked == true) {
            selectedIds.add(id);
          } else {
            selectedIds.remove(id);
          }
        });
      },
      secondary: AppIcon(
        bytes: aim.icon,
        size: 36,
        radius: 8,
        dimmed: isNewInstall,
      ),
      title: Text(
        aim.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (aim.author.isNotEmpty)
            Text(
              tr('byX', args: [aim.author]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          if (versionLabel.isNotEmpty)
            Directionality(
              // Force LTR for the "old → new" transition so the arrow isn't
              // bidi-mirrored/reordered under RTL locales, which made it
              // look like a downgrade instead of an update.
              textDirection: isUpdate
                  ? TextDirection.ltr
                  : Directionality.of(context),
              child: Text(
                versionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
        ],
      ),
      controlAffinity: ListTileControlAffinity.leading,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: Text(
        tr('changeX', args: [plural('apps', widget.totalApps).toLowerCase()]),
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(
                  value: allSelected,
                  tristate: selectedIds.isNotEmpty && !allSelected,
                  onChanged: (_) => _toggleAll(),
                  visualDensity: VisualDensity.compact,
                ),
                TextButton(
                  onPressed: _toggleAll,
                  child: Text(
                    allSelected
                        ? tr('deselectX', args: [widget.totalApps.toString()])
                        : tr('selectAll'),
                  ),
                ),
              ],
            ),
            _sectionHeader(tr('updates'), widget.existingUpdateIds, cs),
            ...widget.existingUpdateIds.map((id) => _appCheckRow(id, cs)),
            _sectionHeader(tr('nonInstalledApps'), widget.newInstallIds, cs),
            ...widget.newInstallIds.map((id) => _appCheckRow(id, cs)),
            if (widget.trackOnlyUpdateIds.isNotEmpty) ...[
              _sectionHeader(tr('trackOnly'), widget.trackOnlyUpdateIds, cs),
              ...widget.trackOnlyUpdateIds.map((id) => _appCheckRow(id, cs)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          autofocus: context.read<SettingsProvider>().isTV,
          onPressed: () {
            Navigator.of(context).pop(null);
          },
          child: Text(tr('cancel')),
        ),
        FilledButton(
          onPressed: selectedIds.isEmpty
              ? null
              : () {
                  context.read<SettingsProvider>().selectionClick();
                  Navigator.of(context).pop(selectedIds);
                },
          child: Text(tr('continue')),
        ),
      ],
    );
  }
}

class _TVSearchBar extends StatefulWidget {
  const _TVSearchBar({
    required this.controller,
    required this.onChanged,
    required this.trailing,
    required this.hintText,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final List<Widget> trailing;
  final String hintText;

  @override
  State<_TVSearchBar> createState() => _TVSearchBarState();
}

class _TVSearchBarState extends State<_TVSearchBar> {
  final FocusNode _textFocus = FocusNode();

  @override
  void dispose() {
    _textFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TvTextFieldFocus(
          textFocusNode: _textFocus,
          borderRadius: AppRadii.xlarge,
          child: TextField(
            focusNode: _textFocus,
            controller: widget.controller,
            onChanged: widget.onChanged,
            decoration: InputDecoration(
              hintText: widget.hintText,
              prefixIcon: const Icon(Icons.search_rounded),
              border: const OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(28)),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacings.elementGap),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: widget.trailing,
        ),
      ],
    );
  }
}

/// Always-visible footer for the TV app list: keeps the Add app (and
/// selection Actions) buttons reachable without scrolling to the end of the
/// list (#3351).
class _TvAppListFooter extends StatelessWidget {
  const _TvAppListFooter({
    required this.selectionMode,
    required this.selectedCount,
    required this.onAddApp,
    required this.onSelectedActions,
  });

  final bool selectionMode;
  final int selectedCount;
  final VoidCallback onAddApp;
  final VoidCallback? onSelectedActions;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.elementGap,
            children: [
              if (selectionMode)
                FilledButton.icon(
                  onPressed: onSelectedActions,
                  icon: const Icon(Icons.more_vert),
                  label: Text('${plural('action', 2)} ($selectedCount)'),
                ),
              FilledButton.tonalIcon(
                onPressed: onAddApp,
                icon: const Icon(Icons.add),
                label: Text(tr('addApp')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
