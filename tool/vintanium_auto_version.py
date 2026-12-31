import json
import os
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path

import vintanium_release as release

VERSION_FIELD = re.compile(
    r"(?m)^(?P<prefix>[ \t]*version:[ \t]*)(?P<value>[^ \t\r\n#]+)"
    r"(?P<suffix>[^\r\n]*)(?P<carriage>\r?)$"
)
TAG_VERSION = re.compile(r"v(\d+\.\d+\.\d+-\d+\.\d+\.\d+)")
APP_FILES = {"pubspec.yaml", "pubspec.lock", ".flutter", "build.sh", "sign.sh"}
APP_DIRECTORIES = ("lib/", "android/", "assets/", ".flutter/")
BOT_NAME = "github-actions[bot]"
BOT_EMAIL = "41898282+github-actions[bot]@users.noreply.github.com"
MAX_PREPARE_ATTEMPTS = 5


@dataclass(frozen=True)
class VersionInfo:
    name: str
    tag: str
    base: tuple
    fork: tuple
    build: int

    @property
    def key(self):
        return self.base + self.fork

    @property
    def channel(self):
        return self.base + self.fork[:2]

    @property
    def version_code(self):
        return self.build + 1000

    @property
    def full_version(self):
        return f"{self.name}+{self.build}"


@dataclass(frozen=True)
class ReleaseInfo:
    tag: str
    key: tuple
    channel: tuple
    patch: int
    build: int
    codes: dict


def parse_version_info(text):
    matches = re.findall(
        r"^version:\s*([^\s#]+)\s*(?:#.*)?$", text, re.MULTILINE
    )
    if len(matches) != 1:
        raise ValueError("Expected exactly one pubspec version")
    match = release.VERSION.fullmatch(matches[0])
    if not match:
        raise ValueError("Expected base-fork+build version")
    name = f"{match.group(1)}-{match.group(2)}"
    _, tag, _ = release.parse_version("version: " + matches[0])
    base = tuple(int(part) for part in match.group(1).split("."))
    fork = tuple(int(part) for part in match.group(2).split("."))
    build = int(match.group(3))
    return VersionInfo(name, tag, base, fork, build)


def replace_version(text, value):
    matches = list(VERSION_FIELD.finditer(text))
    if len(matches) != 1:
        raise ValueError("Expected exactly one version field")
    parse_version_info("version: " + matches[0].group("value"))
    parse_version_info("version: " + value)
    match = matches[0]
    return (
        text[:match.start("value")]
        + value
        + text[match.end("value"):]
    )


def next_version(current):
    return with_auto_numbers(current, current.fork[2] + 1, current.build + 1)


def with_auto_numbers(current, patch, build):
    name = (
        f"{current.base[0]}.{current.base[1]}.{current.base[2]}-"
        f"{current.fork[0]}.{current.fork[1]}.{patch}+{build}"
    )
    return parse_version_info("version: " + name)


def is_app_path(path):
    return path in APP_FILES or path.startswith(APP_DIRECTORIES)


def app_changes(paths):
    return any(is_app_path(path) for path in paths)


def tag_version(tag):
    if not isinstance(tag, str):
        return None
    match = TAG_VERSION.fullmatch(tag or "")
    if not match:
        return None
    base, fork = match.group(1).split("-")
    base_parts = tuple(int(part) for part in base.split("."))
    fork_parts = tuple(int(part) for part in fork.split("."))
    return base_parts + fork_parts


def parse_tag_refs(refs):
    found = set()
    for line in refs.splitlines():
        parts = line.split()
        if parts:
            found.add(parts[-1])
    return found


def tag_exists(tag, refs):
    found = parse_tag_refs(refs)
    return (
        f"refs/tags/{tag}" in found
        or f"refs/tags/{tag}^{{}}" in found
    )


