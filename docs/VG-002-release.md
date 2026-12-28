# VG-002 releases

Run **Vintanium prerelease** manually from the Actions tab on `main`.
The workflow validates the version, runs Flutter and release-validation tests,
builds the normal release with R8, verifies the APK and publishes a prerelease.

The version in `pubspec.yaml` has the form
`<Obtainium version>-<Vintanium version>+<build number>`.
For `1.7.6-0.1.0+2365`, the tag is `v1.7.6-0.1.0` and the normal
APK versionCode is 3365. Gradle adds 1000 to the build number. Split APKs
multiply the result by 10 and add the ABI code. Increase the build number
for each release.

## Signing

Add the following repository Actions secrets

- `KEYSTORE_BASE64`
- `KEYSTORE_PASSWORD`
- `KEY_ALIAS`
- `KEY_PASSWORD`

Set the repository Actions variable `SIGNING_CERT_SHA256` to the certificate
fingerprint obtained from a trusted copy of the keystore. Keep that keystore
and its passwords in a secure backup. The same key is required for future
Android updates. The workflow never publishes an unsigned or debug APK.

Local release builds can still use `android/key.properties`. Keep that file
and the keystore outside Git.

The workflow checks the R8 task and mapping file. GitHub-hosted runners do
not provide private long-term mapping storage in this setup. The mapping
is not uploaded or included in the release.

## Installation

The release package is `io.github.dodoko_yuria.vintanium`. It installs
separately from VG-001 debug and Obtainium. Export the app list from the old
installation, then import it into Vintanium before removing the old app.

## Signing failures

The prerelease checks the keystore before starting the Android build. If it
cannot open the store, verify that `KEYSTORE_BASE64` encodes the raw keystore
file and that `KEYSTORE_PASSWORD` opens that same file. A ZIP archive is not
a keystore. If the private key cannot be unlocked, verify `KEY_ALIAS` and
`KEY_PASSWORD`. PKCS#12 stores commonly use the store password for the key.
Check `SIGNING_CERT_SHA256` against the certificate in your trusted copy.
Never paste keys or passwords into logs or chat.
