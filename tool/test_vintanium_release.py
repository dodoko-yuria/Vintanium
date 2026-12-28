import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import vintanium_release as release


class ReleaseTests(unittest.TestCase):
    def published(self, version, codes):
        return {
            "tag_name": "v" + version,
            "draft": False,
            "published_at": "2026-12-28T07:00:00Z",
            "body": release.release_notes(version, codes),
            "assets": [
                {"name": f"Vintanium-{version}-{abi}.apk"} for abi in codes
            ],
        }

    def test_version_and_codes(self):
        name, tag, base = release.parse_version("name: obtainium\nversion: 1.7.6-0.1.1+2366\n")
        self.assertEqual((name, tag, base), ("1.7.6-0.1.1", "v1.7.6-0.1.1", 3366))
        self.assertEqual(release.expected_codes(base, True), {
            "arm64-v8a": 33663, "armeabi-v7a": 33662, "x86_64": 33661,
            "universal": 3366,
        })
        self.assertNotIn("universal", release.expected_codes(base))
        for value in ("1.7.6", "1.7.6-0.1.1", "1.7.6-0.1.1+210000000"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                release.parse_version("version: " + value)

    def test_secrets_are_required_without_exposing_values(self):
        release.require_secrets(dict.fromkeys(release.SECRET_NAMES, "present"))
        with self.assertRaisesRegex(ValueError, "KEY_ALIAS"):
            release.require_secrets({name: "present" for name in release.SECRET_NAMES if name != "KEY_ALIAS"})

    def test_published_version_is_skipped(self):
        previous = self.published("1.7.6-0.1.1", release.expected_codes(3366, True))
        refs = "abc\trefs/tags/v1.7.6-0.1.1\n"
        self.assertEqual(release.plan_release("v1.7.6-0.1.1", [[previous]], refs), (True, {}))

    def test_draft_and_orphan_tag_are_conflicts(self):
        draft = {"tag_name": "v1.7.6-0.1.1", "draft": True}
        for pages, refs in (([[draft]], ""), ([[]], "abc\trefs/tags/v1.7.6-0.1.1\n")):
            with self.subTest(pages=pages), self.assertRaises(ValueError):
                release.plan_release("v1.7.6-0.1.1", pages, refs)

    def test_bad_api_response_is_not_a_first_release(self):
        for response in ({}, None, [None]):
            with self.subTest(response=response), self.assertRaises(ValueError):
                release.plan_release("v1.7.6-0.1.1", response, "")
        with self.assertRaises(ValueError):
            release.parse_codes("<!-- vintanium-version-codes broken -->")

    def test_legacy_universal_and_split_comparisons(self):
        old = {
            "tag_name": "v1.7.6-0.1.0", "draft": False,
            "published_at": "2026-12-28T07:00:00Z", "body": "Legacy",
            "assets": [{"name": "Vintanium-1.7.6-0.1.0-universal.apk"}],
        }
        seen = []

        def legacy(tag):
            seen.append(tag)
            return {"universal": 3365}

        skip, codes = release.plan_release("v1.7.6-0.1.1", [[old]], "", legacy)
        self.assertFalse(skip)
        self.assertEqual(seen, ["v1.7.6-0.1.0"])
        release.require_increase(release.expected_codes(3366, True), codes)
        with self.assertRaises(ValueError):
            release.require_increase(release.expected_codes(3365, True), {"universal": 3365})
        release.require_increase(release.expected_codes(3367), release.expected_codes(3366, True))
        with self.assertRaises(ValueError):
            release.require_increase(release.expected_codes(3366), release.expected_codes(3366))

    def test_legacy_formula_is_checked(self):
        pubspec = "version: 1.7.6-0.1.0+2365\n"
        gradle = (
            'applicationId = "io.github.dodoko_yuria.vintanium"\n'
            "versionCode = flutterVersionCode.toInt() + 1000\n"
            "versionCodeOverride = variant.versionCode * 10 + abiVersionCode\n"
        )
        self.assertEqual(release.legacy_codes("v1.7.6-0.1.0", pubspec, gradle), {"universal": 3365})
        with self.assertRaises(ValueError):
            release.legacy_codes("v1.7.6-0.1.0", pubspec, gradle.replace("+ 1000", "+ 1"))

    def test_latest_published_release_includes_prereleases(self):
        older = self.published("1.7.6-0.1.1", release.expected_codes(3366, True))
        newer = self.published("1.7.6-0.1.2", release.expected_codes(3367))
        newer["published_at"] = "2026-12-29T07:00:00Z"
        newer["prerelease"] = True
        draft = {"tag_name": "v1.7.6-0.1.9", "draft": True}
        skip, codes = release.plan_release("v1.7.6-0.1.3", [[older], [newer, draft]], "")
        self.assertFalse(skip)
        self.assertEqual(codes, release.expected_codes(3367))

    def test_missing_previous_asset_is_rejected(self):
        previous = self.published("1.7.6-0.1.1", release.expected_codes(3366, True))
        previous["assets"].pop()
        with self.assertRaises(ValueError):
            release.plan_release("v1.7.6-0.1.2", [[previous]], "")

    def test_staging_requires_all_architectures(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source, destination = root / "source", root / "release"
            source.mkdir()
            for abi in release.ABI_CODES:
                (source / f"app-{abi}-normal-release.apk").write_bytes(abi.encode())
            release.stage_split(source, destination, "1.7.6-0.1.1")
            (source / "app-normal-release.apk").write_bytes(b"universal")
            release.stage_universal(source, destination, "1.7.6-0.1.1")
            self.assertEqual(len(list(destination.glob("*.apk"))), 4)
            (source / "app-x86_64-normal-release.apk").unlink()
            with self.assertRaises(ValueError):
                release.stage_split(source, destination, "1.7.6-0.1.1")

    def test_inspects_actual_codes_and_package(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            version = "1.7.6-0.1.1"
            codes = release.expected_codes(3366, True)
            for abi in codes:
                (root / f"Vintanium-{version}-{abi}.apk").touch()

            def analyzer(command, text):
                self.assertTrue(text)
                field, filename = command[2], command[3]
                if field == "application-id":
                    return release.PACKAGE_ID
                abi = next(abi for abi in codes if filename.endswith(f"-{abi}.apk"))
                return str(codes[abi])

            with patch.object(release.subprocess, "check_output", side_effect=analyzer):
                self.assertEqual(release.inspect_apks(root, "apkanalyzer", version, 3366, True, {"universal": 3365}), codes)
            with patch.object(release.subprocess, "check_output", return_value="wrong"):
                with self.assertRaises(ValueError):
                    release.inspect_apks(root, "apkanalyzer", version, 3366, True, {})

    def test_notes_round_trip(self):
        codes = release.expected_codes(3366, True)
        body = release.release_notes("1.7.6-0.1.1", codes)
        self.assertEqual(release.parse_codes(body), codes)
        self.assertIn("Universal", body)
        self.assertEqual(json.loads(json.dumps(codes)), codes)


if __name__ == "__main__":
    unittest.main()