def _release_info(item, legacy_loader):
    tag = item.get("tag_name")
    key = tag_version(tag)
    if key is None:
        return None
    codes = release.parse_codes(item.get("body"))
    assets = item.get("assets", [])
    if not isinstance(assets, list) or any(
        not isinstance(asset, dict) for asset in assets
    ):
        raise ValueError(f"Unexpected assets for release {tag}")
    names = {asset.get("name") for asset in assets}
    if codes is None:
        codes = legacy_loader(tag)
    for abi in codes:
        if f"Vintanium-{tag[1:]}-{abi}.apk" not in names:
            raise ValueError(f"Previous release is missing the {abi} APK")
    split_abis = set(codes).intersection(release.ABI_CODES)
    if split_abis:
        if split_abis != set(release.ABI_CODES):
            raise ValueError("Previous release has an incomplete split APK set")
        bases = set()
        for abi, code in codes.items():
            if abi == "universal":
                continue
            base = code // 10
            if code != base * 10 + release.ABI_CODES[abi]:
                raise ValueError("Previous release has an invalid split versionCode")
            bases.add(base)
        if len(bases) != 1:
            raise ValueError("Previous release APK versionCodes do not match")
        base_code = bases.pop()
        if "universal" in codes and codes["universal"] != base_code:
            raise ValueError("Previous release universal versionCode does not match")
    else:
        if set(codes) != {"universal"}:
            raise ValueError("Previous release has no recognized APK set")
        base_code = codes["universal"]
    build = base_code - 1000
    if build < 1:
        raise ValueError("Previous release has an invalid build number")
    return ReleaseInfo(
        tag=tag,
        key=key,
        channel=key[:5],
        patch=key[5],
        build=build,
        codes=codes,
    )


def published_releases(pages, refs, legacy_loader=release.load_legacy_codes):
    if not isinstance(pages, list) or any(
        not isinstance(page, list) for page in pages
    ):
        raise ValueError("Unexpected GitHub releases response")
    items = [item for page in pages for item in page]
    if any(not isinstance(item, dict) for item in items):
        raise ValueError("Unexpected GitHub release entry")
    snapshots = []
    seen = set()
    for item in items:
        tag = item.get("tag_name")
        if tag_version(tag) is None:
            continue
        if item.get("draft") is False and item.get("published_at"):
            if tag in seen:
                raise ValueError(f"Duplicate published release: {tag}")
            seen.add(tag)
            if not tag_exists(tag, refs):
                raise ValueError(f"Published release tag is missing: {tag}")
            snapshots.append(_release_info(item, legacy_loader))
    return sorted(snapshots, key=lambda item: item.key)


def release_drafts(pages):
    return {
        item.get("tag_name")
        for page in pages
        for item in page
        if isinstance(item, dict)
        and item.get("draft") is True
        and tag_version(item.get("tag_name")) is not None
    }


def _codes_for(info):
    return release.expected_codes(
        info.version_code, info.name == release.TRANSITION_VERSION
    )


def _new_tag_conflict(info, pages, refs):
    if tag_exists(info.tag, refs):
        raise ValueError(
            f"Tag already exists without a matching published release: {info.tag}"
        )
    if info.tag in release_drafts(pages):
        raise ValueError(f"A draft release already uses tag {info.tag}")


