import 'dart:async';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/components/category_editor.dart';
import 'package:obtainium/pages/app_additional_options.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/components/app_detail_widgets.dart';
import 'package:obtainium/components/auto_disabled_setting_notice.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/utils/format_utils.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/providers/web_view_theme_bridge.dart';
import 'package:obtainium/utils/update_health.dart';
import 'package:obtainium/utils/locale_utils.dart';
import 'package:obtainium/main.dart';
import 'package:obtainium/utils/nav_helper.dart';
import 'package:obtainium/utils/native_features.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// Whether opening the detail page should resolve the selected APK's size.
///
/// The probe makes network requests, so it must follow the same
/// "check for updates on opening an app detail page" setting as the update
/// check itself.
bool shouldProbeDownloadSize({
  required bool checkUpdateOnDetailPage,
  required bool hasDownload,
  required bool updating,
  required bool areDownloadsRunning,
}) =>
    checkUpdateOnDetailPage &&
    !hasDownload &&
    !updating &&
    !areDownloadsRunning;

class AppPage extends StatefulWidget {
  const AppPage({
    super.key,
    required this.appId,
    this.showOppositeOfPreferredView = false,
    this.onClose,
  });

  final String appId;
  final bool showOppositeOfPreferredView;

  /// When provided, the page is being shown embedded in a detail pane (two-pane
  /// layout); "back" and post-action dismissals clear the pane via this instead
  /// of popping a route.
  final VoidCallback? onClose;

  @override
  State<AppPage> createState() => _AppPageState();
}

class _AppPageState extends State<AppPage> {
  late final AppsProvider appsProvider;
  late final SettingsProvider settingsProvider;
  late String appId;
  bool _initialized = false;

  late final SourceProvider _sourceProvider;
  WebViewController? webViewController;
  bool webViewLoaded = false;
  bool _webViewReady = false;
  bool get webViewReady => _webViewReady;
  String? _webViewError;
  final WebViewThemeTracker _webViewTheme = WebViewThemeTracker();
  bool _pendingAppIdChange = false;
  AppInMemory? prevApp;
  bool updating = false;

  int? _appCacheSig;
  AppInMemory? _appCache;

  String? _aboutCacheKey;
  Widget? _aboutCache;

  // Best-effort download-size probe for the currently-selected APK URL.
  String? _sizeProbeKey;
  int? _probedDownloadSize;
  String? _detailIconLoadKey;

  bool get _hybrid => widget.onClose == null && !settingsProvider.isTV;

