import argparse
import json
import re
import shutil
import subprocess
from pathlib import Path

PACKAGE_ID = "io.github.dodoko_yuria.vintanium"
SECRET_NAMES = ("KEYSTORE_BASE64", "KEYSTORE_PASSWORD", "KEY_ALIAS", "KEY_PASSWORD")
VERSION = re.compile(r"(\d+\.\d+\.\d+)-(\d+\.\d+\.\d+)\+(\d+)")
TAG = re.compile(r"v\d+\.\d+\.\d+-\d+\.\d+\.\d+")
ABI_CODES = {"arm64-v8a": 3, "armeabi-v7a": 2, "x86_64": 1}
TRANSITION_VERSION = "1.7.6-0.1.1"
LEGACY_VERSION = "1.7.6-0.1.0"
MAX_CODE = 2_100_000_000
BLOCK = re.compile(r"<!-- vintanium-version-codes\s*\n(.*?)\n-->", re.DOTALL)


def parse_version(text):
    matches = re.findall(r"^version:\s*([^\s#]+)\s*(?:#.*)?$", text, re.MULTILINE)
    if len(matches) != 1:
        raise ValueError("Expected exactly one pubspec version")
    match = VERSION.fullmatch(matches[0])
    if not match:
        raise ValueError("Expected base-fork+build version")
    base = int(match.group(3)) + 1000
    if not 1000 < base <= (MAX_CODE - max(ABI_CODES.values())) // 10:
        raise ValueError("Android split versionCode is out of range")
    name = f"{match.group(1)}-{match.group(2)}"
    return name, f"v{name}", base


def require_secrets(environ):
    missing = [name for name in SECRET_NAMES if not environ.get(name, "").strip()]
    if missing:
        raise ValueError("Missing secrets: " + ", ".join(missing))


def expected_codes(base, transition=False):
    if not 1000 < base <= (MAX_CODE - max(ABI_CODES.values())) // 10:
        raise ValueError("Android split versionCode is out of range")
    codes = {abi: base * 10 + code for abi, code in ABI_CODES.items()}
    if transition:
        codes["universal"] = base
    return codes


def require_increase(current, previous):
    for abi, code in current.items():
        if not previous:
            continue
        if abi == "universal":
            prior = max(previous.values())
        else:
            prior = previous.get(abi, previous.get("universal"))
        if prior is None:
            raise ValueError(f"No previous versionCode for {abi}")
        if code <= prior:
            raise ValueError(f"versionCode for {abi} must increase: {code} <= {prior}")


def parse_codes(body):
    matches = BLOCK.findall(body or "")
    if not matches:
        if "vintanium-version-codes" in (body or ""):
            raise ValueError("Malformed versionCode block")
        return None
    if len(matches) != 1:
        raise ValueError("Duplicate versionCode blocks")
    codes = json.loads(matches[0])
    allowed = set(ABI_CODES) | {"universal"}
    if (not isinstance(codes, dict) or not codes or not set(codes).issubset(allowed)
            or any(type(v) is not int or not 0 < v <= MAX_CODE for v in codes.values())):
        raise ValueError("Invalid versionCode block")
    return codes


def legacy_codes(tag, pubspec, gradle):
    if tag != "v" + LEGACY_VERSION:
        raise ValueError("Previous release has no versionCode block")
    name, _, base = parse_version(pubspec)
    if name != LEGACY_VERSION:
        raise ValueError("Previous pubspec does not match the release tag")
    if not re.search(r"versionCode\s*=\s*flutterVersionCode\.toInt\(\)\s*\+\s*1000", gradle):
        raise ValueError("Previous Gradle versionCode formula is unknown")
    if not re.search(r"versionCodeOverride\s*=\s*variant\.versionCode\s*\*\s*10\s*\+\s*abiVersionCode", gradle):
        raise ValueError("Previous Gradle split formula is unknown")
    if not re.search(r'applicationId\s*=\s*"' + re.escape(PACKAGE_ID) + r'"', gradle):
        raise ValueError("Previous package ID is unexpected")
    return {"universal": base}