def plan_version(
    text,
    pages,
    refs,
    changed_paths,
    mode="auto",
    legacy_loader=release.load_legacy_codes,
):
    if mode not in ("auto", "force-new"):
        raise ValueError("Release mode must be auto or force-new")
    current = parse_version_info(text)
    if not isinstance(pages, list) or any(
        not isinstance(page, list) for page in pages
    ):
        raise ValueError("Unexpected GitHub releases response")
    versions = published_releases(pages, refs, legacy_loader)
    drafts = release_drafts(pages)
    if current.tag in drafts:
        raise ValueError(f"A draft release already uses tag {current.tag}")
    if tag_exists(current.tag, refs) and not any(
        item.tag == current.tag for item in versions
    ):
        raise ValueError(f"Tag exists without a published release: {current.tag}")
    matching = [item for item in versions if item.tag == current.tag]
    latest = versions[-1] if versions else None
    has_changes = app_changes(changed_paths)
    if matching:
        if len(matching) != 1:
            raise ValueError(f"Duplicate published release: {current.tag}")
        published = matching[0]
        if latest is None or latest.tag != current.tag:
            raise ValueError("pubspec version is behind the latest published release")
        if current.build != published.build:
            raise ValueError("pubspec build number does not match its published release")
        if _codes_for(current) != published.codes:
            raise ValueError("pubspec versionCodes do not match the published release")
        if mode == "auto" and not has_changes:
            return {
                "skip": True,
                "version": current.full_version,
                "tag": current.tag,
                "version_code": current.version_code,
                "transition": current.name == release.TRANSITION_VERSION,
                "previous_codes": {},
                "diff_base": current.tag,
            }
        new = next_version(current)
        _new_tag_conflict(new, pages, refs)
        release.require_increase(_codes_for(new), published.codes)
        return {
            "skip": False,
            "bump": True,
            "version": new.full_version,
            "tag": new.tag,
            "version_code": new.version_code,
            "transition": new.name == release.TRANSITION_VERSION,
            "previous_codes": published.codes,
            "diff_base": published.tag,
        }
    if latest is None:
        if mode == "auto" and not has_changes:
            return {
                "skip": True,
                "version": current.full_version,
                "tag": current.tag,
                "version_code": current.version_code,
                "transition": current.name == release.TRANSITION_VERSION,
                "previous_codes": {},
                "diff_base": "",
            }
        return {
            "skip": False,
            "bump": False,
            "version": current.full_version,
            "tag": current.tag,
            "version_code": current.version_code,
            "transition": current.name == release.TRANSITION_VERSION,
            "previous_codes": {},
            "diff_base": "",
        }
    if current.key <= latest.key:
        raise ValueError("pubspec version is behind the latest published release")
    if current.channel == latest.channel:
        if current.fork[2] != latest.patch + 1:
            raise ValueError(
                "Unpublished version must be exactly one prerelease after the latest release"
            )
    elif current.channel > latest.channel:
        expected_patch = latest.patch + 1
        expected_build = latest.build + 1
        if current.fork[2] != expected_patch or current.build != expected_build:
            normalized = with_auto_numbers(current, expected_patch, expected_build)
            _new_tag_conflict(normalized, pages, refs)
            release.require_increase(_codes_for(normalized), latest.codes)
            return {
                "skip": False,
                "bump": True,
                "version": normalized.full_version,
                "tag": normalized.tag,
                "version_code": normalized.version_code,
                "transition": normalized.name == release.TRANSITION_VERSION,
                "previous_codes": latest.codes,
                "diff_base": latest.tag,
            }
    if current.build <= latest.build:
        raise ValueError("Build number must increase beyond the latest published release")
    if current.build != latest.build + 1:
        raise ValueError(
            "Unpublished build number must be exactly one above the latest release"
        )
    release.require_increase(_codes_for(current), latest.codes)
    if mode == "force-new":
        raise ValueError(
            f"Unpublished version {current.tag} must be completed before force-new"
        )
    return {
        "skip": False,
        "bump": False,
        "version": current.full_version,
        "tag": current.tag,
        "version_code": current.version_code,
        "transition": current.name == release.TRANSITION_VERSION,
        "previous_codes": latest.codes,
        "diff_base": latest.tag,
    }


def require_same_commit(actual, expected):
    if not actual or not expected or actual != expected:
        raise ValueError(
            f"Release commit mismatch: checked out {actual or '<none>'}, "
            f"expected {expected or '<none>'}"
        )


def remote_main_sha():
    output = subprocess.check_output(
        ["git", "ls-remote", "--heads", "origin", "refs/heads/main"],
        text=True,
    )
    matches = [line.split()[0] for line in output.splitlines() if line.split()]
    if len(matches) != 1:
        raise ValueError("Could not determine the current origin/main SHA")
    return matches[0]


def changed_paths(base_tag, head):
    if not base_tag:
        output = subprocess.check_output(
            ["git", "ls-files", "-z"], text=True
        )
    else:
        output = subprocess.check_output(
            ["git", "diff", "--name-only", "--no-renames", f"{base_tag}..{head}"],
            text=True,
        )
    if "\0" in output:
        return [path for path in output.split("\0") if path]
    return output.splitlines()


