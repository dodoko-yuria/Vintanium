import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:obtainium/models/app.dart';

const String vintaniumPackageId = 'io.github.dodoko_yuria.vintanium';
const String vintaniumRepositoryUrl =
    'https://github.com/dodoko-yuria/Vintanium';
const String legacyVintaniumAssetPattern =
    r'^Vintanium-\d+\.\d+\.\d+-\d+\.\d+\.\d+-universal\.apk$';
const String vintaniumAssetPattern =
    r'^Vintanium-\d+\.\d+\.\d+-\d+\.\d+\.\d+-(?:arm64-v8a|armeabi-v7a|x86_64|universal)\.apk$';
const String vintaniumVersionPattern =
    r'^v?(\d+\.\d+\.\d+-\d+\.\d+\.\d+)$';

final _vintaniumAsset = RegExp(
  r'^Vintanium-(\d+\.\d+\.\d+-\d+\.\d+\.\d+)-(arm64-v8a|armeabi-v7a|x86_64|universal)\.apk$',
);

bool isVintaniumPackage(String id) =>
    id == vintaniumPackageId ||
    id == '$vintaniumPackageId.debug' ||
    id == '$vintaniumPackageId.fdroid' ||
    id == '$vintaniumPackageId.fdroid.debug';

Future<String?> currentVintaniumPackageName() async {
  const channel = MethodChannel(
    'io.github.dodoko_yuria.vintanium/application',
  );
  try {
    final id = await channel.invokeMethod<String>('getPackageName');
    return id != null && isVintaniumPackage(id) ? id : null;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

bool usesStandardVintaniumFilter(App app) {
  final uri = Uri.tryParse(app.url);
  final path = uri?.path.replaceFirst(RegExp(r'/+$'), '').toLowerCase();
  final pattern = app.additionalSettings['apkFilterRegEx'];
  return app.id == vintaniumPackageId &&
      uri?.scheme == 'https' &&
      uri?.host.toLowerCase() == 'github.com' &&
      path == '/dodoko-yuria/vintanium' &&
      app.overrideSource == null &&
      app.additionalSettings['invertAPKFilter'] != true &&
      (pattern == legacyVintaniumAssetPattern ||
          pattern == vintaniumAssetPattern);
}

List<MapEntry<String, String>> selectVintaniumAssets(
  Iterable<MapEntry<String, String>> assets,
  List<String> abis, {
  required String version,
}) {
  final expectedVersion = version.replaceFirst(RegExp(r'^v'), '');
  final byAbi = <String, MapEntry<String, String>>{};
  for (final asset in assets) {
    final match = _vintaniumAsset.firstMatch(asset.key);
    if (match != null && match.group(1) == expectedVersion && asset.value.isNotEmpty) {
      byAbi.putIfAbsent(match.group(2)!, () => asset);
    }
  }
  final result = <MapEntry<String, String>>[];
  for (final abi in [...abis, 'universal']) {
    final asset = byAbi.remove(abi);
    if (asset != null) result.add(asset);
  }
  return result;
}

bool _sameAssets(
  List<MapEntry<String, String>> a,
  List<MapEntry<String, String>> b,
) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].key != b[i].key || a[i].value != b[i].value) return false;
  }
  return true;
}

App prepareVintaniumSelfApp(App app, List<String> abis) {
  if (!usesStandardVintaniumFilter(app)) return app;
  final oldFilter = app.additionalSettings['apkFilterRegEx'] ==
      legacyVintaniumAssetPattern;
  final settings = oldFilter
      ? {...app.additionalSettings, 'apkFilterRegEx': vintaniumAssetPattern}
      : app.additionalSettings;
  final assets = selectVintaniumAssets(
    [...app.apkUrls, ...app.otherAssetUrls],
    abis,
    version: app.latestVersion,
  );
  final selectedNames = assets.map((asset) => asset.key).toSet();
  final remaining = <String, MapEntry<String, String>>{};
  for (final asset in [...app.apkUrls, ...app.otherAssetUrls]) {
    if (!selectedNames.contains(asset.key)) remaining.putIfAbsent(asset.key, () => asset);
  }
  final other = remaining.values.toList();
  if (!oldFilter &&
      app.preferredApkIndex == 0 &&
      _sameAssets(app.apkUrls, assets) &&
      _sameAssets(app.otherAssetUrls, other)) {
    return app;
  }
  return app.copyWith(
    additionalSettings: settings,
    apkUrls: assets,
    otherAssetUrls: other,
    preferredApkIndex: 0,
  );
}

Future<App> prepareVintaniumSelfAppForDevice(App app) async {
  if (!usesStandardVintaniumFilter(app)) return app;
  List<String> abis;
  try {
    abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
  } on Exception {
    abis = const [];
  }
  return prepareVintaniumSelfApp(app, abis);
}

App createVintaniumSelfApp({
  required String packageName,
  required String version,
}) {
  if (packageName != vintaniumPackageId || version.trim().isEmpty) {
    throw ArgumentError('Expected the installed Vintanium release and version');
  }
  return App(
    id: packageName,
    url: vintaniumRepositoryUrl,
    author: 'dodoko-yuria',
    name: 'Vintanium',
    installedVersion: version,
    latestVersion: version,
    preferredApkIndex: 0,
    additionalSettings: {
      installedVersionMatchSetting: InstalledVersionMatch.name.name,
      'versionDetection': true,
      'includePrereleases': true,
      'apkFilterRegEx': vintaniumAssetPattern,
      'invertAPKFilter': false,
      'versionExtractionRegEx': vintaniumVersionPattern,
      'matchGroupToUse': '1',
    },
  );
}
