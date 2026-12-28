import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('app log recording defaults on and preserves the preference', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsProvider()..prefs = prefs;

    expect(settings.appLogsEnabled, isTrue);
    settings.appLogsEnabled = false;
    expect(settings.appLogsEnabled, isFalse);
    expect((SettingsProvider()..prefs = prefs).appLogsEnabled, isFalse);
    settings.appLogsEnabled = true;
    expect(settings.appLogsEnabled, isTrue);
  });
}
