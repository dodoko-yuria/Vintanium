import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/pages/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
    _FakeAppsProvider(this.settingsProvider, this.apps);

    @override
    final SettingsProvider settingsProvider;

    @override
    Map<String, AppInMemory> apps;

    @override
    dynamic noSuchMethod(Invocation invocation) =>
        super.noSuchMethod(invocation);
}

class _FakeNotificationsProvider implements NotificationsProvider {
    @override
    dynamic noSuchMethod(Invocation invocation) =>
        super.noSuchMethod(invocation);
}

void main() {
    final english =
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>;
    final russian =
        jsonDecode(File('assets/translations/ru.json').readAsStringSync())
            as Map<String, dynamic>;

    setUpAll(() {
        Localization.load(
            const Locale('en'),
            translations: Translations(english),
        );
    });

    Future<void> pumpAppPage(
        WidgetTester tester, {
        required String? installedVersion,
        required String latestVersion,
        required bool trackOnly,
    }) async {
        const appId = 'com.example.app';
        SharedPreferences.setMockInitialValues({
            'checkUpdateOnDetailPage': false,
            'tactileFeedbackEnabled': false,
        });
        final settings = SettingsProvider()
            ..prefs = await SharedPreferences.getInstance();
        final app = App(
            id: appId,
            url: 'https://github.com/example/app',
            author: 'Example',
            name: 'Example',
            installedVersion: installedVersion,
            latestVersion: latestVersion,
            preferredApkIndex: 0,
            additionalSettings: {'trackOnly': trackOnly},
        );
        final appsProvider = _FakeAppsProvider(settings, {
            appId: AppInMemory(app, null, null, null),
        });

        await tester.pumpWidget(
            MultiProvider(
                providers: [
                    ChangeNotifierProvider<SettingsProvider>.value(
                        value: settings,
                    ),
                    ChangeNotifierProvider<AppsProvider>.value(
                        value: appsProvider,
                    ),
                    Provider<NotificationsProvider>.value(
                        value: _FakeNotificationsProvider(),
                    ),
                    Provider<SourceProvider>.value(value: SourceProvider()),
                ],
                child: const MaterialApp(home: AppPage(appId: appId)),
            ),
        );
        await tester.pumpAndSettle();
    }

    void expectPrimaryAction(
        WidgetTester tester,
        String label, {
        required bool enabled,
    }) {
        final button = tester.widget<FilledButton>(
            find.widgetWithText(FilledButton, label),
        );
        expect(button.onPressed, enabled ? isNotNull : isNull);
    }

    testWidgets('up-to-date apps show Updated and keep the button disabled', (
        tester,
    ) async {
        await pumpAppPage(
            tester,
            installedVersion: '2.0',
            latestVersion: '2.0',
            trackOnly: false,
        );

        expectPrimaryAction(tester, 'Updated', enabled: false);
    });

    testWidgets('up-to-date track-only apps show Updated', (tester) async {
        await pumpAppPage(
            tester,
            installedVersion: '2.0',
            latestVersion: '2.0',
            trackOnly: true,
        );

        expectPrimaryAction(tester, 'Updated', enabled: false);
    });

    testWidgets('ordinary apps with an update show the active Update button', (
        tester,
    ) async {
        await pumpAppPage(
            tester,
            installedVersion: '1.0',
            latestVersion: '2.0',
            trackOnly: false,
        );

        expectPrimaryAction(tester, 'Update', enabled: true);
    });

    testWidgets(
        'track-only apps with an update show Mark updated',
        (tester) async {
            await pumpAppPage(
                tester,
                installedVersion: '1.0',
                latestVersion: '2.0',
                trackOnly: true,
            );

            expectPrimaryAction(tester, 'Mark updated', enabled: true);
        },
    );

    testWidgets(
        'not-installed apps show the active Install button',
        (tester) async {
            await pumpAppPage(
                tester,
                installedVersion: null,
                latestVersion: '2.0',
                trackOnly: false,
            );

            expectPrimaryAction(tester, 'Install', enabled: true);
        },
    );

    testWidgets(
        'not-installed track-only apps show Mark installed',
        (tester) async {
            await pumpAppPage(
                tester,
                installedVersion: null,
                latestVersion: '2.0',
                trackOnly: true,
            );

            expectPrimaryAction(tester, 'Mark installed', enabled: true);
        },
    );

    test('Updated is translated in English and Russian', () {
        expect(english['updatedStatus'], 'Updated');
        expect(russian['updatedStatus'], 'Обновлено');
    });

    testWidgets('the Russian Updated label fits on one line', (tester) async {
        Localization.load(
            const Locale('ru'),
            translations: Translations(russian),
        );
        await pumpAppPage(
            tester,
            installedVersion: '2.0',
            latestVersion: '2.0',
            trackOnly: false,
        );

        final label = find.text('Обновлено');
        expectPrimaryAction(tester, 'Обновлено', enabled: false);
        final paragraph = tester.renderObject<RenderParagraph>(label);
        final textPainter = TextPainter(
            text: paragraph.text,
            textDirection: Directionality.of(tester.element(label)),
        )..layout(maxWidth: paragraph.constraints.maxWidth);
        expect(
            textPainter.computeLineMetrics(),
            hasLength(1),
        );
    });
}
