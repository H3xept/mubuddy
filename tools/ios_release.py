#!/usr/bin/env python3
"""Build, inspect, export, or upload HIDPhone using an explicitly selected Apple team."""

import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
APP_ID = "com.leonardocascianelli.hidphone"
BUNDLE_IDS = {APP_ID, APP_ID + ".broadcast", APP_ID + ".activity"}
DEFAULT_ARCHIVE = ROOT / "build/archives/HIDPhone.xcarchive"


def environment():
    result = dict(os.environ)
    result.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    return result


def run(command, *, capture=False):
    result = subprocess.run(command, cwd=ROOT, env=environment(), text=True, capture_output=capture)
    if result.returncode:
        if capture:
            sys.stderr.write(result.stdout + result.stderr)
        raise RuntimeError(f"{Path(command[0]).name} failed (exit {result.returncode}).")
    return result.stdout + result.stderr if capture else ""


def team_id(value):
    if not value or not re.fullmatch(r"[A-Z0-9]{10}", value):
        raise RuntimeError("Set IOS_TEAM to the 10-character Apple Developer team ID that owns the existing bundle IDs.")
    return value


def build_number(value):
    if not value or not re.fullmatch(r"[1-9][0-9]{0,3}(\.[0-9]{1,2}){0,2}", value):
        raise RuntimeError("Set IOS_BUILD_NUMBER to a new CFBundleVersion, such as 2 or 2.1.")
    return value


def auth_flags():
    values = [os.environ.get(name) for name in ("ASC_KEY_PATH", "ASC_KEY_ID", "ASC_ISSUER_ID")]
    if not any(values):
        return []  # Use the Apple Account already configured in Xcode.
    if not all(values):
        raise RuntimeError("API-key authentication requires ASC_KEY_PATH, ASC_KEY_ID, and ASC_ISSUER_ID together.")
    path = Path(values[0]).expanduser().resolve()
    if not path.is_file():
        raise RuntimeError("ASC_KEY_PATH does not point to an existing App Store Connect .p8 key.")
    return ["-authenticationKeyPath", str(path), "-authenticationKeyID", values[1], "-authenticationKeyIssuerID", values[2]]


def inspect_archive(path, team):
    app = path / "Products/Applications/HIDPhone.app"
    bundles = [app, *sorted((app / "PlugIns").glob("*.appex"))]
    found = set()
    for bundle in bundles:
        info = bundle / "Info.plist"
        if not info.is_file():
            raise RuntimeError(f"The archive is incomplete: missing {bundle.name}/Info.plist.")
        data = plistlib.loads(info.read_bytes())
        found.add(data.get("CFBundleIdentifier"))
        signed = run(["/usr/bin/codesign", "-dv", "--verbose=4", str(bundle)], capture=True)
        match = re.search(r"^TeamIdentifier=(.+)$", signed, re.MULTILINE)
        if not match or match.group(1) != team:
            raise RuntimeError(f"{bundle.name} was not signed by the selected team {team}.")
    if len(bundles) != 3 or found != BUNDLE_IDS:
        raise RuntimeError("The archive does not contain exactly the existing app, broadcast, and activity bundle IDs.")
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)])


def doctor():
    developer = Path(environment()["DEVELOPER_DIR"])
    if not developer.is_dir():
        raise RuntimeError(f"Xcode's developer directory is missing: {developer}")
    print(run(["/usr/bin/xcodebuild", "-version"], capture=True).strip())
    # These commands expose license, first-launch, runtime, and device failures directly from Apple's tools.
    run(["/usr/bin/xcodebuild", "-showsdks"])
    run(["/usr/bin/xcrun", "simctl", "list", "runtimes"])
    run(["/usr/bin/xcrun", "devicectl", "list", "devices"])
    run(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"])
    print("Repository default team: A25CNQ56VR (documented as a Personal Team).")
    print("Release commands require IOS_TEAM explicitly; TestFlight requires Apple Developer Program membership.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["doctor", "archive", "export", "upload"])
    parser.add_argument("--team", default=os.environ.get("IOS_TEAM"))
    parser.add_argument("--build-number", default=os.environ.get("IOS_BUILD_NUMBER"))
    parser.add_argument("--archive", type=Path, default=os.environ.get("IOS_ARCHIVE_PATH") or DEFAULT_ARCHIVE)
    parser.add_argument("--dry-run", action="store_true", help="Print the planned operation without building, exporting, or uploading.")
    args = parser.parse_args()
    if args.action == "doctor":
        doctor()
        return
    team = team_id(args.team)
    archive = args.archive.expanduser().resolve()
    if args.action == "archive":
        number = build_number(args.build_number)
        command = [
            "/usr/bin/xcodebuild", "-project", "ios/HIDPhone.xcodeproj", "-scheme", "HIDPhone",
            "-configuration", "Release", "-destination", "generic/platform=iOS",
            "-derivedDataPath", "build/ios-release", "-archivePath", str(archive), "-allowProvisioningUpdates",
            f"DEVELOPMENT_TEAM={team}", f"CURRENT_PROJECT_VERSION={number}", *auth_flags(), "archive",
        ]
        if args.dry_run:
            print(json.dumps({"action": "archive", "team": team, "build": number, "bundleIDs": sorted(BUNDLE_IDS), "archive": str(archive)}, indent=2))
            return
        if archive.exists():
            raise RuntimeError("This archive path already exists. Choose a new IOS_ARCHIVE_PATH to preserve the previous build.")
        archive.parent.mkdir(parents=True, exist_ok=True)
        run(command)
        inspect_archive(archive, team)
        print(f"Signed archive verified: {archive}")
        return
    options = {
        "method": "app-store-connect",
        "destination": "upload" if args.action == "upload" else "export",
        "teamID": team,
        "signingStyle": "automatic",
        "manageAppVersionAndBuildNumber": False,
        "uploadSymbols": True,
        "stripSwiftSymbols": True,
    }
    if args.dry_run:
        print(json.dumps({"action": args.action, "archive": str(archive), "exportOptions": options}, indent=2))
        return
    inspect_archive(archive, team)
    output = ROOT / "build/testflight" / args.action
    output.mkdir(parents=True, exist_ok=True)
    options_file = output / "ExportOptions.plist"
    options_file.write_bytes(plistlib.dumps(options))
    run([
        "/usr/bin/xcodebuild", "-exportArchive", "-archivePath", str(archive),
        "-exportPath", str(output), "-exportOptionsPlist", str(options_file),
        "-allowProvisioningUpdates", *auth_flags(),
    ])
    if args.action == "upload":
        print("Apple's upload command completed. Verify build processing and export-compliance status in App Store Connect before enabling TestFlight testers.")
    else:
        print(f"Export completed: {output}")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError, plistlib.InvalidFileException) as error:
        print(f"iOS release: {error}", file=sys.stderr)
        sys.exit(1)
