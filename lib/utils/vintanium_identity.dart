import 'package:flutter/services.dart';
import 'package:obtainium/models/app.dart';

const String vintaniumPackageId = 'io.github.dodoko_yuria.vintanium';
const String vintaniumRepositoryUrl =
    'https://github.com/dodoko-yuria/Vintanium';
const String vintaniumAssetPattern =
    r'^Vintanium-\d+\.\d+\.\d+-\d+\.\d+\.\d+-universal\.apk$';
const String vintaniumVersionPattern =
    r'^v?(\d+\.\d+\.\d+-\d+\.\d+\.\d+)$';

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

/// Creates the entry for the installed normal build without consulting
/// the separately installed upstream application.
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
