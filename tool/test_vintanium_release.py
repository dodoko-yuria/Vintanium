import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import vintanium_auto_version as auto_version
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

    def pages(self, *releases):
        return [list(releases)]

    def refs(self, *tags):
        return "".join(f"abc\trefs/tags/{tag}\n" for tag in tags)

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

        skip, codes = release.plan_release(
            "v1.7.6-0.1.1", [[old]], self.refs("v1.7.6-0.1.0"), legacy
        )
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
        skip, codes = release.plan_release(
            "v1.7.6-0.1.3",
            [[older], [newer, draft]],
            self.refs("v1.7.6-0.1.1", "v1.7.6-0.1.2"),
        )
        self.assertFalse(skip)
        self.assertEqual(codes, release.expected_codes(3367))

    def test_missing_previous_asset_is_rejected(self):
        previous = self.published("1.7.6-0.1.1", release.expected_codes(3366, True))
        previous["assets"].pop()
        with self.assertRaises(ValueError):
            release.plan_release(
                "v1.7.6-0.1.2",
                [[previous]],
                self.refs("v1.7.6-0.1.1"),
            )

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

    def test_published_version_with_app_changes_is_bumped(self):
        current = "name: obtainium\nversion: 1.7.6-0.1.13+2378\n"
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        plan = auto_version.plan_version(
            current, self.pages(previous), self.refs(previous["tag_name"]),
            ["lib/pages/app.dart"],
        )
        self.assertEqual(plan["version"], "1.7.6-0.1.14+2379")
        self.assertEqual(plan["tag"], "v1.7.6-0.1.14")
        self.assertEqual(
            release.expected_codes(plan["version_code"]),
            {"arm64-v8a": 33793, "armeabi-v7a": 33792, "x86_64": 33791},
        )
        self.assertTrue(plan["bump"])

    def test_unpublished_version_is_reused_after_failure(self):
        current = "version: 1.7.6-0.1.14+2379\n"
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        pages = self.pages(previous)
        refs = self.refs(previous["tag_name"])
        first = auto_version.plan_version(current, pages, refs, [])
        retry = auto_version.plan_version(current, pages, refs, ["docs/notes.md"])
        self.assertEqual(first["version"], "1.7.6-0.1.14+2379")
        self.assertFalse(first["bump"])
        self.assertEqual(retry["version"], first["version"])

    def test_documentation_only_skips_but_code_and_docs_release(self):
        current = "version: 1.7.6-0.1.13+2378\n"
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        pages = self.pages(previous)
        refs = self.refs(previous["tag_name"])
        skipped = auto_version.plan_version(
            current, pages, refs,
            ["README.md", "docs/VG-009-auto-versioning.md", "test/example_test.dart"],
        )
        combined = auto_version.plan_version(
            current, pages, refs, ["README.md", "lib/pages/app.dart"]
        )
        self.assertTrue(skipped["skip"])
        self.assertEqual(combined["version"], "1.7.6-0.1.14+2379")

    def test_release_number_continues_from_99_to_100(self):
        current = "version: 1.7.6-0.1.99+2464\n"
        previous = self.published("1.7.6-0.1.99", release.expected_codes(3464))
        plan = auto_version.plan_version(
            current, self.pages(previous), self.refs(previous["tag_name"]),
            ["lib/main.dart"],
        )
        self.assertEqual(plan["version"], "1.7.6-0.1.100+2465")

    def test_malformed_pubspec_is_rejected(self):
        with self.assertRaises(ValueError):
            auto_version.plan_version(
                "version: 1.7.6\n", [[]], "", ["lib/main.dart"]
            )

    def test_version_behind_latest_release_is_rejected(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        with self.assertRaisesRegex(ValueError, "behind"):
            auto_version.plan_version(
                "version: 1.7.6-0.1.12+2377\n",
                self.pages(previous),
                self.refs(previous["tag_name"]),
                ["lib/main.dart"],
            )

    def test_conflicting_tag_and_draft_are_rejected(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        with self.assertRaisesRegex(ValueError, "Tag already exists"):
            auto_version.plan_version(
                "version: 1.7.6-0.1.13+2378\n",
                self.pages(previous),
                self.refs(previous["tag_name"], "v1.7.6-0.1.14"),
                ["lib/main.dart"],
            )
        draft = {"tag_name": "v1.7.6-0.1.14", "draft": True}
        with self.assertRaisesRegex(ValueError, "draft release"):
            auto_version.plan_version(
                "version: 1.7.6-0.1.13+2378\n",
                self.pages(previous, draft),
                self.refs(previous["tag_name"]),
                ["lib/main.dart"],
            )

    def test_github_api_failure_is_not_treated_as_empty_releases(self):
        with patch.dict(os.environ, {"GITHUB_REPOSITORY": "owner/repo"}):
            with patch.object(
                auto_version.subprocess,
                "check_output",
                side_effect=release.subprocess.CalledProcessError(1, ["gh"]),
            ):
                with self.assertRaises(release.subprocess.CalledProcessError):
                    auto_version.fetch_release_data()

    def test_decreased_build_number_is_rejected(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        with self.assertRaisesRegex(ValueError, "Build number must increase"):
            auto_version.plan_version(
                "version: 1.7.6-0.1.14+2377\n",
                self.pages(previous),
                self.refs(previous["tag_name"]),
                [],
            )

    def test_version_code_overflow_is_rejected(self):
        current = "version: 1.7.6-0.1.13+209998999\n"
        with self.assertRaises(ValueError):
            auto_version.next_version(auto_version.parse_version_info(current))

    def test_version_commit_is_not_incremented_twice(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        pages = self.pages(previous)
        refs = self.refs(previous["tag_name"])
        first = auto_version.plan_version(
            "version: 1.7.6-0.1.13+2378\n", pages, refs, ["lib/main.dart"]
        )
        prepared = auto_version.replace_version(
            "version: 1.7.6-0.1.13+2378\n", first["version"]
        )
        second = auto_version.plan_version(prepared, pages, refs, [])
        self.assertEqual(second["version"], "1.7.6-0.1.14+2379")
        self.assertFalse(second["bump"])

    def test_workflow_output_uses_release_name_without_build_suffix(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        plan = auto_version.plan_version(
            "version: 1.7.6-0.1.13+2378\n",
            self.pages(previous),
            self.refs(previous["tag_name"]),
            ["lib/main.dart"],
        )
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "output"
            auto_version._write_plan(output, plan, "a" * 40)
            values = dict(
                line.split("=", 1)
                for line in output.read_text(encoding="utf-8").splitlines()
            )
        self.assertEqual(values["version"], "1.7.6-0.1.14")
        self.assertEqual(values["tag"], "v1.7.6-0.1.14")

    def test_serial_runs_do_not_duplicate_or_skip_versions(self):
        first_release = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        first = auto_version.plan_version(
            "version: 1.7.6-0.1.13+2378\n",
            self.pages(first_release),
            self.refs(first_release["tag_name"]),
            ["lib/main.dart"],
        )
        second_release = self.published("1.7.6-0.1.14", release.expected_codes(3379))
        second = auto_version.plan_version(
            "version: 1.7.6-0.1.14+2379\n",
            self.pages(first_release, second_release),
            self.refs(first_release["tag_name"], second_release["tag_name"]),
            [],
        )
        self.assertEqual(first["version"], "1.7.6-0.1.14+2379")
        self.assertTrue(second["skip"])

    def test_force_new_bumps_without_app_changes(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        plan = auto_version.plan_version(
            "version: 1.7.6-0.1.13+2378\n",
            self.pages(previous),
            self.refs(previous["tag_name"]),
            [],
            mode="force-new",
        )
        self.assertEqual(plan["version"], "1.7.6-0.1.14+2379")
        with self.assertRaisesRegex(ValueError, "must be completed"):
            auto_version.plan_version(
                "version: 1.7.6-0.1.14+2379\n",
                self.pages(previous),
                self.refs(previous["tag_name"]),
                [],
                mode="force-new",
            )

    def test_failed_required_test_blocks_publication(self):
        workflow = Path(".github/workflows/release.yml").read_text(encoding="utf-8")
        verify = Path(".github/workflows/verify.yml").read_text(encoding="utf-8")
        action = Path(".github/actions/vintanium-verify/action.yml").read_text(encoding="utf-8")
        self.assertIn("needs: [prepare, verify]", workflow)
        self.assertIn("if: needs.prepare.outputs.skip != 'true'", workflow)
        self.assertIn("cancel-in-progress: false", workflow)
        self.assertIn("test/**", verify)
        self.assertIn("tool/**", verify)
        self.assertNotIn("secrets.", verify + action)
        self.assertFalse(auto_version.is_app_path("test/app_test.dart"))
        self.assertFalse(auto_version.is_app_path("docs/VG-009-auto-versioning.md"))

    def test_main_change_during_preparation_is_reloaded(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        first_sha = "a" * 40
        second_sha = "b" * 40
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "output"
            with patch.object(
                auto_version, "_checkout_main", side_effect=[first_sha, second_sha]
            ) as checkout, patch.object(
                auto_version,
                "fetch_release_data",
                return_value=(self.pages(previous), self.refs(previous["tag_name"])),
            ), patch.object(
                auto_version, "changed_paths", return_value=[]
            ), patch.object(
                auto_version, "remote_main_sha", side_effect=[second_sha, second_sha]
            ):
                auto_version.prepare_main("auto", output)
            self.assertEqual(checkout.call_count, 2)
            self.assertIn(f"commit_sha={second_sha}", output.read_text())

    def test_release_refuses_a_different_checkout_sha(self):
        with self.assertRaisesRegex(ValueError, "Release commit mismatch"):
            auto_version.require_same_commit("a" * 40, "b" * 40)
        auto_version.require_same_commit("a" * 40, "a" * 40)

    def test_manual_base_version_change_is_preserved(self):
        previous = self.published("1.7.6-0.1.13", release.expected_codes(3378))
        plan = auto_version.plan_version(
            "version: 1.8.0-0.1.0+2379\n",
            self.pages(previous),
            self.refs(previous["tag_name"]),
            ["lib/main.dart"],
        )
        self.assertEqual(plan["version"], "1.8.0-0.1.14+2379")
        self.assertTrue(plan["bump"])

    def test_version_replacement_preserves_crlf_and_comments(self):
        text = "name: app\r\nversion: 1.7.6-0.1.13+2378 # keep\r\n"
        updated = auto_version.replace_version(text, "1.7.6-0.1.14+2379")
        self.assertEqual(
            updated, "name: app\r\nversion: 1.7.6-0.1.14+2379 # keep\r\n"
        )
        self.assertEqual(updated.count("\r\n"), 2)


if __name__ == "__main__":
    unittest.main()
