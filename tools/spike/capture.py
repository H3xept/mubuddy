#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow>=10", "numpy>=1.26", "requests>=2.31"]
# ///
"""Save each distinct, settled screen of the phone into `data/<set>/images/`, for the label set of the spike.

The owner moves through the apps by hand while this runs. Type an app name and Return at any time: it applies to
the frames that follow. An empty line prints the counts.

    HIDPHONE_TOKEN=<token> uv run tools/spike/capture.py              # set "ours"
    HIDPHONE_TOKEN=<token> uv run tools/spike/capture.py --app Settings

Frame API: `docs/protocol.md` section 2. At start the script raises the capture quality with `POST /config`
and restores the owner's `maxEdge` and `quality` on exit, Ctrl-C included.

A screen is settled when no newer frame arrives for `--settle-ms`. A settled frame is saved only when it differs
from every frame already saved in the set: the status bar is ignored (clock, battery), and a change smaller than
`--min-change` of the screen (a blinking cursor, one typed letter) does not count.
"""

from __future__ import annotations

import argparse
import json
import os
import signal
import sys
import threading
import time
from collections import Counter
from dataclasses import dataclass
from datetime import datetime, timezone
from io import BytesIO
from pathlib import Path

import numpy as np
import requests
from PIL import Image

from spikelib import read_jsonl, set_dir

# Grid of the change test: the long side of a screen in cells. One cell is about 20 px of a 2556 px frame.
GRID = 128
# A cell counts as changed when its mean gray level moves by more than this (0 to 255).
CELL_DELTA = 16.0
# Share of the height at the top that the change test ignores: the status bar (clock, battery, signal).
STATUS_BAR = 0.065
# How often the script re-reads `/status` and the config: a new broadcast, or the app pushing its own config.
CHECK_S = 5.0
IDLE_WAIT_MS = 2000


@dataclass
class Frame:
    jpeg: bytes
    seq: int
    width: int
    height: int


class Unreachable(Exception):
    """No frame server answers: the broadcast does not run, the phone is locked, or the hotspot is gone."""


def signature(jpeg: bytes) -> np.ndarray:
    """Mean gray level per cell, status bar cut off. Two screens compare cell by cell."""
    image = Image.open(BytesIO(jpeg)).convert("L")
    w, h = image.size
    image = image.crop((0, round(h * STATUS_BAR), w, h))
    w, h = image.size
    scale = GRID / max(w, h)
    size = (max(1, round(w * scale)), max(1, round(h * scale)))
    return np.asarray(image.resize(size, Image.Resampling.BOX), dtype=np.float32)


def change(a: np.ndarray, b: np.ndarray) -> float:
    """Share of cells that changed between two signatures; 1.0 when the shapes differ (a rotation)."""
    if a.shape != b.shape:
        return 1.0
    return float(np.mean(np.abs(a - b) > CELL_DELTA))


class Api:
    def __init__(self, base: str, token: str):
        self.base = base.rstrip("/")
        self.session = requests.Session()
        self.session.headers["Authorization"] = f"Bearer {token}"

    def _call(self, method: str, path: str, *, timeout: float, **kw) -> requests.Response:
        try:
            r = self.session.request(method, self.base + path, timeout=(3.0, timeout), **kw)
        except (requests.ConnectionError, requests.Timeout) as e:
            raise Unreachable(str(e)) from None
        if r.status_code == 401:
            sys.exit(f"The frame server rejected the token (401). Check HIDPHONE_TOKEN or --token.")
        return r

    def status(self) -> dict:
        r = self._call("GET", "/status", timeout=5)
        r.raise_for_status()
        return r.json()

    def config(self, patch: dict) -> dict:
        """`POST /config`. An empty patch changes nothing and returns the current config."""
        r = self._call("POST", "/config", json=patch, timeout=5)
        if r.status_code != 200:
            raise RuntimeError(f"POST /config {patch} answered {r.status_code}: {r.text}")
        return r.json()

    def frame_after(self, seq: int, wait_ms: int) -> Frame | None:
        r = self._call("GET", f"/frame.jpg?after={seq}&wait={wait_ms}", timeout=wait_ms / 1000 + 10)
        if r.status_code == 204:
            return None
        r.raise_for_status()
        h = r.headers
        return Frame(r.content, int(h["X-Frame-Seq"]), int(h["X-Frame-Width"]), int(h["X-Frame-Height"]))