  void _maybeProbeDownloadSize(AppInMemory app) {
    final int apkIndex =
        (app.app.preferredApkIndex >= 0 &&
            app.app.preferredApkIndex < app.app.apkUrls.length)
        ? app.app.preferredApkIndex
        : 0;
    final List<String> urls = app.app.apkUrls.isNotEmpty
        ? splitMultiApkUrl(
            app.app.apkUrls[apkIndex].value,
          ).where((u) => u.isNotEmpty && u != 'placeholder').toList()
        : const [];
    if (urls.isEmpty) {
      // Track-only sources resolve the size during update checks.
      final storedSize = app.app.apkSizeBytes;
      final key = '${app.app.id}|size';
      if (key == _sizeProbeKey && _probedDownloadSize == storedSize) return;
      _sizeProbeKey = key;
      if (mounted) {
        setState(() => _probedDownloadSize = storedSize);
      }
      return;
    }
    final key = '${app.app.id}|${app.app.apkUrls[apkIndex].value}';
    if (key == _sizeProbeKey) return;
    _sizeProbeKey = key;
    _probedDownloadSize = null;
    () async {
      try {
        final source = _sourceProvider.getSource(
          app.app.url,
          overrideSource: app.app.overrideSource,
        );
        // A split set is downloaded in full, so report the combined size.
        final sizes = await Future.wait(
          urls.map((url) async {
            final resolvedUrl = await source.assetUrlPrefetchModifier(
              url,
              app.app.url,
              app.app.additionalSettings,
            );
            final headers = await source.getRequestHeaders(
              app.app.additionalSettings,
              resolvedUrl,
              forAPKDownload: true,
            );
            return getDownloadSize(
              resolvedUrl,
              headers: headers,
              allowInsecure: app.app.settings.getBool('allowInsecure'),
              enableCertificatePinning:
                  settingsProvider.enableCertificatePinning,
            );
          }),
        );
        final knownSizes = sizes.whereType<int>();
        if (mounted && _sizeProbeKey == key && knownSizes.isNotEmpty) {
          setState(
            () => _probedDownloadSize = knownSizes.reduce((a, b) => a + b),
          );
        }
      } catch (e) {
        // Best-effort only: leave the size unknown when it can't be resolved.
        AppLogger.info('Size probe failed: $e');
      }
    }();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      appId = widget.appId;
      appsProvider = context.read<AppsProvider>();
      settingsProvider = context.read<SettingsProvider>();
      _sourceProvider = context.read<SourceProvider>();
      _initialized = true;
    }
    _syncWebViewTheme();
  }

  void _syncWebViewTheme() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_webViewTheme.dark == dark) return;
    if (_webViewTheme.update(dark)) {
      webViewController = null;
      webViewLoaded = false;
    }
    unawaited(WebViewThemeBridge.instance.setDark(dark));
  }

  @override
  void didUpdateWidget(covariant AppPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // React to appId changes even before the WebView is ready, but defer
    // UI updates until the WebView has finished loading to avoid
    // predictive-back crashes.
    if (_initialized && oldWidget.appId != widget.appId) {
      // This state object can be reused for a different app (two-pane layout
      // and list reuse); keep actions pointed at the currently shown app.
      appId = widget.appId;
      prevApp = null;
      _sizeProbeKey = null;
      _probedDownloadSize = null;
      _detailIconLoadKey = null;
      webViewLoaded = false;
      _webViewError = null;
      _pendingAppIdChange = true;
      if (webViewReady) {
        _pendingAppIdChange = false;
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    webViewController = null;
    super.dispose();
  }

  void onWebViewLoaded() {
    if (!mounted) return;
    _webViewReady = true;
    if (_pendingAppIdChange) {
      _pendingAppIdChange = false;
      setState(() {});
    }
  }

  AppSource? get source {
    final aim = appsProvider.apps[appId];
    if (aim == null) return null;
    return _sourceProvider.getSource(
      aim.app.url,
      overrideSource: aim.app.overrideSource,
    );
  }

  WebViewController ensureWebViewController(String url) {
    var wvc = webViewController;
    if (wvc == null) {
      wvc = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageFinished: (String url) {
              onWebViewLoaded();
            },
            onWebResourceError: (WebResourceError error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() {
                  _webViewError = error.description;
                });
              }
            },
            onNavigationRequest: (NavigationRequest request) =>
                !(request.url.startsWith('http://') ||
                    request.url.startsWith('https://') ||
                    request.url.startsWith('ftp://') ||
                    request.url.startsWith('ftps://'))
                ? NavigationDecision.prevent
                : NavigationDecision.navigate,
          ),
        );
      webViewController = wvc;
    }
    if (!webViewLoaded) {
      webViewLoaded = true;
      wvc.loadRequest(Uri.parse(url));
    }
    return wvc;
  }

  int appSignature(AppInMemory a) {
    final app = a.app;
    return Object.hashAll([
      identityHashCode(a.icon),
      identityHashCode(a.installedInfo),
      app.id,
      a.name,
      a.author,
      app.installedVersion,
      app.latestVersion,
      app.url,
      app.overrideSource,
      app.releaseDate?.microsecondsSinceEpoch,
      app.lastUpdateCheck?.microsecondsSinceEpoch,
      Object.hashAll(app.categories),
      app.pinned,
      app.disabled,
      app.skippedVersion,
      app.releaseUrl,
      app.changeLog,
      app.hasPendingRepoRename,
      app.pendingRepoRenameUrl,
      Object.hashAll(app.apkUrls.map((e) => Object.hash(e.key, e.value))),
      Object.hashAll(app.otherAssetUrls.map((e) => Object.hash(e.key, e.value))),
      app.preferredApkIndex,
      app.apkSizeBytes,
      app.updateHealthEnabled,
      app.updateHealthDismissedVersion,
      app.isArchived,
      app.newerReleasesFilteredOut,
      app.consecutiveFailedChecks,
      app.latestVersionChangedAt,
      identityHashCode(app.additionalSettings),
    ]);
  }

  AppInMemory? cachedApp(AppInMemory? source) {
    if (source == null) {
      _appCache = null;
      _appCacheSig = null;
      return null;
    }
    final sig = appSignature(source);
    if (sig == _appCacheSig && _appCache != null) {
      return _appCache;
    }
    final copy = source.deepCopy();
    _appCache = copy;
    _appCacheSig = sig;
    return copy;
  }

  Future<void> getUpdate(BuildContext context, {bool resetVersion = false}) {
    return refreshAppMetadata(
      context,
      appId: appId,
      resetVersion: resetVersion,
      allowDisabled: true,
      onBusyChanged: (busy) {
        updating = busy;
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> showMarkUpdatedDialog(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context,
      title: tr('alreadyUpToDateQuestion'),
      confirmText: tr('yesMarkUpdated'),
      autofocusConfirm: settingsProvider.isTV,
    );
    if (!confirmed) return;
    settingsProvider.selectionClick();
    final aim = appsProvider.apps[appId];
    var updatedApp = aim?.app;
    if (updatedApp != null) {
      updatedApp = updatedApp.copyWith(
        installedVersion: updatedApp.latestVersion,
      );
      unawaited(appsProvider.saveApps([updatedApp]));
    }
  }

  Future<Map<String, dynamic>?> showAdditionalOptionsDialog(
    BuildContext context,
    AppInMemory? app,
  ) {
    return showAdditionalOptionsPage(context, source, app, hybrid: _hybrid);
  }

  void handleAdditionalOptionChanges(
    Map<String, dynamic>? values,
    BuildContext context,
    AppInMemory? app,
  ) {
    if (app == null || values == null) return;
    unawaited(
      applyAdditionalOptionChanges(
        context,
        source,
        app,
        values,
        onBusyChanged: (busy) {
          updating = busy;
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Future<List<String>> installOrUpdate(
    BuildContext context,
    AppInMemory? app,
  ) async {
    try {
      final trackOnly = app?.app.settings.getBool('trackOnly') == true;
      final successMessage = app?.app.installedVersion == null
          ? tr('installed')
          : tr('appsUpdated');
      final np = Provider.of<NotificationsProvider>(context, listen: false);
      settingsProvider.heavyImpact();
      final res = await appsProvider.downloadAndInstallLatestApps([
        appId,
      ], appNavigatorKey.currentContext);
      if (res.isNotEmpty && !trackOnly && context.mounted) {
        showMessage(successMessage, context);
      }
      if (res.isNotEmpty) {
        unawaited(np.cancel(updateNotificationId));
        unawaited(
          np.cancel(
            SilentUpdateAttemptNotification([], id: res[0].hashCode).id,
          ),
        );
      }
      return res;
    } catch (e) {
      if (context.mounted) showError(e, context);
      return <String>[];
    }
  }

  void resetInstallStatus(AppInMemory? app) {
    if (app == null) return;
    app.app = app.app.copyWith(installedVersion: null);
    unawaited(appsProvider.saveApps([app.app]));
  }

  void toggleAppDisabled(AppInMemory? app) {
    if (app == null) return;
    settingsProvider.selectionClick();
    app.app = app.app.copyWith(disabled: !app.app.disabled);
    unawaited(appsProvider.saveApps([app.app]));
  }

  void toggleSkippedVersion(AppInMemory app) {
    settingsProvider.selectionClick();
    final skipped = app.app.skippedVersion == app.app.latestVersion;
    app.app = app.app.copyWith(
      skippedVersion: skipped ? null : app.app.latestVersion,
    );
    unawaited(appsProvider.saveApps([app.app]));
  }

  Future<bool> removeApp(BuildContext context, AppInMemory? app) async {
    if (app == null) return false;
    return await appsProvider.removeAppsWithModal(context, [app.app]) == true;
  }

  void openAppSettings(AppInMemory? app) {
    if (app == null) return;
    appsProvider.openAppSettings(app.app.id);
  }

  void updateAppIcon() {
    appsProvider.updateAppIcon(appId, ignoreCache: true);
  }

  void _closePage() {
    if (!mounted) return;
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleInstallOrUpdate(
    BuildContext context,
    AppInMemory? app,
  ) async {
    final res = await installOrUpdate(context, app);
    if (res.isNotEmpty && mounted) {
      _closePage();
    }
  }

  Widget _getAppWebView(BuildContext context, AppInMemory? app) {
    if (app == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_webViewError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacings.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 16),
              Text(tr('webviewLoadError')),
              Text(
                _webViewError!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  setState(() {
                    _webViewError = null;
                    webViewLoaded = false;
                  });
                },
                child: Text(tr('retry')),
              ),
            ],
          ),
        ),
      );
    }
    final webController = ensureWebViewController(app.app.url)
      ..setBackgroundColor(Theme.of(context).colorScheme.surface);
    return WebViewWidget(
      key: ObjectKey(webController),
      controller: webController,
    );
  }

  AppBar _appScreenAppBar({String? title}) => AppBar(
    automaticallyImplyLeading: widget.onClose == null,
    leading: widget.onClose != null
        ? IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: _closePage,
          )
        : null,
    title: title == null ? null : Text(title),
  );

  int? _detailDownloadSize(AppInMemory? app) {
    if (app == null || app.app.settings.getBool('trackOnly')) return null;
    final data = app.app;
    if (data.apkUrls.isEmpty) return data.apkSizeBytes;
    final index = data.preferredApkIndex >= 0 &&
            data.preferredApkIndex < data.apkUrls.length
        ? data.preferredApkIndex
        : 0;
    final key = '${data.id}|${data.apkUrls[index].value}';
    return _sizeProbeKey == key
        ? _probedDownloadSize ?? data.apkSizeBytes
        : data.apkSizeBytes;
  }

  String _primaryActionLabel(AppInMemory? app) {
    final installedVersion = app?.app.installedVersion;
    if (installedVersion != null &&
        installedVersion == app?.app.latestVersion) {
      return tr('updatedStatus');
    }
    final trackOnly = app?.app.settings.getBool('trackOnly') == true;
    if (installedVersion == null) {
      return trackOnly ? tr('markInstalled') : tr('install');
    }
    return trackOnly ? tr('markUpdated') : tr('update');
  }

  Widget _getPrimaryButton(
    BuildContext context,
    AppInMemory? app,
    bool areDownloadsRunning, {
    bool hybrid = false,
  }) {
    final installed = app?.app.installedVersion;
    final latest = app?.app.latestVersion;
    final hasAction =
        app != null &&
        !updating &&
        (!hybrid || app.downloadProgress == null) &&
        (installed == null || installed != latest) &&
        !areDownloadsRunning;
    final onPressed = hasAction
        ? () => _handleInstallOrUpdate(context, app)
        : null;
    final downloadSize = hybrid ? _detailDownloadSize(app) : _probedDownloadSize;
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_primaryActionLabel(app)),
        if (downloadSize != null)
          Builder(
            builder: (context) => Text(
              formatBytes(downloadSize),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: DefaultTextStyle.of(context).style.color,
              ),
            ),
          ),
      ],
    );
    return FilledButton.icon(
      style: hybrid ? accentActionStyle(context) : null,
      onPressed: onPressed,
      autofocus:
          hasAction &&
          widget.onClose == null &&
          context.read<SettingsProvider>().isTV,
      icon: Icon(
        installed == null
            ? Icons.download_outlined
            : Icons.system_update_alt_rounded,
      ),
      label: label,
    );
  }

  List<Widget> _getSecondaryActions(
    BuildContext context,
    AppInMemory? app,
    AppSource? source,
    AppsProvider appsProvider,
    SettingsProvider settingsProvider,
    bool showAppWebpageFinal,
    bool isVersionDetectionStandard,
    bool trackOnly, {
    VoidCallback? onShowInfo,
  }) {
    return <Widget>[
      if (source != null && source.hasAppSpecificSettings)
        IconButton(
          onPressed: app?.downloadProgress != null || updating
              ? null
              : () async {
                  final values = await showAdditionalOptionsDialog(
                    context,
                    app,
                  );
                  if (context.mounted) {
                    handleAdditionalOptionChanges(values, context, app);
                  }
                },
          tooltip: tr('additionalOptions'),
          icon: const Icon(Icons.edit),
        ),
      if (app != null && app.installedInfo != null)
        IconButton(
          onPressed: () {
            openAppSettings(app);
          },
          icon: const Icon(Icons.settings),
          tooltip: tr('settings'),
        ),
      if (app != null && showAppWebpageFinal)
        IconButton(
          onPressed: onShowInfo ?? () async {
            updateAppIcon();
            if (!context.mounted) return;
            unawaited(
              showDialog(
                context: context,
                builder: (BuildContext ctx) =>
                    AppInfoDialog(app: app, appsProvider: appsProvider),
              ),
            );
          },
          icon: const Icon(Icons.more_horiz),
          tooltip: tr('more'),
        ),
      if (app?.app.releaseUrl?.isNotEmpty == true)
        IconButton(
          onPressed: () => unawaited(
                launchUrlString(
                  app!.app.releaseUrl!,
                  mode: LaunchMode.externalApplication,
                ),
              ),
          tooltip: tr('openReleasePage'),
          icon: const Icon(Icons.open_in_new),
        ),
      if (app?.app.installedVersion != null &&
          app?.app.installedVersion != app?.app.latestVersion &&
          !isVersionDetectionStandard &&
          !trackOnly)
        IconButton(
          onPressed: app?.downloadProgress != null || updating
              ? null
              : () => showMarkUpdatedDialog(context),
          tooltip: tr('markUpdated'),
          icon: const Icon(Icons.done),
        ),
      if (app != null &&
          !trackOnly &&
          canSkipLatestVersion(app.app, settingsProvider))
        IconButton(
          onPressed: app.downloadProgress != null || updating
              ? null
              : () => toggleSkippedVersion(app),
          tooltip: app.app.skippedVersion == app.app.latestVersion
              ? tr('stopSkippingVersion')
              : tr('skipThisVersion'),
          icon: Icon(
            app.app.skippedVersion == app.app.latestVersion
                ? Icons.undo_rounded
                : Icons.skip_next_rounded,
          ),
        ),
      if ((!isVersionDetectionStandard || trackOnly) &&
          app?.app.installedVersion != null &&
          app?.app.installedVersion == app?.app.latestVersion)
        IconButton(
          onPressed: updating
              ? null
              : () {
                  settingsProvider.selectionClick();
                  resetInstallStatus(app);
                },
          icon: const Icon(Icons.restore_rounded),
          tooltip: tr('resetInstallStatus'),
        ),
      if (app != null)
        IconButton(
          onPressed: app.downloadProgress != null || updating
              ? null
              : () => toggleAppDisabled(app),
          tooltip: app.app.disabled ? tr('enableApp') : tr('disableApp'),
          icon: Icon(
            app.app.disabled ? Icons.play_arrow_rounded : Icons.block_outlined,
          ),
        ),
      IconButton(
        onPressed: app == null || app.downloadProgress != null || updating
            ? null
            : () {
                removeApp(context, app).then((removed) {
                  if (removed) {
                    _closePage();
                  }
                });
              },
        tooltip: tr('remove'),
        icon: const Icon(Icons.delete_outline),
      ),
    ];
  }

  Widget _hybridSectionChild(Widget child) {
    if (child is SizedBox || child is Tooltip) return child;
    if (child is CertificateHashText) {
      return CertificateHashText(
        packageName: child.packageName,
        hash: child.hash,
        textAlign: child.textAlign,
        style: child.style,
        horizontalPadding: AppSpacings.lg,
      );
    }
    if (child is Padding && child.child is InkWell) {
      final ink = child.child! as InkWell;
      return Padding(
        padding: child.padding,
        child: InkWell(
          onTap: ink.onTap,
          borderRadius: ink.borderRadius,
          child: Padding(padding: AppPaddings.rowHorizontal, child: ink.child),
        ),
      );
    }
    return Padding(padding: AppPaddings.rowHorizontal, child: child);
  }

  Widget _buildSection(
    bool isFirst,
    bool isLast, {
    required List<Widget> children,
    EdgeInsetsGeometry? padding,
  }) {
    final sectionPadding = padding ?? AppPaddings.cardInner;
    return SliverToBoxAdapter(
      child: Padding(
        padding: _hybrid ? EdgeInsets.zero : AppPaddings.page,
        child: ConnectedCard(
          flattenInHybrid: _hybrid,
          isFirst: isFirst,
          isLast: isLast,
          padding: _hybrid && padding == null
              ? EdgeInsets.zero
              : sectionPadding,
          child: Column(
            crossAxisAlignment: _hybrid ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: _hybrid && padding == null
                ? children.map(_hybridSectionChild).toList()
                : children,
          ),
        ),
      ),
    );
  }

  Widget _repoRenameInfoRow(IconData icon, String title, String subtitle) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      spacing: AppSpacings.md,
      children: [
        Icon(icon, size: 24, color: cs.onSurfaceVariant),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: tt.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              Text(
                subtitle,
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Banner shown when a repository rename was detected, letting the user adopt
  /// the new URL (which resumes update checks) or dismiss it. Returns no slivers
  /// when there is no pending rename.
  List<Widget> _buildRepoRenameSection(
    AppInMemory? app,
    AppsProvider appsProvider,
  ) {
    if (app?.app.hasPendingRepoRename != true) return const [];
    final appId = app!.app.id;
    final pendingUrl = app.app.pendingRepoRenameUrl!;
    return [
      const SliverToBoxAdapter(child: SizedBox(height: AppSpacings.sectionGap)),
      SliverToBoxAdapter(
        child: Padding(
          padding: _hybrid ? EdgeInsets.zero : AppPaddings.page,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.connectedGap,
            children: [
              ConnectedCard(
                flattenInHybrid: _hybrid,
                padding: _hybrid ? AppPaddings.rowHorizontal : EdgeInsets.zero,
                isFirst: true,
                isLast: false,
                child: _repoRenameInfoRow(
                  Icons.info_outline_rounded,
                  tr('repoRenamed'),
                  tr('repoRenamedExplanation'),
                ),
              ),
              ConnectedCard(
                flattenInHybrid: _hybrid,
                padding: _hybrid ? AppPaddings.rowHorizontal : EdgeInsets.zero,
                isFirst: false,
                isLast: false,
                child: _repoRenameInfoRow(
                  Icons.link_rounded,
                  tr('newUrl'),
                  pendingUrl,
                ),
              ),
              ConnectedCard(
                flattenInHybrid: _hybrid,
                isFirst: false,
                isLast: true,
                child: Row(
                  spacing: AppSpacings.md,
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: _hybrid ? OutlinedButton.styleFrom(
                          side: BorderSide.none,
                          foregroundColor: Theme.of(context).colorScheme.primary,
                        ) : null,
                        onPressed: () =>
                            appsProvider.updatePendingRepoRename(appId, null),
                        child: Text(tr('dismiss')),
                      ),
                    ),
                    Expanded(
                      child: FilledButton.tonal(
                        style: _hybrid ? FilledButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: Theme.of(context).colorScheme.primary,
                        ) : null,
                        onPressed: () async {
                          await appsProvider.acceptRepoRename(
                            appId,
                            pendingUrl,
                          );
                          if (mounted) unawaited(getUpdate(context));
                        },
                        child: Text(tr('updateUrl')),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _buildHeaderSection(AppInMemory? app, bool areDownloadsRunning) {
    return _buildSection(
      true,
      true,
      padding: EdgeInsets.zero,
      children: [
        AppHeaderCard(
          icon: _AppLaunchIcon(
            packageId: app?.installedInfo != null ? app!.app.id : null,
            name: app?.name ?? tr('app'),
            bytes: app?.icon,
          ),
          name: app?.name ?? tr('app'),
          author: app?.author ?? tr('unknown'),
          isTV: settingsProvider.isTV,
          hybrid: _hybrid,
          primaryAction: _hybrid
              ? _getPrimaryButton(context, app, areDownloadsRunning, hybrid: true)
              : null,
          primaryActionLabel: _hybrid ? _primaryActionLabel(app) : null,
        ),
      ],
    );
  }

  String _installedVersionLabel(App? app) {
    var label = appInstalledVersionText(app);
    if (app?.installedVersion != app?.latestVersion) {
      label += '\n${app?.latestVersion} ${tr('latest')}';
      if (app?.skippedVersion != null &&
          app?.skippedVersion == app?.latestVersion) {
        label += ' (${tr('versionSkipped')})';
      }
    }
    return label;
  }

  Future<void> _setAutoDisabledSetting(String setting, bool enable) async {
    final aim = appsProvider.apps[appId];
    if (aim == null) return;
    try {
      final settings = Map<String, dynamic>.from(aim.app.additionalSettings);
      if (setting == extractVersionFromApkSetting) {
        if (enable) {
          settings[versionSourceSetting] = VersionSource.apk.name;
          syncVersionSourceSettings(
            settings,
            VersionSource.apk,
            SourceProvider()
                .getSource(aim.app.url, overrideSource: aim.app.overrideSource)
                .versionCapabilities,
          );
        } else {
          settings[versionSourceSetting] = VersionSource.pseudo.name;
          syncVersionSourceSettings(
            settings,
            VersionSource.pseudo,
            SourceProvider()
                .getSource(aim.app.url, overrideSource: aim.app.overrideSource)
                .versionCapabilities,
          );
        }
      } else if (enable) {
        setInstalledVersionMatch(settings, InstalledVersionMatch.name);
      }
      removeAutoDisabledSettingNotice(settings, setting);
      if (!enable && setting == extractVersionFromApkSetting) {
        removeAutoDisabledSettingNotice(settings, versionDetectionSetting);
      }
      await appsProvider.saveApps(
        [aim.app.copyWith(additionalSettings: settings)],
        attemptToCorrectInstallStatus: false,
        reuseInstalledInfo: true,
      );
      if (!enable || !mounted) return;
      await refreshAppMetadata(
        context,
        appId: appId,
        resetVersion: false,
        allowDisabled: true,
        onBusyChanged: (busy) {
          updating = busy;
          if (mounted) setState(() {});
        },
      );
    } catch (e) {
      if (mounted) showError(e, context);
    }
  }

  List<Widget> _buildVersionInfoSections(AppInMemory? app) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final trackOnly = app?.app.settings.getBool('trackOnly') == true;
    final pseudo = app?.app != null && isVersionPseudo(app!.app);
    final activeNotices = app?.app == null
        ? const <String, String>{}
        : activeAutoDisabledSettingNotices(app!.app);
    final apkCount = app?.app.apkUrls.length ?? 0;
    final changeLogFn = app != null ? getChangeLogFn(context, app.app) : null;
    final appData = app?.app;
    final UpdateHealthConfig? updateHealthConfig =
        appData == null || appData.disabled
        ? null
        : resolveUpdateHealthConfig(
            appData.additionalSettings,
            settingsProvider,
          );
    final updateHealthReasons = updateHealthConfig == null
        ? const <UpdateHealthReason>[]
        : evaluateUpdateHealthReasons(appData!, updateHealthConfig);
    final updateHealthIgnored =
        updateHealthConfig != null && isUpdateHealthIgnored(appData!);
    return [
      _buildSection(
        true,
        false,
        children: [
          if (trackOnly) _detailNote(tr('xIsTrackOnly', args: [tr('app')])),
          if (pseudo &&
              !activeNotices.containsKey(extractVersionFromApkSetting))
            _detailNote(tr('pseudoVersionInUse')),
          if (app?.app != null)
            AutoDisabledSettingNotice(
              app: app!.app,
              onTurnOn: (setting) =>
                  unawaited(_setAutoDisabledSetting(setting, true)),
              onKeepOff: (setting) =>
                  unawaited(_setAutoDisabledSetting(setting, false)),
            ),
          Text(
            _installedVersionLabel(app?.app),
            style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          if (apkCount > 0)
            _detailNote(
              apkCount == 1 ? app!.app.apkUrls[0].key : plural('apk', apkCount),
            ),
          if (changeLogFn != null || app?.app.releaseDate != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: InkWell(
                onTap: changeLogFn,
                borderRadius: BorderRadius.circular(AppRadii.inline),
                child: Text(
                  app?.app.releaseDate == null
                      ? tr('changes')
                      : app!.app.releaseDate!
                            .toLocal()
                            .toString()
                            .split('.')
                            .first,
                  style: tt.bodyMedium?.copyWith(
                    color: changeLogFn != null
                        ? cs.primary
                        : cs.onSurfaceVariant,
                    fontStyle: changeLogFn != null ? FontStyle.italic : null,
                    decoration: changeLogFn != null
                        ? TextDecoration.underline
                        : null,
                  ),
                ),
              ),
            ),
          if (updateHealthReasons.isNotEmpty || updateHealthIgnored)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: InkWell(
                onTap: () => NavHelper.pushUpdateHealthPage(context, hybrid: _hybrid),
                borderRadius: BorderRadius.circular(AppRadii.inline),
                child: Row(
                  children: [
                    Icon(
                      updateHealthIgnored
                          ? Icons.info_outline
                          : Icons.warning_amber_rounded,
                      size: 16,
                      color: updateHealthIgnored
                          ? cs.onSurfaceVariant
                          : cs.error,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        tr(
                          updateHealthLinkLabelKey(
                            ignored: updateHealthIgnored,
                            reasons: updateHealthReasons,
                          ),
                        ),
                        style: tt.bodyMedium?.copyWith(
                          color: cs.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      SliverToBoxAdapter(
        child: SizedBox(height: _hybrid ? AppSpacings.sm : AppSpacings.xs),
      ),
      _buildSection(
        false,
        true,
        children: [
          Text(
            tr(
              'lastUpdateCheckX',
              args: [
                app?.app.lastUpdateCheck
                        ?.toLocal()
                        .toString()
                        .split('.')
                        .first ??
                    tr('never'),
              ],
            ),
            style: tt.bodyMedium,
          ),
        ],
      ),
    ];
  }

  Widget _detailNote(String text) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    );
  }

  /// Renders the source-provided "about" markdown, when present, as its own
  /// section so it fits the sectioned detail layout.
  List<Widget> _buildAboutSection(AppInMemory? app) {
    final about = app?.app.additionalSettings['about'];
    if (about is! String || about.isEmpty) return const [];
    // Reuse the built MarkdownBody while the content is unchanged: returning
    // the identical widget instance lets Flutter skip re-parsing it on every
    // rebuild (download ticks, probes, etc.).
    final cacheKey = '$about|${Theme.of(context).cardColor.toARGB32()}';
    if (_aboutCacheKey != cacheKey || _aboutCache == null) {
      _aboutCacheKey = cacheKey;
      _aboutCache = LegacyMaterialBridge(
        child: MarkdownBody(
          data: about,
          styleSheet: MarkdownStyleSheet(
            blockquoteDecoration: BoxDecoration(
              color: Theme.of(context).cardColor,
            ),
          ),
          onTapLink: (text, href, title) {
            if (href != null) {
              unawaited(
                launchUrlString(href, mode: LaunchMode.externalApplication),
              );
            }
          },
          extensionSet: md.ExtensionSet(
            md.ExtensionSet.gitHubFlavored.blockSyntaxes,
            [
              md.EmojiSyntax(),
              ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
            ],
          ),
        ),
      );
    }
    return [
      const SliverToBoxAdapter(child: SizedBox(height: AppSpacings.sectionGap)),
      _buildSection(true, true, children: [_aboutCache!]),
    ];
  }

  List<Widget> _buildSourceInfoSections(
    AppInMemory? app,
    AppsProvider appsProvider,
    bool certs,
    bool hasAssets,
  ) {
    final theme = Theme.of(context);
    final widgets = <Widget>[
      _buildSection(
        true,
        certs || hasAssets ? false : true,
        children: [
          Tooltip(
            message: tr('copyToClipboard'),
            child: GestureDetector(
              onLongPress: () {
                copyToClipboard(context, app?.app.url ?? '');
              },
              child: LinkText(
                text: app?.app.url ?? '',
                url: app?.app.url ?? '',
                padding: _hybrid ? AppPaddings.rowHorizontal : null,
                style: const TextStyle(fontStyle: FontStyle.italic),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            app?.app.id ?? '',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ];
    if (certs) {
      final a = app!;
      widgets.addAll([
        SliverToBoxAdapter(
          child: SizedBox(height: _hybrid ? AppSpacings.sm : AppSpacings.xs),
        ),
        _buildSection(
          false,
          !hasAssets,
          children: [
            Text(
              '${plural('certificateHash', a.certificateHashes.length)}'
              '${a.hasMultipleSigners ? " (${tr('multipleSigners')})" : ""}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            ...a.certificateHashes.map(
              (h) => CertificateHashText(packageName: a.app.id, hash: h),
            ),
          ],
        ),
      ]);
    }
    if (hasAssets) {
      widgets.addAll([
        SliverToBoxAdapter(
          child: SizedBox(height: _hybrid ? AppSpacings.sm : AppSpacings.xs),
        ),
        _buildSection(
          false,
          true,
          padding: _hybrid ? AppPaddings.rowHorizontal : const EdgeInsets.all(0),
          children: [
            Align(
              alignment: Alignment.center,
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: accentActionStyle(context),
                  onPressed: app?.app == null || updating
                      ? null
                      : () async {
                          try {
                            await appsProvider.downloadAppAssets([
                              app!.app.id,
                            ], context);
                          } catch (e) {
                            if (mounted) {
                              showError(e, context);
                            }
                          }
                        },
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: Text(
                    tr(
                      'downloadX',
                      args: [lowerCaseIfEnglish(tr('releaseAsset'))],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ]);
    }
    return widgets;
  }

  Widget _buildCategorySection(AppInMemory? app, AppsProvider appsProvider) {
    return _buildSection(
      true,
      true,
      padding: _hybrid ? EdgeInsets.zero : null,
      children: [
        CategorySelector(
          alignment: WrapAlignment.start,
          selected: app?.app.categories.toSet() ?? {},
          onManage: context.read<SettingsProvider>().isTV
              ? () => showCategoryManagerDialog(context)
              : null,
          onChanged: (categories) {
            if (app != null) {
              app.app = app.app.copyWith(categories: categories.toList());
              unawaited(appsProvider.saveApps([app.app]));
            }
          },
        ),
      ],
    );
  }

  void _ensureDetailIcon(AppInMemory? app) {
    final installed = app?.installedInfo;
    if (app == null || installed == null || app.icon != null) return;
    final id = app.app.id;
    final key = '$id|${installed.lastUpdateTime}';
    if (_detailIconLoadKey == key) return;
    _detailIconLoadKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || appId != id || appsProvider.apps[id] == null) return;
      try {
        await appsProvider.updateAppIcon(id);
        if (mounted && appId == id && appsProvider.apps[id]?.icon != null) {
          setState(() {});
        }
      } catch (e) {
        AppLogger.info('Could not load app icon: $e');
      }
    });
  }

  Widget _equalSecondaryActions(List<Widget> actions) {
    if (actions.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableSlots = (constraints.maxWidth / 48).floor();
        final slots = availableSlots < 1 ? 1 : availableSlots;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var start = 0; start < actions.length; start += slots)
              Row(
                children: [
                  for (final action in actions.skip(start).take(slots))
                    Expanded(child: action),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _buildActionsContent(
    AppInMemory? app,
    AppsProvider appsProvider,
    SettingsProvider settingsProvider,
    AppSource? source,
    bool showAppWebpageFinal,
    bool isVersionDetectionStandard,
    bool trackOnly,
    bool areDownloadsRunning,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (app?.downloadProgress != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    label: app!.downloadProgress! >= 0
                        ? tr(
                            'percentProgress',
                            args: [app.downloadProgress!.toInt().toString()],
                          )
                        : tr('installing'),
                    child: LinearProgressIndicator(
                      value: app.downloadProgress! >= 0
                          ? app.downloadProgress! / 100
                          : null,
                    ),
                  ),
                ),
                if (app.downloadProgress! >= 0) ...[
                  const SizedBox(width: AppSpacings.elementGap),
                  DownloadCancelButton(
                    onPressed: () => appsProvider.cancelDownload(widget.appId),
                  ),
                ],
              ],
            ),
          ),
        if (app?.downloadProgress != null &&
            app!.downloadProgress! >= 0 &&
            app.downloadReceivedBytes != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              formatDownloadSize(
                app.downloadReceivedBytes,
                app.downloadTotalBytes,
              )!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final actions = _getSecondaryActions(
                context,
                app,
                source,
                appsProvider,
                settingsProvider,
                showAppWebpageFinal,
                isVersionDetectionStandard,
                trackOnly,
                onShowInfo: _hybrid && showAppWebpageFinal && app != null
                    ? () => NavHelper.pushAppPage(
                          context, widget.appId,
                          showOppositeOfPreferredView: !widget.showOppositeOfPreferredView,
                        )
                    : null,
              );
              if (_hybrid && !showAppWebpageFinal) {
                return _equalSecondaryActions(actions);
              }
              final primary = _getPrimaryButton(
                context, app, areDownloadsRunning, hybrid: _hybrid,
              );
              if (constraints.maxWidth < 280) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _equalSecondaryActions(actions),
                    const SizedBox(height: AppSpacings.elementGap),
                    Align(alignment: AlignmentDirectional.centerEnd, child: primary),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: _equalSecondaryActions(actions)),
                  const SizedBox(width: AppSpacings.elementGap),
                  primary,
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final appsProvider = context.read<AppsProvider>();
    final settingsProvider = context.watch<SettingsProvider>();
    final showAppWebpageFinal =
        (settingsProvider.showAppWebpage &&
            !widget.showOppositeOfPreferredView) ||
        (!settingsProvider.showAppWebpage &&
            widget.showOppositeOfPreferredView);
    final bool areDownloadsRunning = context.select<AppsProvider, bool>(
      (p) => p.areDownloadsRunning(),
    );
    // Subscribe to this app's download progress so the page rebuilds as it
    // changes: DownloadState.progress is a ValueNotifier and does not notify
    // the provider's listeners.
    context.select<AppsProvider, double?>(
      (p) => p.apps[widget.appId]?.downloadProgress,
    );

    final AppInMemory? app = cachedApp(
      context.select<AppsProvider, AppInMemory?>((p) => p.apps[widget.appId]),
    );
    if (app != null &&
        shouldProbeDownloadSize(
          checkUpdateOnDetailPage: settingsProvider.checkUpdateOnDetailPage,
          hasDownload: app.downloadProgress != null,
          updating: updating,
          areDownloadsRunning: areDownloadsRunning,
        )) {
      // Probe from a post-frame callback: build must stay side-effect free, and
      // the key guard inside makes repeat scheduling a cheap no-op.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeProbeDownloadSize(app);
      });
    }
    final source = this.source;

    if (!areDownloadsRunning &&
        prevApp == null &&
        app != null &&
        settingsProvider.checkUpdateOnDetailPage) {
      prevApp = app;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) getUpdate(context);
      });
    }
    final trackOnly = app?.app.settings.getBool('trackOnly') == true;

    final bool isVersionDetectionStandard =
        app?.app.settings != null &&
        source != null &&
        resolveVersionPlan(
          source.versionCapabilities,
          app!.app.additionalSettings,
        ).matchingEnabled;

    final certs = app != null && app.certificateHashes.isNotEmpty;
    final hasAssets =
        app?.app.apkUrls.isNotEmpty == true ||
        app?.app.otherAssetUrls.isNotEmpty == true;

    if (_hybrid) {
      _ensureDetailIcon(app);
      return HybridSurface(
        enabled: true,
        child: Scaffold(
          appBar: _appScreenAppBar(title: app?.name ?? tr('app')),
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: Column(
            children: [
              Expanded(
                child: showAppWebpageFinal
                    ? _getAppWebView(context, app)
                    : RefreshIndicator(
                        onRefresh: () async {
                          if (app != null) await getUpdate(context);
                        },
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            const SliverToBoxAdapter(child: SizedBox(height: AppSpacings.sm)),
                            _buildHeaderSection(app, areDownloadsRunning),
                            ..._buildRepoRenameSection(app, appsProvider),
                            const SliverToBoxAdapter(child: SizedBox(height: AppSpacings.sectionGap)),
                            ..._buildVersionInfoSections(app),
                            const SliverToBoxAdapter(child: SizedBox(height: AppSpacings.sectionGap)),
                            ..._buildSourceInfoSections(app, appsProvider, certs, hasAssets),
                            const SliverToBoxAdapter(child: SizedBox(height: AppSpacings.sectionGap)),
                            _buildCategorySection(app, appsProvider),
                            ..._buildAboutSection(app),
                            const SliverToBoxAdapter(child: SizedBox(height: 32)),
                          ],
                        ),
                      ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacings.lg, vertical: 12,
                  ),
                  child: _buildActionsContent(
                    app, appsProvider, settingsProvider, source,
                    showAppWebpageFinal, isVersionDetectionStandard, trackOnly,
                    areDownloadsRunning,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: _appScreenAppBar(title: app?.name ?? tr('app')),
      floatingActionButton: showAppWebpageFinal
          ? FloatingActionButton(
              heroTag: null,
              onPressed: () {
                settingsProvider.selectionClick();
                NavHelper.pushAppPage(
                  context,
                  widget.appId,
                  showOppositeOfPreferredView: true,
                );
              },
              tooltip: tr('more'),
              child: const Icon(Icons.info_outline),
            )
          : null,
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: showAppWebpageFinal
          ? _getAppWebView(context, app)
          : Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      if (app != null) {
                        await getUpdate(context);
                      }
                    },
                    child: CustomScrollView(
                      slivers: [
                        const SliverToBoxAdapter(
                          child: SizedBox(height: AppSpacings.sm),
                        ),
                        _buildHeaderSection(app, areDownloadsRunning),
                        ..._buildRepoRenameSection(app, appsProvider),
                        const SliverToBoxAdapter(
                          child: SizedBox(height: AppSpacings.sectionGap),
                        ),
                        ..._buildVersionInfoSections(app),
                        const SliverToBoxAdapter(
                          child: SizedBox(height: AppSpacings.sectionGap),
                        ),
                        ..._buildSourceInfoSections(
                          app,
                          appsProvider,
                          certs,
                          hasAssets,
                        ),
                        const SliverToBoxAdapter(
                          child: SizedBox(height: AppSpacings.sectionGap),
                        ),
                        _buildCategorySection(app, appsProvider),
                        ..._buildAboutSection(app),
                        const SliverToBoxAdapter(child: SizedBox(height: 32)),
                      ],
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    border: Border(
                      top: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: SafeArea(
                    top: false,
                    child: _buildActionsContent(
                      app,
                      appsProvider,
                      settingsProvider,
                      source,
                      showAppWebpageFinal,
                      isVersionDetectionStandard,
                      trackOnly,
                      areDownloadsRunning,
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _AppLaunchIcon extends StatefulWidget {
  const _AppLaunchIcon({
    required this.packageId,
    required this.name,
    required this.bytes,
  });

  final String? packageId;
  final String name;
  final Uint8List? bytes;

  @override
  State<_AppLaunchIcon> createState() => _AppLaunchIconState();
}

class _AppLaunchIconState extends State<_AppLaunchIcon> {
  late Future<bool> _canLaunch;

  Future<bool> _check() => widget.packageId == null
      ? Future.value(false)
      : NativeFeatures.canLaunchApp(widget.packageId!);

  @override
  void initState() {
    super.initState();
    _canLaunch = _check();
  }

  @override
  void didUpdateWidget(covariant _AppLaunchIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageId != widget.packageId) _canLaunch = _check();
  }

  Future<void> _open() async {
    final id = widget.packageId;
    if (id == null) return;
    try {
      final available = await NativeFeatures.canLaunchApp(id);
      if (!mounted || widget.packageId != id) return;
      if (!available) {
        setState(() => _canLaunch = Future.value(false));
        return;
      }
      context.read<SettingsProvider>().lightImpact();
      await packageManager.openApp(id);
    } catch (_) {
      if (mounted && widget.packageId == id) {
        setState(() => _canLaunch = Future.value(false));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _canLaunch,
      builder: (context, snapshot) {
        final enabled = snapshot.connectionState == ConnectionState.done &&
            snapshot.data == true && widget.packageId != null;
        final label = tr('openApp', args: [widget.name]);
        final icon = AppIconAction(
          semanticLabel: enabled ? label : widget.name,
          enabled: enabled,
          borderRadius: 14,
          onTap: enabled ? () => unawaited(_open()) : null,
          child: AppIcon(bytes: widget.bytes, size: 56, radius: 14),
        );
        return enabled ? Tooltip(message: label, child: icon) : icon;
      },
    );
  }
}
