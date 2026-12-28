import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/services/version_service.dart';
import 'package:obtainium/utils/vintanium_identity.dart';

void main() {
  test('tracks only the installed Vintanium package', () {
    final app = createVintaniumSelfApp(
      packageName: vintaniumPackageId,
      version: '1.7.6-0.1.0',
    );
    expect(app.id, vintaniumPackageId);
    expect(app.url, vintaniumRepositoryUrl);
    expect(app.author, 'dodoko-yuria');
    expect(app.name, 'Vintanium');
    expect(app.installedVersion, '1.7.6-0.1.0');
    expect(app.latestVersion, '1.7.6-0.1.0');
    expect(app.additionalSettings['includePrereleases'], isTrue);
    expect(RegExp(vintaniumAssetPattern).hasMatch(
      'Vintanium-1.7.6-0.1.0-universal.apk',
    ), isTrue);
    expect(RegExp(vintaniumAssetPattern).hasMatch(
      'Vintanium-VG-001-debug.apk',
    ), isFalse);
    expect(
      () => createVintaniumSelfApp(
        packageName: 'dev.imranr.obtainium',
        version: '1.7.6',
      ),
      throwsArgumentError,
    );
    expect(isVintaniumPackage('dev.imranr.obtainium'), isFalse);
    expect(isVintaniumPackage('dev.imranr.obtainium.debug'), isFalse);
  });

  test('orders both version parts and ignores a tag prefix', () {
    expect(compareVersionsNumerically('1.7.6-0.1.9', '1.7.6-0.1.10'), -1);
    expect(compareVersionsNumerically('1.7.6-0.1.10', '1.7.7-0.2.0'), -1);
    expect(compareVersionsNumerically('1.7.7-0.2.0', '1.7.6-0.1.10'), 1);
    expect(compareVersionsNumerically('1.7.6-0.1.0', 'v1.7.6-0.1.0'), 0);
    final app = createVintaniumSelfApp(
      packageName: vintaniumPackageId,
      version: '1.7.6-0.1.0',
    ).copyWith(latestVersion: 'v1.7.6-0.1.0');
    expect(extractVersion(vintaniumVersionPattern, '1', 'v1.7.6-0.1.0'),
        '1.7.6-0.1.0');
    expect(isAppUpdateable(app, SettingsProvider()), isFalse);
    expect(
      isAppUpdateable(
        app.copyWith(latestVersion: 'v1.7.6-0.1.1'),
        SettingsProvider(),
      ),
      isTrue,
    );
    expect(
      isAppUpdateable(
        app.copyWith(
          installedVersion: '1.7.6-0.1.10',
          latestVersion: 'v1.7.6-0.1.9',
        ),
        SettingsProvider(),
      ),
      isFalse,
    );
  });
}