def load_legacy_codes(tag):
    def show(path):
        return subprocess.check_output(
            ["git", "show", f"{tag}:{path}"], text=True, encoding="utf-8"
        )
    return legacy_codes(tag, show("pubspec.yaml"), show("android/app/build.gradle.kts"))


def plan_release(tag, pages, refs, legacy_loader=load_legacy_codes):
    if not TAG.fullmatch(tag):
        raise ValueError("Invalid release tag")
    if not isinstance(pages, list) or any(not isinstance(page, list) for page in pages):
        raise ValueError("Unexpected GitHub releases response")
    releases = [release for page in pages for release in page]
    if any(not isinstance(item, dict) for item in releases):
        raise ValueError("Unexpected GitHub release entry")
    matching = [r for r in releases if r.get("tag_name") == tag]
    from vintanium_auto_version import (
        published_releases,
        release_drafts,
        tag_exists as has_tag,
        tag_version,
    )

    exists = has_tag(tag, refs)
    if matching:
        if (len(matching) == 1 and matching[0].get("draft") is False
                and matching[0].get("published_at") and exists):
            published = published_releases(pages, refs, legacy_loader)
            if not published or published[-1].tag != tag:
                raise ValueError("Release version is behind the latest published release")
            return True, {}
        raise ValueError("Release tag conflicts with a draft or an incomplete release")
    if exists or tag in release_drafts(pages):
        raise ValueError("Tag exists without a published release")
    published = published_releases(pages, refs, legacy_loader)
    if not published:
        return False, {}
    latest = published[-1]
    target_key = tag_version(tag)
    if target_key is None or target_key <= latest.key:
        raise ValueError("Release version is not newer than the latest published release")
    return False, latest.codes


def stage_split(source, destination, version):
    destination.mkdir(parents=True, exist_ok=True)
    found = {}
    for path in source.glob("*.apk"):
        if "normal" not in path.name or "release" not in path.name:
            continue
        for abi in ABI_CODES:
            if re.search(r"(?:^|-)" + re.escape(abi) + r"(?=-|\.apk$)", path.name):
                if abi in found:
                    raise ValueError(f"Multiple APKs for {abi}")
                found[abi] = path
    if set(found) != set(ABI_CODES):
        raise ValueError("The complete set of split APKs was not built")
    for abi, path in found.items():
        shutil.copyfile(path, destination / f"Vintanium-{version}-{abi}.apk")


def stage_universal(source, destination, version):
    path = source / "app-normal-release.apk"
    if not path.is_file():
        raise ValueError("Universal APK was not built")
    shutil.copyfile(path, destination / f"Vintanium-{version}-universal.apk")


def inspect_apks(directory, analyzer, version, base, transition, previous):
    expected = expected_codes(base, transition)
    names = {f"Vintanium-{version}-{abi}.apk" for abi in expected}
    if {p.name for p in directory.glob("*.apk")} != names:
        raise ValueError("Prepared APK set does not match the release")
    actual = {}
    for abi, expected_code in expected.items():
        apk = directory / f"Vintanium-{version}-{abi}.apk"
        def manifest(field):
            return subprocess.check_output(
                [str(analyzer), "manifest", field, str(apk)], text=True
            ).strip()
        if manifest("application-id") != PACKAGE_ID:
            raise ValueError(f"Unexpected package ID for {abi}")
        code = int(manifest("version-code"))
        if code != expected_code:
            raise ValueError(f"Unexpected versionCode for {abi}: {code}")
        actual[abi] = code
    require_increase(actual, previous)
    return actual


def release_notes(version, codes):
    changes = (
        "- Классический список приложений и компактная панель команд.\n"
        "- Новая иконка Vintanium и обновлённое описание проекта.\n"
        "- Самообновление с выбором подходящей архитектуры.\n"
        if version == TRANSITION_VERSION else "- Обновление Vintanium.\n"
    )
    hints = (
        "Выберите APK для архитектуры устройства. "
        "arm64-v8a подходит большинству современных Android-устройств, "
        "armeabi-v7a предназначен для 32-битных ARM, x86_64 — для x86-64.\n"
    )
    if "universal" in codes:
        hints += (
            "Universal включён для перехода со старого самообновления. "
            "После установки следующий выпуск можно получать по ABI.\n"
        )
    block = json.dumps(codes, ensure_ascii=True, sort_keys=True, separators=(",", ":"))
    return (f"Vintanium {version} — предварительный выпуск.\n\n"
            f"{changes}\n{hints}\n"
            f"<!-- vintanium-version-codes\n{block}\n-->\n")


