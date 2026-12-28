"""Validation helpers for Vintanium prerelease builds."""

import argparse
import hmac
import os
import re
from pathlib import Path
import xml.etree.ElementTree as ET

PACKAGE_ID = "io.github.dodoko_yuria.vintanium"
SECRET_NAMES = ("KEYSTORE_BASE64", "KEYSTORE_PASSWORD", "KEY_ALIAS", "KEY_PASSWORD")
VERSION = re.compile(r"(\d+\.\d+\.\d+)-(\d+\.\d+\.\d+)\+(\d+)")
ANDROID = "{http://schemas.android.com/apk/res/android}"


def parse_version(text):
    matches = re.findall(r"^version:\s*([^\s#]+)\s*(?:#.*)?$", text, re.MULTILINE)
    if len(matches) != 1:
        raise ValueError("Expected exactly one pubspec version")
    match = VERSION.fullmatch(matches[0])
    if not match:
        raise ValueError("Expected base-fork+build version")
    build = int(match.group(3))
    if not 0 < build <= 2100000000 - 1000:
        raise ValueError("Android versionCode is out of range")
    name = f"{match.group(1)}-{match.group(2)}"
    return name, f"v{name}", build + 1000


def require_secrets(environ):
    missing = [name for name in SECRET_NAMES if not environ.get(name, "").strip()]
    if missing:
        raise ValueError("Missing secrets: " + ", ".join(missing))


def normalize_fingerprint(value):
    normalized = re.sub(r"[:\s]", "", value or "").upper()
    if not re.fullmatch(r"[0-9A-F]{64}", normalized):
        raise ValueError("SIGNING_CERT_SHA256 must contain a SHA-256 fingerprint")
    return normalized


def require_unused_tag(tag, refs):
    if any(line.split()[-1:] == [f"refs/tags/{tag}"] or
           line.split()[-1:] == [f"refs/tags/{tag}^{{}}"]
           for line in refs.splitlines()):
        raise ValueError(f"Tag {tag} already exists")


def verify_certificate(output, expected):
    expected = normalize_fingerprint(expected)
    signers = re.findall(
        r"Signer #(\d+) certificate SHA-256 digest:\s*([0-9a-fA-F:]+)",
        output,
        re.IGNORECASE,
    )
    if len(signers) != 1 or signers[0][0] != "1":
        raise ValueError("Expected exactly one APK signer")
    actual = normalize_fingerprint(signers[0][1])
    if not hmac.compare_digest(actual, expected):
        raise ValueError("APK signing certificate does not match SIGNING_CERT_SHA256")
    return actual


def verify_manifest(xml_text):
    root = ET.fromstring(xml_text)
    if root.get("package") != PACKAGE_ID:
        raise ValueError("Unexpected manifest package")
    app = root.find("application")
    if app is None or app.get(ANDROID + "debuggable", "false").lower() != "false":
        raise ValueError("APK must not be debuggable")
    activities = {e.get(ANDROID + "name") for e in app.findall("activity")}
    if "dev.imranr.obtainium.MainActivity" not in activities:
        raise ValueError("MainActivity is missing")
    providers = {
        e.get(ANDROID + "name"): e.get(ANDROID + "authorities")
        for e in app.findall("provider")
    }
    if providers.get("androidx.core.content.FileProvider") != PACKAGE_ID:
        raise ValueError("Unexpected FileProvider authority")
    if providers.get("rikka.shizuku.ShizukuProvider") != PACKAGE_ID + ".shizuku":
        raise ValueError("Unexpected Shizuku authority")
    permissions = {e.get(ANDROID + "name") for e in root.findall("uses-permission")}
    required = {
        "android.permission.REQUEST_INSTALL_PACKAGES",
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.QUERY_ALL_PACKAGES",
    }
    if not required.issubset(permissions):
        raise ValueError("Required Android permissions are missing")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=[
        "version", "secrets", "fingerprint", "tag", "certificate", "manifest",
    ])
    parser.add_argument("args", nargs="*")
    ns = parser.parse_args()
    args = ns.args
    try:
        if ns.command == "version":
            name, tag, code = parse_version(Path("pubspec.yaml").read_text())
            with open(args[0], "a", encoding="utf-8") as output:
                output.write(f"version={name}\ntag={tag}\nversion_code={code}\n")
        elif ns.command == "secrets":
            require_secrets(os.environ)
        elif ns.command == "fingerprint":
            normalize_fingerprint(os.environ.get("SIGNING_CERT_SHA256"))
        elif ns.command == "tag":
            require_unused_tag(args[0], Path(args[1]).read_text())
        elif ns.command == "certificate":
            print(verify_certificate(
                Path(args[0]).read_text(), os.environ.get("SIGNING_CERT_SHA256"),
            ))
        elif ns.command == "manifest":
            verify_manifest(Path(args[0]).read_text())
    except (ValueError, OSError, IndexError, ET.ParseError) as error:
        parser.exit(1, f"Release validation failed: {error}\n")


if __name__ == "__main__":
    main()