class Capture:
    def __init__(self, api: Api, out: Path, wanted: dict, settle_ms: int, min_change: float, app: str | None):
        self.api = api
        self.out = out
        self.images = out / "images"
        self.images.mkdir(parents=True, exist_ok=True)
        self.log = out / "frames.jsonl"
        self.wanted = wanted
        self.settle_ms = settle_ms
        self.min_change = min_change
        self.lock = threading.Lock()
        self.app = app
        self.saved: list[np.ndarray] = []
        self.per_app: Counter[str] = Counter()
        self.next_index = 1
        for r in read_jsonl(self.log):
            self.per_app[r.get("app") or "?"] += 1
            if app is None:
                self.app = r.get("app")  # A restart continues with the app of the last saved frame.
            self.next_index = max(self.next_index, int(Path(r["file"]).stem.split("-")[-1]) + 1)
            path = out / r["file"]
            if path.exists():
                self.saved.append(signature(path.read_bytes()))
        # The owner's maxEdge and quality, restored on exit. None until the server answered once.
        self.restore: dict | None = None
        # Frames up to this seq were scaled with the owner's config, not ours.
        self.raised_seq = 0
        self.max_edge_seen = 0
        self.last_seq = 0
        self.connected = False

    def set_app(self, name: str) -> None:
        with self.lock:
            self.app = name

    def counts(self) -> str:
        with self.lock:
            total = sum(self.per_app.values())
            apps = ", ".join(f"{k} {v}" for k, v in sorted(self.per_app.items()))
            return f"{total} frames ({apps or 'none yet'}); app now: {self.app or 'not set'}"

    def check(self) -> None:
        """Detects a new broadcast (seq went back), and puts our config back if the app replaced it."""
        status = self.api.status()
        if status["seq"] < self.last_seq:
            print("A new broadcast started; following its frames.", flush=True)
            self.last_seq = 0
            self.max_edge_seen = 0
        current = self.api.config({})
        mine = {k: current[k] for k in self.wanted}
        if mine != self.wanted:
            self.restore = mine
            self.api.config(self.wanted)
            self.raised_seq = self.api.status()["seq"]
            print(
                f"Capture config raised to {self.wanted} (was {mine}). The screen on display is saved after its next change.",
                flush=True,
            )

    def consider(self, frame: Frame) -> None:
        """A settled frame: save it unless it was scaled with the old config or matches a saved one."""
        if frame.seq <= self.raised_seq or max(frame.width, frame.height) < self.max_edge_seen:
            return
        sig = signature(frame.jpeg)
        nearest = min((change(sig, s) for s in self.saved), default=1.0)
        if nearest < self.min_change:
            return
        with self.lock:
            app = self.app
            name = f"frame-{self.next_index:04d}.jpg"
            self.next_index += 1
            (self.images / name).write_bytes(frame.jpeg)
            record = {
                "file": f"images/{name}",
                "seq": frame.seq,
                "time": datetime.now(timezone.utc).isoformat(timespec="milliseconds"),
                "width": frame.width,
                "height": frame.height,
                "app": app,
            }
            with open(self.log, "a") as f:
                f.write(json.dumps(record, ensure_ascii=False) + "\n")
            self.saved.append(sig)
            self.per_app[app or "?"] += 1
        print(f"saved {name} seq {frame.seq} {frame.width}x{frame.height} change {nearest:.1%} | {self.counts()}", flush=True)

    def run(self) -> None:
        pending: Frame | None = None
        next_check = 0.0
        while True:
            try:
                if time.monotonic() >= next_check:
                    self.check()
                    next_check = time.monotonic() + CHECK_S
                    if not self.connected:
                        self.connected = True
                        print(f"Connected to {self.api.base}. {self.counts()}", flush=True)
                frame = self.api.frame_after(self.last_seq, self.settle_ms if pending else IDLE_WAIT_MS)
            except Unreachable:
                if self.connected or next_check == 0.0:
                    print(
                        f"No frame server at {self.api.base}: the broadcast is not running, the phone is locked, "
                        "or the Mac left the hotspot. Waiting; start the broadcast again to continue.",
                        flush=True,
                    )
                self.connected = False
                next_check = -1.0  # Re-check (new broadcast, config) on the first answer.
                # A refused connection usually means a new broadcast later, whose seq starts again at 1.
                pending = None
                self.last_seq = self.raised_seq = self.max_edge_seen = 0
                time.sleep(1.0)
                continue
            if frame is None:
                if pending:
                    self.consider(pending)
                    pending = None
                continue
            if frame.seq > self.raised_seq:
                self.max_edge_seen = max(self.max_edge_seen, max(frame.width, frame.height))
            self.last_seq = frame.seq
            pending = frame

    def restore_config(self) -> None:
        if self.restore is None:
            return
        try:
            self.api.config(self.restore)
            print(f"Capture config restored to {self.restore}.", flush=True)
        except Unreachable:
            print("Could not restore the capture config: no frame server. A new broadcast starts with the app's config.")


def read_apps(capture: Capture) -> None:
    for line in sys.stdin:
        name = line.strip()
        if name:
            capture.set_app(name)
        print(capture.counts(), flush=True)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--set", default="ours", help="set name: data/<set>/ (default ours)")
    ap.add_argument("--base", default="http://172.20.10.1:8765", help="frame API base URL")
    ap.add_argument("--token", default=os.environ.get("HIDPHONE_TOKEN"), help="frame API token (default $HIDPHONE_TOKEN)")
    ap.add_argument("--app", help="app name of the first frames (default: the app of the last saved frame)")
    ap.add_argument("--settle-ms", type=int, default=300, help="quiet time that makes a screen settled")
    ap.add_argument("--min-change", type=float, default=0.005, help="share of cells that must change (default 0.005)")
    ap.add_argument("--max-edge", type=int, default=2560)
    ap.add_argument("--quality", type=float, default=0.9)
    args = ap.parse_args()
    if not args.token:
        ap.error("no token: set HIDPHONE_TOKEN or pass --token")

    # SIGTERM ends the run like Ctrl-C, so that the config is restored either way.
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    capture = Capture(
        Api(args.base, args.token),
        set_dir(args.set),
        {"maxEdge": args.max_edge, "quality": args.quality},
        args.settle_ms,
        args.min_change,
        args.app,
    )
    print(f"Saving into {capture.out}. Type an app name and Return to label the next frames. Ctrl-C ends.", flush=True)
    threading.Thread(target=read_apps, args=(capture,), daemon=True).start()
    try:
        capture.run()
    except KeyboardInterrupt:
        pass
    finally:
        capture.restore_config()
        print(capture.counts())


if __name__ == "__main__":
    main()
