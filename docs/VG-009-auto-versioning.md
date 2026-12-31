# VG-009 automatic versioning and prerelease publication

The [release workflow](../.github/workflows/release.yml) prepares a Vintanium prerelease on
`main`, verifies the prepared commit, builds and inspects signed APKs, and publishes a GitHub
prerelease. The [verification workflow](../.github/workflows/verify.yml) runs the full unsigned
suite for test/CI changes and manual checks.

## Version ownership

The version format remains `<Obtainium base>-<Vintanium major>.<minor>.<prerelease>+<build>`.
For example, `1.7.6-0.1.13+2378` has:

- `1.7.6`: Obtainium base, changed only by an explicit maintainer request;
- `0.1`: Vintanium major/minor, changed only by an explicit maintainer request;
- `13`: prerelease number, advanced by the release workflow;
- `2378`: Android build number, advanced with the prerelease number.

The workflow increments only the prerelease and build numbers. It validates that the resulting
split APK `versionCode` values fit Android's limit and exceed the last published values. The
prerelease number is unbounded, so `0.1.99` advances to `0.1.100`.

## Automatic release decision

On a relevant push to `main`, the workflow fetches the latest `main`, all release data and Git
tags. It compares tracked paths from the latest published release tag to the current `main`
commit. This cumulative comparison keeps application changes eligible after a failed build.

- If `pubspec.yaml` names the latest published release and application/build files changed, the
  workflow prepares the next prerelease and build number.
- If `pubspec.yaml` already names the next valid, unpublished version, the workflow reuses it.
  This is how a failed verification or build is retried without consuming another number.
- If the current version is published and there are no application/build changes, automatic mode
  skips publication.
- Documentation-only changes do not trigger the release workflow. Test and CI changes run the
  unsigned verification workflow without a release.
- A commit containing both documentation and application changes is eligible for publication.

Application/build paths include `lib/`, `android/`, `assets/`, `pubspec.yaml`, `pubspec.lock`,
`.flutter`, `build.sh` and `sign.sh`. Test, tool, analysis and release-workflow changes also start
the planner so an already prepared version can be retried; with no pending version and no
application changes, they run checks and skip publication.

## Version commit and SHA consistency

When a bump is needed, the prepare job checks that `origin/main` is still at the SHA it planned
against, then creates a normal fast-forward commit containing only `pubspec.yaml`. It uses the
`github-actions[bot]` identity and a message such as:

```text
Bump Vintanium version to 1.7.6-0.1.14+2379
```

If `main` advances before the commit is pushed, the job fetches the new tip and recalculates.
Pushes are never forced. Release runs are serialized; a queued run re-reads current `main` and
the latest published release before planning.

The version commit SHA is passed to the verification and publication jobs. Both check out and
confirm that exact SHA and read the version from that checkout. The release tag is created with
that SHA as its target and is checked against GitHub after publication. A mismatch stops the
release.

The version commit is made with the repository's `GITHUB_TOKEN`. Its push does not start a
recursive workflow run; the current release workflow continues with the commit SHA it just
created. The planner also reuses an unpublished version instead of incrementing it again.

## Checks and signing

Before publication, the unsigned verification suite runs:

- `git diff --check`;
- Python release utility tests;
- `flutter analyze`;
- the full `flutter test` suite;
- the unsigned release APK build and package/versionCode inspection.

Only after those checks pass does the publication job receive the four signing secrets, build
signed APKs with R8, inspect package ID and per-ABI version codes, generate `SHA256SUMS.txt`,
and publish a prerelease. Analysis and tests never receive signing secrets. Actions remain pinned
to commit SHAs.

The APK set contains `arm64-v8a`, `armeabi-v7a` and `x86_64` builds. The one-time universal APK
transition remains limited to its existing version. Release notes continue to include the
machine-readable `vintanium-version-codes` block used by self-update compatibility checks.

## Manual runs

Open **Actions → Vintanium prerelease → Run workflow** on `main`:

- `auto` (default) follows normal change detection and retries a valid unpublished version;
- `force-new` prepares a new version even if there are no application changes.

Both modes run all required checks and APK validations. `force-new` cannot skip an unpublished
prepared version; use `auto` to finish it first. A manual run from a branch other than `main`
fails before preparation.

## Failure recovery and conflicts

If a test or build fails, the new version commit stays on `main`; no tag or prerelease is created.
Fix the issue and push the correction. The workflow reuses the pending version. A manual `auto`
run can also retry it.

If release creation fails after leaving a tag or draft, the workflow stops and reports the
conflict. It never deletes or overwrites tags, drafts or published releases. Resolve the GitHub
conflict deliberately before retrying.

The workflow stops if release data cannot be read, the version is malformed or behind the
published release, the build number does not increase, a target tag/draft conflicts, or an
Android `versionCode` would overflow. If `main` changes during preparation, it recalculates
against the latest tip; repeated races fail with a retry message rather than force-pushing.

Maintainers may change the Obtainium base or Vintanium major/minor version explicitly. The
workflow preserves those components and sets the automatic prerelease/build numbers to the next
valid values when needed. It checks APK codes against the latest published release. Do not
manually advance the prerelease or build number.

## First release after VG-009

The latest published release is `v1.7.6-0.1.13`, with build `2378`. The first automatic run sees
the accumulated application changes since that tag, prepares:

```yaml
version: 1.7.6-0.1.14+2379
```

and publishes `v1.7.6-0.1.14` if every check succeeds. Expected split version codes are:

| ABI | `versionCode` |
| --- | ---: |
| `arm64-v8a` | 33793 |
| `armeabi-v7a` | 33792 |
| `x86_64` | 33791 |

If no automatic run detects the accumulated changes, start the workflow manually in `auto`
mode. Do not edit the version by hand.