def write_output(path, values):
    with path.open("a", encoding="utf-8") as output:
        for key, value in values.items():
            output.write(f"{key}={value}\n")


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    version = commands.add_parser("version")
    version.add_argument("output", type=Path)
    prepare = commands.add_parser("prepare")
    prepare.add_argument("mode", choices=("auto", "force-new"))
    prepare.add_argument("output", type=Path)
    check_commit = commands.add_parser("check-commit")
    check_commit.add_argument("expected_sha")
    check_commit.add_argument("expected_version")
    plan = commands.add_parser("plan")
    plan.add_argument("tag")
    plan.add_argument("releases", type=Path)
    plan.add_argument("refs", type=Path)
    plan.add_argument("output", type=Path)
    commands.add_parser("secrets")
    for name in ("stage-split", "stage-universal"):
        stage = commands.add_parser(name)
        stage.add_argument("source", type=Path)
        stage.add_argument("destination", type=Path)
        stage.add_argument("version")
    inspect = commands.add_parser("inspect")
    inspect.add_argument("directory", type=Path)
    inspect.add_argument("analyzer", type=Path)
    inspect.add_argument("version")
    inspect.add_argument("base", type=int)
    inspect.add_argument("transition", choices=("true", "false"))
    inspect.add_argument("previous")
    inspect.add_argument("output", type=Path)
    notes = commands.add_parser("notes")
    notes.add_argument("version")
    notes.add_argument("codes", type=Path)
    notes.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "version":
            name, tag, base = parse_version(Path("pubspec.yaml").read_text(encoding="utf-8"))
            write_output(args.output, {
                "version": name, "tag": tag, "version_code": base,
                "transition": str(name == TRANSITION_VERSION).lower(),
            })
        elif args.command == "prepare":
            from vintanium_auto_version import prepare_main
            prepare_main(args.mode, args.output)
        elif args.command == "check-commit":
            from vintanium_auto_version import require_same_commit
            actual_sha = subprocess.check_output(
                ["git", "rev-parse", "HEAD"], text=True
            ).strip()
            require_same_commit(actual_sha, args.expected_sha)
            version, _, _ = parse_version(
                Path("pubspec.yaml").read_text(encoding="utf-8")
            )
            if version != args.expected_version:
                raise ValueError(
                    f"Release version mismatch: checked out {version}, "
                    f"expected {args.expected_version}"
                )
        elif args.command == "plan":
            skip, previous = plan_release(
                args.tag, json.loads(args.releases.read_text(encoding="utf-8")),
                args.refs.read_text(encoding="utf-8"),
            )
            write_output(args.output, {
                "skip": str(skip).lower(),
                "previous_codes": json.dumps(previous, separators=(",", ":")),
            })
            if skip:
                print(f"{args.tag} is already published; skipping release.")
        elif args.command == "secrets":
            import os
            require_secrets(os.environ)
        elif args.command == "stage-split":
            stage_split(args.source, args.destination, args.version)
        elif args.command == "stage-universal":
            stage_universal(args.source, args.destination, args.version)
        elif args.command == "inspect":
            codes = inspect_apks(args.directory, args.analyzer, args.version,
                                 args.base, args.transition == "true", json.loads(args.previous))
            args.output.write_text(json.dumps(codes, sort_keys=True), encoding="utf-8")
        elif args.command == "notes":
            codes = json.loads(args.codes.read_text(encoding="utf-8"))
            args.output.write_text(release_notes(args.version, codes), encoding="utf-8")
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release preparation failed: {error}\n")


if __name__ == "__main__":
    main()
