import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SettingsProvider> _providerWith(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final provider = SettingsProvider();
  provider.prefs = await SharedPreferences.getInstance();
  return provider;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults to Montserrat', () async {
    final provider = await _providerWith({});
    expect(provider.appFont, AppFont.montserrat);
  });

  test('maps the legacy useSystemFont boolean onto the new modes', () async {
    var provider = await _providerWith({'useSystemFont': true});
    expect(provider.appFont, AppFont.detectedSystem);

    provider = await _providerWith({'useSystemFont': false});
    expect(provider.appFont, AppFont.montserrat);
  });

  test('a stored appFont wins over the legacy toggle and persists', () async {
    final provider = await _providerWith({
      'useSystemFont': true,
      'appFont': AppFont.flutterDefault.name,
    });
    expect(provider.appFont, AppFont.flutterDefault);

    provider.appFont = AppFont.montserrat;
    final reloaded = SettingsProvider();
    reloaded.prefs = await SharedPreferences.getInstance();
    expect(reloaded.appFont, AppFont.montserrat);
  });

  test(
    'falls back to the legacy value for an unrecognised stored mode',
    () async {
      final provider = await _providerWith({
        'appFont': 'somethingElse',
        'useSystemFont': true,
      });
      expect(provider.appFont, AppFont.detectedSystem);
    },
  );

  test('app actions default to top for new and existing settings', () async {
    var provider = await _providerWith({});
    expect(provider.appActionsPosition, AppActionsPosition.top);

    provider = await _providerWith({
      'skipBulkUpdateConfirmation': true,
      'appActionsPosition': 'unknown',
    });
    expect(provider.appActionsPosition, AppActionsPosition.top);
    expect(provider.prefs!.getBool('skipBulkUpdateConfirmation'), isTrue);
  });

  test('new actions panel defaults on and preserves the classic position', () async {
    final provider = await _providerWith({});
    expect(provider.useNewActionsPanel, isTrue);
    expect(provider.appActionsPosition, AppActionsPosition.top);

    var notifications = 0;
    provider.addListener(() => notifications++);
    provider.appActionsPosition = AppActionsPosition.bottom;
    provider.useNewActionsPanel = false;

    final reloaded = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    expect(reloaded.useNewActionsPanel, isFalse);
    expect(reloaded.appActionsPosition, AppActionsPosition.bottom);
    reloaded.useNewActionsPanel = true;
    expect(provider.useNewActionsPanel, isTrue);
    expect(provider.appActionsPosition, AppActionsPosition.bottom);
    expect(notifications, 2);
  });

  test('app actions position persists and notifies listeners', () async {
    final provider = await _providerWith({});
    var notifications = 0;
    provider.addListener(() => notifications++);
    provider.appActionsPosition = AppActionsPosition.bottom;

    final reloaded = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    expect(reloaded.appActionsPosition, AppActionsPosition.bottom);
    expect(notifications, 1);
    reloaded.appActionsPosition = AppActionsPosition.top;
    expect(provider.appActionsPosition, AppActionsPosition.top);
  });

  test('setting appFont notifies listeners', () async {
    final provider = await _providerWith({});
    var notifications = 0;
    provider.addListener(() => notifications++);
    provider.appFont = AppFont.flutterDefault;
    expect(notifications, 1);
  });
}
