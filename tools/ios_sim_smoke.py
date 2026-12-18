#!/usr/bin/env python3
"""Launch a fresh simulator app with synthetic local notes; retain screenshots and relaunch evidence."""

import hashlib
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = "com.leonardocascianelli.hidphone"


def simctl(*arguments, capture=False, timeout=180):
    print("simctl " + " ".join(map(str, arguments)), flush=True)
    return subprocess.run(["xcrun", "simctl", *map(str, arguments)], check=True,
                          text=True, stdout=subprocess.PIPE if capture else None, timeout=timeout).stdout


def main(prepare_only=False):
    app = ROOT / "build/ios-sim/Build/Products/Debug-iphonesimulator/HIDPhone.app"
    if not prepare_only and not app.is_dir():
        raise SystemExit("Build the simulator app with make ios-sim-build first.")
    evidence = ROOT / "build/setup"
    evidence.mkdir(parents=True, exist_ok=True)
    inventory = json.loads(simctl("list", "devices", "available", "--json", capture=True))
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True).strip()
    sdk_major = int(sdk.split(".")[0])
    def runtime_version(item):
        runtime = item[0]
        if ".iOS-" not in runtime:
            return ()
        return tuple(int(part) for part in runtime.rsplit(".iOS-", 1)[1].split("-") if part.isdigit())

    candidates = [device for runtime, devices in sorted(inventory["devices"].items(), key=runtime_version, reverse=True)
                  if runtime_version((runtime, devices))[:1] == (sdk_major,) for device in devices
                  if device.get("isAvailable") and device["name"].startswith("iPhone")]
    if not candidates:
        raise SystemExit(f"No available iPhone runtime matching the active iOS {sdk_major} SDK is installed.")
    device = next((item for item in candidates if item["state"] == "Booted"), candidates[0])
    udid = device["udid"]
    if device["state"] != "Booted":
        simctl("boot", udid)
    print(f"Selected {device['name']} ({udid}) for iOS SDK {sdk}", flush=True)
    if prepare_only:
        # Let callers start booting separately from installation.
        return
    simctl("bootstatus", udid, "-b", timeout=300)
    # A fresh runtime can report boot completion before its installation services settle.
    if os.environ.get("CI") == "true":
        time.sleep(30)
    try:
        simctl("install", udid, app, timeout=300)
    except subprocess.TimeoutExpired:
        if os.environ.get("CI") != "true":
            raise
        print("Simulator installation timed out; restarting this CI simulator once before retrying.", flush=True)
        simctl("shutdown", udid, timeout=60)
        simctl("boot", udid, timeout=60)
        simctl("bootstatus", udid, "-b", timeout=180)
        simctl("install", udid, app, timeout=180)
    container = Path(simctl("get_app_container", udid, BUNDLE, "data", capture=True).strip())
    notes = container / "Library/Application Support/Notes"
    fixture = ROOT / "ios/Packages/NotesKit/Tests/NotesKitTests/Fixtures/recording.m4a"
    note_id = str(uuid.uuid4()).upper()
    folder = notes / note_id
    folder.mkdir(parents=True)
    epoch = time.time() - 978307200
    note = {
        "id": note_id, "title": "Your data, your tools", "body": "A synthetic local note. No account or model configured.",
        "createdAt": epoch, "updatedAt": epoch,
        "audio": {"duration": 4, "waveform": [0.1, 0.5, 0.9, 0.3, 0.6]},
        "markers": [{"id": str(uuid.uuid4()).upper(), "time": 1, "label": "Useful moment"}],
    }
    (folder / "note.json").write_text(json.dumps(note))
    shutil.copyfile(fixture, folder / "recording.m4a")
    original = hashlib.sha256(fixture.read_bytes()).hexdigest()
    launches = []
    for index in range(2):
        output = simctl("launch", "--terminate-running-process", udid, BUNDLE, capture=True)
        launches.append(output.strip())
        time.sleep(4)
        simctl("io", udid, "screenshot", evidence / f"cloud-notes-launch-{index + 1}.png")
        processes = simctl("spawn", udid, "launchctl", "list", capture=True)
        running = [line for line in processes.splitlines() if f"UIKitApplication:{BUNDLE}[" in line
                   and line.split()[0].isdigit()]
        if not running:
            raise RuntimeError("The app exited after launch; inspect the simulator screenshots and logs.")
        assert json.loads((folder / "note.json").read_text()) == note
        assert hashlib.sha256((folder / "recording.m4a").read_bytes()).hexdigest() == original
    summary = {"device": device["name"], "sdk": sdk, "udid": udid, "launches": launches,
               "savedAudioSHA256": original, "syntheticNoteID": note_id,
               "limitations": ["Screenshots need visual inspection.", "Microphone/background capture and native playback are not tested."]}
    (evidence / "cloud-ios-smoke.json").write_text(json.dumps(summary, indent=2))
    print("PASS: app launched twice; synthetic local note and original audio survived relaunch.")


if __name__ == "__main__":
    os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prepare-only", action="store_true", help="Start the simulator without installing the app.")
    main(prepare_only=parser.parse_args().prepare_only)
