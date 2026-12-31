# <img src="./assets/graphics/vintanium-readme.png" width="64" alt="Vintanium logo"> Vintanium

Vintanium is an Android fork of [Obtainium](https://github.com/ImranR98/Obtainium) that installs and updates apps directly from their release sources. It keeps the classic phone navigation and app list, with a compact command bar for search, selection and bulk actions.

## Downloads

Get APKs from [all Vintanium releases](https://github.com/dodoko-yuria/Vintanium/releases), including prereleases. Each release includes a `SHA256SUMS.txt` file for checking downloads.

| APK | Device |
| --- | --- |
| `arm64-v8a` | Most modern 64-bit ARM Android devices |
| `armeabi-v7a` | 32-bit ARM Android devices |
| `x86_64` | 64-bit x86 Android devices and emulators |

If you are updating from the older universal build, the [1.7.6-0.1.1 transition release](https://github.com/dodoko-yuria/Vintanium/releases/tag/v1.7.6-0.1.1) also includes a universal APK. Later releases provide the three architecture-specific APKs. Vintanium selects a compatible APK for its own updates. If you missed the transition, you can install the appropriate newer APK over the existing Vintanium installation.

## Installation and migration

Download the APK matching your device and allow installation from the app you use to open it. Vintanium and the original Obtainium have different package IDs and can be installed separately.

To move from Obtainium, export your app list or backup in Obtainium, then import it in Vintanium. Keep the original data until you have checked the imported entries. Updating an existing Vintanium installation requires a build signed with the same key.

## What changes

The phone list uses a compact command bar and simple group headings. Search opens on demand, while active filters can be edited or cleared. TV and two-pane layouts retain their existing behavior. Vintanium also has its own icon and tracks its own prereleases with ABI selection.

## Versions

In `1.7.6-0.1.1`, `1.7.6` is the Obtainium base version and `0.1.1` is the Vintanium version. GitHub Actions automatically advances the Vintanium prerelease and Android build numbers for application changes. Maintainers set the Obtainium base and Vintanium major/minor versions explicitly.

## Checks and builds

To check for app updates manually, pull down on the app list or use the refresh button when enabled in settings.

The [release workflow](https://github.com/dodoko-yuria/Vintanium/actions/workflows/release.yml) prepares a version, verifies the same commit, and publishes signed prereleases from `main`. A failed release reuses its prepared version. Documentation-only changes do not publish an APK. The [verification workflow](https://github.com/dodoko-yuria/Vintanium/actions/workflows/verify.yml) runs on demand and for test or CI changes, without signing secrets or publication. See the [automatic versioning guide](./docs/VG-009-auto-versioning.md) for maintainer instructions.

To build from source with the Flutter version used in the workflows and the Android SDK installed, run

```sh
flutter pub get
flutter build apk --release --flavor normal --split-per-abi --no-pub
```

For a signed local release, configure `android/key.properties` as described in the [Flutter Android signing guide](https://docs.flutter.dev/deployment/android#sign-the-app). Keep signing files out of Git. Release automation and version codes are described in [the release guide](./docs/VG-002-release.md).

## Project links

- [Issues](https://github.com/dodoko-yuria/Vintanium/issues)
- [Actions](https://github.com/dodoko-yuria/Vintanium/actions)
- [Obtainium documentation](https://wiki.obtainium.imranr.dev/)
- [Upstream Obtainium](https://github.com/ImranR98/Obtainium)
- [License](./LICENSE.txt) — GPL-3.0
