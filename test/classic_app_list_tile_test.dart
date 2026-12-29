import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TileAppsProvider extends ChangeNotifier implements AppsProvider {
  _TileAppsProvider(this.app, this.settingsProvider);

  final AppInMemory app;

  @override
  final SettingsProvider settingsProvider;

  @override
  Directory get iconsCacheDir => Directory.systemTemp;

  @override
  Map<String, AppInMemory> get apps => {app.app.id: app};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  Future<void> pumpTile(
    WidgetTester tester, {
    required bool classic,
    required AppListDensity density,
    bool iconSelectionEnabled = false,
    bool actionSelectionEnabled = false,
    bool multiSelected = false,
    void Function()? onToggleSelected,
  }) async {
    SharedPreferences.setMockInitialValues({
      'appListDensity': density.name,
      'tactileFeedbackEnabled': false,
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final app = AppInMemory(
      App(
        id: 'test.vintanium.tile',
        url: 'https://github.com/example/app',
        author: 'Author',
        name: 'Example',
        installedVersion: '1.0',
        latestVersion: '1.0',
        preferredApkIndex: 0,
        additionalSettings: const {},
        releaseDate: DateTime(2026, 1, 1, 12),
        changeLog: 'Changes',
      ),
      null,
      null,
      null,
    );
    final apps = _TileAppsProvider(app, settings);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          Provider<NotificationsProvider>(create: (_) => NotificationsProvider()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AppListTile(
              appInMemory: app,
              settingsProvider: settings,
              appsProvider: apps,
              multiSelected: multiSelected,
              detailSelected: false,
              autofocus: false,
              classicPhoneStyle: classic,
              actionSelectionEnabled: actionSelectionEnabled,
              iconSelectionEnabled: iconSelectionEnabled,
              onTap: () {},
              onToggleSelected: onToggleSelected ?? () {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('classic standard tiles use the donor ListTile layout', (
    tester,
  ) async {
    await pumpTile(tester, classic: true, density: AppListDensity.standard);

    final tile = tester.widget<ListTile>(find.byType(ListTile));
    expect(tile.contentPadding, isNull);
    expect(tile.minLeadingWidth, isNull);
    expect(tile.horizontalTitleGap, isNull);
    expect(tile.titleAlignment, isNull);
    expect(tile.minVerticalPadding, isNull);
    expect(tile.dense, isNull);
    expect(
      find.descendant(
        of: find.byType(AppIconWidget),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AppIconWidget),
        matching: find.byType(AppIcon),
      ),
      findsOneWidget,
    );
    expect(find.text('1.0'), findsOneWidget);
    final date = tester.widget<Text>(find.text('2026-01-01'));
    expect(date.style?.fontStyle, FontStyle.italic);
    expect(date.style?.decoration, TextDecoration.underline);
  });

  testWidgets('other densities retain their icon sizes', (tester) async {
    await pumpTile(tester, classic: true, density: AppListDensity.compact);
    expect(tester.widget<AppIconWidget>(find.byType(AppIconWidget)).size, 36);

    await pumpTile(
      tester,
      classic: true,
      density: AppListDensity.dense,
      iconSelectionEnabled: true,
    );
    expect(find.byType(AppIconWidget), findsNothing);

    await pumpTile(tester, classic: false, density: AppListDensity.standard);
    expect(tester.getSize(find.byType(AppIconWidget)), const Size(44, 44));
    expect(
      DefaultTextStyle.of(tester.element(find.text('1.0'))).style.fontSize,
      14,
    );
  });

  testWidgets(
    'icon selection is separate from classic selection visuals',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var toggles = 0;
      await pumpTile(
        tester,
        classic: true,
        density: AppListDensity.standard,
        iconSelectionEnabled: true,
        onToggleSelected: () => toggles++,
      );

      expect(find.bySemanticsLabel('Select Example'), findsOneWidget);
      await tester.tap(find.byType(AppIconAction));
      await tester.pump();
      expect(toggles, 1);
      expect(find.byIcon(Icons.check_rounded), findsNothing);

      await pumpTile(
        tester,
        classic: true,
        density: AppListDensity.standard,
        iconSelectionEnabled: true,
        multiSelected: true,
      );
      expect(find.bySemanticsLabel('Deselect Example'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsNothing);

      await pumpTile(
        tester,
        classic: true,
        density: AppListDensity.dense,
        iconSelectionEnabled: true,
        actionSelectionEnabled: true,
        multiSelected: true,
      );
      expect(find.byType(AppIconWidget), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      semantics.dispose();
    },
  );
}
