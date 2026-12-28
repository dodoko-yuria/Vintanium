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
  test('selects only matching release assets in device ABI order', () {
    const version = '1.7.6-0.1.1';
    MapEntry<String, String> apk(String abi, [String release = version]) =>
        MapEntry('Vintanium-$release-$abi.apk', 'https://example.com/$abi');

    final result = selectVintaniumAssets(
      [
        apk('x86_64'),
        apk('universal'),
        apk('armeabi-v7a'),
        apk('arm64-v8a'),
        apk('arm64-v8a', '1.7.6-0.1.0'),
      ],
      ['arm64-v8a', 'armeabi-v7a'],
      version: 'v$version',
    );
    expect(result.map((entry) => entry.key), [
      apk('arm64-v8a').key,
      apk('armeabi-v7a').key,
      apk('universal').key,
    ]);
    expect(
      selectVintaniumAssets([apk('x86_64')], ['arm64-v8a'], version: version),
      isEmpty,
    );
    expect(
      selectVintaniumAssets([apk('universal')], [], version: version).single.key,
      apk('universal').key,
    );
  });

  test('migrates only the stock universal filter and refreshes the cache', () {
    const version = '1.7.6-0.1.1';
    MapEntry<String, String> apk(String abi) =>
        MapEntry('Vintanium-$version-$abi.apk', 'https://example.com/$abi');
    final original = createVintaniumSelfApp(
      packageName: vintaniumPackageId,
      version: '1.7.6-0.1.0',
    );
    final legacy = original.copyWith(
      latestVersion: version,
      additionalSettings: {
        ...original.additionalSettings,
        'apkFilterRegEx': legacyVintaniumAssetPattern,
        'includePrereleases': false,
      },
      categories: ['Tools'],
      apkUrls: [apk('universal')],
      otherAssetUrls: [apk('arm64-v8a'), apk('x86_64')],
      preferredApkIndex: 2,
    );
    final migrated = prepareVintaniumSelfApp(legacy, ['arm64-v8a']);
    expect(migrated.additionalSettings['apkFilterRegEx'], vintaniumAssetPattern);
    expect(migrated.additionalSettings['includePrereleases'], isFalse);
    expect(migrated.categories, ['Tools']);
    expect(migrated.apkUrls.map((entry) => entry.key), [
      apk('arm64-v8a').key,
      apk('universal').key,
    ]);
    expect(migrated.preferredApkIndex, 0);
    final restored = prepareVintaniumSelfApp(migrated, ['x86_64']);
    expect(restored.apkUrls.map((entry) => entry.key), [
      apk('x86_64').key,
      apk('universal').key,
    ]);
    expect(prepareVintaniumSelfApp(restored, ['x86_64']), same(restored));

    for (final settings in [
      {...legacy.additionalSettings, 'apkFilterRegEx': r'^custom.*'},
      {...legacy.additionalSettings, 'invertAPKFilter': true},
    ]) {
      final custom = legacy.copyWith(additionalSettings: settings);
      expect(prepareVintaniumSelfApp(custom, ['arm64-v8a']), same(custom));
    }
    final otherSource = legacy.copyWith(url: 'https://github.com/other/project');
    expect(prepareVintaniumSelfApp(otherSource, ['arm64-v8a']), same(otherSource));
  });

  test('does not offer the same version after the universal transition', () {
    final app = createVintaniumSelfApp(
      packageName: vintaniumPackageId,
      version: '1.7.6-0.1.1',
    ).copyWith(latestVersion: 'v1.7.6-0.1.1');
    expect(isAppUpdateable(app, SettingsProvider()), isFalse);
  });
}