def fetch_release_data():
    repository = os.environ.get("GITHUB_REPOSITORY", "").strip()
    if not repository:
        raise ValueError("GITHUB_REPOSITORY is not set")
    output = subprocess.check_output(
        [
            "gh", "api", "--paginate", "--slurp",
            f"repos/{repository}/releases?per_page=100",
        ],
        text=True,
    )
    pages = json.loads(output)
    refs = subprocess.check_output(
        ["git", "ls-remote", "--tags", "origin"], text=True
    )
    return pages, refs


def _git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def _checkout_main():
    subprocess.check_call(["git", "fetch", "origin", "main", "--tags"])
    subprocess.check_call(["git", "checkout", "--detach", "origin/main"])
    return _git("rev-parse", "HEAD")


def _write_plan(output_path, plan, commit_sha):
    release.write_output(output_path, {
        "skip": str(plan["skip"]).lower(),
        "version": plan["version"].split("+", 1)[0],
        "tag": plan["tag"],
        "version_code": plan["version_code"],
        "transition": str(plan["transition"]).lower(),
        "previous_codes": json.dumps(
            plan["previous_codes"], separators=(",", ":"), sort_keys=True
        ),
        "diff_base": plan["diff_base"],
        "commit_sha": commit_sha,
    })


def prepare_main(mode, output_path):
    for _ in range(MAX_PREPARE_ATTEMPTS):
        base_sha = _checkout_main()
        pages, refs = fetch_release_data()
        with Path("pubspec.yaml").open(
            "r", encoding="utf-8", newline=""
        ) as pubspec:
            current_text = pubspec.read()
        versions = published_releases(pages, refs)
        base_tag = versions[-1].tag if versions else ""
        paths = changed_paths(base_tag, base_sha)
        plan = plan_version(current_text, pages, refs, paths, mode)
        if plan["skip"]:
            if remote_main_sha() != base_sha:
                continue
            _write_plan(output_path, plan, base_sha)
            print(
                f"Release skipped: {plan['tag']} is published and no new "
                "application changes were found."
            )
            return
        if not plan.get("bump"):
            if remote_main_sha() != base_sha:
                continue
            _write_plan(output_path, plan, base_sha)
            print(f"Using prepared version {plan['version']} on {base_sha}.")
            return
        if remote_main_sha() != base_sha:
            continue
        new_text = replace_version(current_text, plan["version"])
        with Path("pubspec.yaml").open(
            "w", encoding="utf-8", newline=""
        ) as pubspec:
            pubspec.write(new_text)
        subprocess.check_call(["git", "add", "--", "pubspec.yaml"])
        subprocess.check_call(
            [
                "git", "-c", f"user.name={BOT_NAME}", "-c",
                f"user.email={BOT_EMAIL}", "commit",
                f"--author={BOT_NAME} <{BOT_EMAIL}>", "--only", "pubspec.yaml",
                "-m", f"Bump Vintanium version to {plan['version']}",
            ]
        )
        files = _git(
            "diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD"
        ).splitlines()
        if files != ["pubspec.yaml"]:
            raise ValueError("Automatic version commit must contain only pubspec.yaml")
        commit_sha = _git("rev-parse", "HEAD")
        try:
            subprocess.check_call(
                ["git", "push", "origin", "HEAD:refs/heads/main"]
            )
        except subprocess.CalledProcessError:
            if remote_main_sha() != base_sha:
                continue
            raise
        subprocess.check_call(["git", "fetch", "origin", "main"])
        subprocess.check_call(
            ["git", "merge-base", "--is-ancestor", commit_sha, "origin/main"]
        )
        _write_plan(output_path, plan, commit_sha)
        print(f"Prepared version {plan['version']} on {commit_sha}.")
        return
    raise ValueError(
        "origin/main changed repeatedly while preparing the version; retry the workflow"
    )
