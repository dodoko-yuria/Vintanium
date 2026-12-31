# Vintanium releases

The [release workflow](../.github/workflows/release.yml) runs for application/build changes on `main` or by manual dispatch on `main`. It prepares or reuses the next version, verifies the exact version commit, then signs and publishes its APKs. Published versions are skipped when there are no new application changes. Drafts, orphan tags, API errors and failed checks stop publication. Runs are serialized without cancelling an active publication.

The [verification workflow](../.github/workflows/verify.yml) runs for test and CI changes or manually. It runs the full analysis, tests and unsigned release build without access to signing secrets or publication.

## Versions and APKs

The version format is `<Obtainium version>-<Vintanium version>+<build number>`. For `1.7.6-0.1.1+2366`, the tag is `v1.7.6-0.1.1`. Gradle adds 1000 to the build number. Split APKs multiply that value by 10 and add 3 for arm64-v8a, 2 for armeabi-v7a or 1 for x86_64. The resulting codes are 33663, 33662 and 33661. The transition universal APK has code 3366.

The workflow builds all three splits in one invocation. Only `1.7.6-0.1.1` also builds a universal APK for installations that still use the old universal-only self-update filter. Prepared APKs are inspected for the package ID and version codes. The release includes the APKs and one `SHA256SUMS.txt`.

The published release body contains a machine-readable versionCode block by ABI. New codes must exceed those for the same ABI in the previous published release, or the previous universal code during the transition. For `v1.7.6-0.1.0`, which predates the block, the workflow reads the tagged pubspec and Gradle formula. Pre-releases are included when selecting the previous release.

## Signing

The workflow uses four repository Actions secrets

- `KEYSTORE_BASE64`
- `KEYSTORE_PASSWORD`
- `KEY_ALIAS`
- `KEY_PASSWORD`

The keystore is decoded into a temporary directory and removed after the build. R8 remains enabled in the release build. The workflow does not pin a certificate fingerprint or publish the keystore and mapping files. Keep a secure backup of the signing key for future updates.

For local signing, configure `android/key.properties` and keep it and the keystore out of Git.

## Installation

The normal package ID is `io.github.dodoko_yuria.vintanium`. It installs separately from Obtainium and the debug package. Export the app list from the old installation and import it into Vintanium before removing the old app.
