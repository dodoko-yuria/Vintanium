import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/pages/apps.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider);

  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> apps = {};

  @override
  Directory get iconsCacheDir => Directory.systemTemp;

  @override
  bool loadingApps = false;

  @override
  Future<void> waitForAppsToLoad() async {}

  @override
  Completer<List<App>>? updateCheckCompleter;

  @override
  CancellationToken? updateCheckCancellation;

  @override
  final ValueNotifier<double?> refreshProgress = ValueNotifier<double?>(null);

  @override
  void notify() => notifyListeners();

  @override
  Iterable<AppInMemory> getAppValues() => apps.values;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationsProvider implements NotificationsProvider {
  @override
  Future<void> cancel(int id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppInMemory _app(String id, String name, String category) => AppInMemory(
  App(
    id: id,
    url: 'https://example.com/$id',
    author: 'Author',
    name: name,
    installedVersion: '1.0',
    latestVersion: '1.0',
    preferredApkIndex: 0,
    additionalSettings: const {},
    categories: [category],
  ),
  null,
  null,
  null,
);

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  Future<
    ({
      SettingsProvider settings,
      _FakeAppsProvider appsProvider,
      GlobalKey<AppsPageState> pageKey,
    })
  >
  pumpPageThenLoadApps(
    WidgetTester tester, {
    required bool collapseGroupsOnStartup,
    bool classicPhoneLayout = false,
    bool useNewActionsPanel = true,
    AppActionsPosition appActionsPosition = AppActionsPosition.top,
  }) async {
    SharedPreferences.setMockInitialValues({
      'tactileFeedbackEnabled': false,
      'checkOnStart': false,
      'collapseGroupsOnStartup': collapseGroupsOnStartup,
      'useNewActionsPanel': useNewActionsPanel,
      'appActionsPosition': appActionsPosition.name,
      'groupBy': GroupByMode.category.name,
      'categories': jsonEncode({'Games': 0xFF4CAF50, 'Tools': 0xFF2196F3}),
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final appsProvider = _FakeAppsProvider(settings);
    final pageKey = GlobalKey<AppsPageState>();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppsProvider>.value(value: appsProvider),
          Provider<NotificationsProvider>.value(
            value: _FakeNotificationsProvider(),
          ),
          Provider<SourceProvider>.value(value: SourceProvider()),
        ],
        child: MaterialApp(
          home: AppsPage(
            key: pageKey,
            classicPhoneLayout: classicPhoneLayout,
          ),
        ),
      ),
    );
    await tester.pump();

    appsProvider.loadingApps = true;
    appsProvider.notify();
    await tester.pump();

    appsProvider.apps = {
      'com.example.game': _app('com.example.game', 'Some Game', 'Games'),
      'com.example.tool': _app('com.example.tool', 'Some Tool', 'Tools'),
    };
    appsProvider.loadingApps = false;
    appsProvider.notify();
    await tester.pumpAndSettle();
    return (
      settings: settings,
      appsProvider: appsProvider,
      pageKey: pageKey,
    );
  }

  testWidgets(
    'groups are collapsed on startup when the apps finish loading after the '
    'first frame',
    (tester) async {
      await pumpPageThenLoadApps(tester, collapseGroupsOnStartup: true);
      expect(find.text('Games'), findsWidgets);
      expect(find.text('Tools'), findsWidgets);
      expect(find.text('Some Game'), findsNothing);
      expect(find.text('Some Tool'), findsNothing);
    },
  );

  testWidgets('groups stay expanded when the setting is off', (tester) async {
    await pumpPageThenLoadApps(tester, collapseGroupsOnStartup: false);
    expect(find.text('Some Game'), findsOneWidget);
    expect(find.text('Some Tool'), findsOneWidget);
  });
  testWidgets(
    'classic groups expand and the classic panel selects visible apps',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpPageThenLoadApps(
        tester,
        collapseGroupsOnStartup: false,
        classicPhoneLayout: true,
        useNewActionsPanel: false,
      );
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.persistentFooterButtons, isNull);
      expect(scaffold.bottomNavigationBar, isNull);
      expect(find.byType(ExpansionTile), findsNWidgets(2));

      await tester.tap(find.text('Games'));
      await tester.pumpAndSettle();
      expect(find.text('Some Game'), findsNothing);
      expect(find.text('Some Tool'), findsOneWidget);

      await tester.tap(find.text('Games'));
      await tester.pumpAndSettle();
      expect(find.text('Some Game'), findsOneWidget);

      final remove = find.ancestor(
        of: find.byIcon(Icons.delete_outline_outlined),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(remove).onPressed, isNull);
      await tester.tap(find.byIcon(Icons.select_all_outlined));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.deselect_outlined), findsOneWidget);
      expect(tester.widget<IconButton>(remove).onPressed, isNotNull);
    },
  );

  testWidgets(
    'classic phone header stays above the list for either panel position',
    (tester) async {
      for (final position in AppActionsPosition.values) {
        await pumpPageThenLoadApps(
          tester,
          collapseGroupsOnStartup: false,
          classicPhoneLayout: true,
          useNewActionsPanel: false,
          appActionsPosition: position,
        );
        expect(find.byType(CompactPageHeader), findsOneWidget);
        expect(find.text('Apps'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Apps')).dy,
          lessThan(tester.getTopLeft(find.text('Some Game')).dy),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'classic phone header remains when the app database is empty',
    (tester) async {
      final page = await pumpPageThenLoadApps(
        tester,
        collapseGroupsOnStartup: false,
        classicPhoneLayout: true,
        useNewActionsPanel: false,
      );
      page.appsProvider.apps = {};
      page.appsProvider.notify();
      await tester.pumpAndSettle();
      expect(find.byType(CompactPageHeader), findsOneWidget);
      expect(find.text('Apps'), findsOneWidget);

      page.settings.useNewActionsPanel = true;
      await tester.pumpAndSettle();
      expect(find.byType(CompactPageHeader), findsOneWidget);
      expect(find.text('Apps'), findsOneWidget);
    },
  );

  testWidgets(
    'classic phone app icons toggle selection in both panel modes',
    (tester) async {
      final semantics = tester.ensureSemantics();
      for (final useNewActionsPanel in [false, true]) {
        final page = await pumpPageThenLoadApps(
          tester,
          collapseGroupsOnStartup: false,
          classicPhoneLayout: true,
          useNewActionsPanel: useNewActionsPanel,
        );
        expect(find.bySemanticsLabel('Select Some Game'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('Select Some Game'));
        await tester.pumpAndSettle();
        expect(
          page.pageKey.currentState!.selectedAppIds,
          {'com.example.game'},
        );
        expect(find.bySemanticsLabel('Deselect Some Game'), findsOneWidget);
        expect(find.byType(CompactPageHeader), findsOneWidget);
        final headerTitle = find.descendant(
          of: find.byType(CompactPageHeader),
          matching: find.byType(Text),
        );
        expect(
          tester.widget<Text>(headerTitle.first).data,
          useNewActionsPanel ? '1' : 'Apps',
        );
        await tester.tap(find.bySemanticsLabel('Deselect Some Game'));
        await tester.pumpAndSettle();
        expect(page.pageKey.currentState!.selectedAppIds, isEmpty);
        expect(tester.widget<Text>(headerTitle.first).data, 'Apps');
        await tester.pumpWidget(const SizedBox.shrink());
      }
      semantics.dispose();
    },
  );
}
