#!/usr/bin/env python3
"""Capture native iPhone screens, selecting instrumented sample states through launch environment."""
import json
import os
from pathlib import Path
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build/ux"
APP = ROOT / "build/ios-sim/Build/Products/Debug-iphonesimulator/HIDPhone.app"
BUNDLE = "com.leonardocascianelli.hidphone"
SCREENS = [
    ("notes-empty", "Notes — first launch"),
    ("notes", "Notes — local library"),
    ("search", "Search notes and transcripts"),
    ("write", "Write a new note"),
    ("recording", "Recorder — active sample state"),
    ("paused", "Recorder — paused sample state"),
    ("minimized", "Minimized recorder"),
    ("note", "Recording playback and notes"),
    ("transcript", "Transcript and marked moments"),
    ("exports", "Share and complete note export"),
    ("edit-note", "Edit notes and transcript"),
    ("clip", "Choose and save an audio clip"),
    ("send-note", "Send to your selected connection"),
    ("share-note", "Native audio share sheet"),
    ("data", "Your data — backup and restore"),
    ("backup", "Library backup ready to share"),
    ("restore", "Restore — native Files picker"),
    ("trash", "Recently Deleted"),
    ("delete-note", "Move a note to Recently Deleted"),
    ("connections-empty", "Connections — first launch"),
    ("connections", "Your connections"),
    ("connection-webhook", "Local service / webhook setup"),
    ("connection-shortcut", "Shortcut setup"),
    ("agent", "Agent — setup requirements"),
    ("agent-complete", "Agent — sample completed run"),
    ("agent-step", "Inspect a sample agent step"),
    ("past-runs", "Past Runs — sample history"),
    ("run-report", "Sample run report and export"),
    ("status", "Screen and board status"),
    ("snapshot", "Snapshot — broadcast required"),
    ("aim", "Aim test — board and broadcast required"),
    ("settings", "Settings — control methods and models"),
    ("settings-capture", "Settings — alerts, capture and network"),
    ("model-chat", "Configure your model endpoint"),
    ("model-local", "Configure a local model server"),
    ("model-picker", "Choose a model — sample server list"),
]


def simctl(*args, capture=False, timeout=180, env=None):
    print("simctl " + " ".join(map(str, args)), flush=True)
    return subprocess.run(["xcrun", "simctl", *map(str, args)], check=True, text=True,
                          stdout=subprocess.PIPE if capture else None, timeout=timeout, env=env).stdout


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    inventory = json.loads(simctl("list", "devices", "available", "--json", capture=True))
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True).strip()
    major = sdk.split(".")[0]
    candidates = [d for runtime, devices in inventory["devices"].items() if f".iOS-{major}-" in runtime
                  for d in devices if d.get("isAvailable") and d["name"].startswith("iPhone")]
    device = next((d for d in candidates if d["name"] == "iPhone 17 Pro"), candidates[0])
    udid = device["udid"]
    if device["state"] != "Booted":
        simctl("boot", udid)
    simctl("bootstatus", udid, "-b", timeout=360)
    time.sleep(30)
    try:
        simctl("install", udid, APP, timeout=360)
    except subprocess.TimeoutExpired:
        simctl("shutdown", udid, timeout=60)
        simctl("boot", udid, timeout=60)
        simctl("bootstatus", udid, "-b", timeout=240)
        simctl("install", udid, APP, timeout=240)
    simctl("status_bar", udid, "override", "--time", "9:41", "--dataNetwork", "wifi",
           "--wifiMode", "active", "--wifiBars", "3", "--batteryState", "charged", "--batteryLevel", "100")
    simctl("ui", udid, "appearance", "light")
    container = Path(simctl("get_app_container", udid, BUNDLE, "data", capture=True).strip())
    marker = container / "Library/Application Support/UXCaptureReady.json"
    selected = set(filter(None, os.environ.get("UX_CAPTURE_ONLY", "").split(",")))
    manifest = {"device": device["name"], "sdk": sdk, "source": "fbe00535120f5f8d80842c5ee02b449e865689e0",
                "description": "Native production SwiftUI views, rendered in an isolated simulator with synthetic data and staged screen state.",
                "limits": "Recorder activity, model lists, and agent outcomes are sample states. No real microphone, model call, board, or iPhone was exercised.",
                "screens": [], "errors": []}
    for index, (screen, title) in enumerate(SCREENS, 1):
        if selected and screen not in selected:
            continue
        try:
            marker.unlink(missing_ok=True)
            env = os.environ | {"SIMCTL_CHILD_UX_CAPTURE_SCREEN": screen}
            simctl("launch", "--terminate-running-process", udid, BUNDLE, env=env, timeout=90)
            deadline = time.monotonic() + 120
            while time.monotonic() < deadline:
                if marker.exists():
                    status = json.loads(marker.read_text())
                    if status["screen"] == screen:
                        assert status["status"] == "ready", status
                        break
                time.sleep(0.5)
            else:
                raise RuntimeError(f"The app did not prepare {screen} in time.")
            time.sleep(25 if screen == "run-report" else (12 if screen == "share-note" else 4))
            filename = f"{index:02d}-{screen}.png"
            simctl("io", udid, "screenshot", OUT / filename, timeout=60)
            processes = simctl("spawn", udid, "launchctl", "list", capture=True)
            assert any(f"UIKitApplication:{BUNDLE}[" in line and line.split()[0].isdigit()
                       for line in processes.splitlines()), f"App exited on {screen}"
            manifest["screens"].append({"file": filename, "title": title, "state": screen})
        except Exception as error:
            print(f"FAIL: {screen}: {error}", flush=True)
            manifest["errors"].append({"state": screen, "error": str(error)})
        (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2))
    if manifest["errors"]:
        raise SystemExit("One or more screens did not finish; inspect the retained manifest.")
    print(f"PASS: captured {len(manifest['screens'])} ready native screens.", flush=True)


if __name__ == "__main__":
    main()
