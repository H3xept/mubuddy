#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow>=10", "numpy>=1.26", "requests>=2.31"]
# ///
"""A fake frame server for testing `capture.py` without the phone, and the test that uses it.

The fake follows `docs/protocol.md` section 2 for the routes that `capture.py` calls: `/status`, `/frame.jpg`
(plain and long poll), `POST /config`, the bearer token, `404` and `401`. It draws synthetic screens: a list
that scrolls, a search field with a cursor, a status bar clock, a dark page.

    uv run tools/spike/fake_frames.py           # run the capture test (about 40 s)
    uv run tools/spike/fake_frames.py --serve   # serve a changing fake screen on 127.0.0.1:8765, token "test"
"""

from __future__ import annotations

import argparse
import json
import os
import signal
import subprocess
import sys
import shutil
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
TOKEN = "test"
NATIVE = (1000, 2000)
# The test writes into data/<SET>/ and empties it first.
SET = "capture-test"


def screen(offset: int = 0, cursor: bool = False, clock: str = "9:41", dark: bool = False, page: str = "list") -> Image.Image:
    """A synthetic phone screen at NATIVE size."""
    w, h = NATIVE
    bg, fg, line = ((20, 20, 24), (235, 235, 240), (70, 70, 80)) if dark else ((242, 242, 247), (10, 10, 12), (200, 200, 205))
    img = Image.new("RGB", NATIVE, bg)
    d = ImageDraw.Draw(img)
    font = ImageFont.load_default(size=44)
    d.text((60, 40), clock, fill=fg, font=font)
    d.rectangle((820, 50, 920, 90), outline=fg, width=4)
    # Search field; the cursor is a 4 px bar inside it.
    d.rounded_rectangle((40, 150, w - 40, 230), radius=20, fill=line)
    d.text((80, 168), "Search", fill=fg, font=font)
    if cursor:
        d.rectangle((260, 162, 263, 218), fill=(0, 122, 255))
    top = 260
    if page == "list":
        for i in range(40):
            y = top + i * 130 - offset
            if y + 130 < top or y > h:
                continue
            d.rounded_rectangle((60, y + 25, 140, y + 105), radius=18, fill=(52 + i * 37 % 200, 120, 255 - i * 23 % 200))
            d.text((180, y + 40), f"Row {i} setting", fill=fg, font=font)
            d.line((180, y + 129, w, y + 129), fill=line, width=3)
        d.rectangle((0, 0, w, top - 1), outline=None)
    else:
        for i in range(24):
            x, y = 60 + (i % 4) * 230, top + 40 + (i // 4) * 260
            d.rounded_rectangle((x, y, x + 180, y + 180), radius=40, fill=(255 - i * 9, 80 + i * 6, 40 + i * 8))
            d.text((x + 10, y + 190), f"App {i}", fill=fg, font=font)
    # Content scrolls under the status bar and the search field: repaint them.
    if page == "list" and offset:
        d.rectangle((0, 0, w, top - 1), fill=bg)
        d.text((60, 40), clock, fill=fg, font=font)
        d.rectangle((820, 50, 920, 90), outline=fg, width=4)
        d.rounded_rectangle((40, 150, w - 40, 230), radius=20, fill=line)
        d.text((80, 168), "Search", fill=fg, font=font)
        if cursor:
            d.rectangle((260, 162, 263, 218), fill=(0, 122, 255))
    return img


class FakeFrameServer:
    """One broadcast: seq starts at 1, config starts at the given values. `stop()` refuses new connections."""

    def __init__(self, port: int, max_edge: int = 640, quality: float = 0.7):
        self.port = port
        self.config = {"fpsCap": 5.0, "maxEdge": max_edge, "quality": quality, "lan": True}
        self.config_posts: list[dict] = []
        self.seq = 0
        self.frame: tuple[bytes, int, int] | None = None
        self.cond = threading.Condition()
        self.stopped = False
        self.httpd: ThreadingHTTPServer | None = None

    def publish(self, image: Image.Image) -> int:
        """Scales and encodes with the config of this moment, as the extension does per frame."""
        with self.cond:
            edge, quality = self.config["maxEdge"], self.config["quality"]
        scale = min(1.0, edge / max(image.size))
        size = (round(image.width * scale) & ~1, round(image.height * scale) & ~1)
        buf = BytesIO()
        image.resize(size, Image.Resampling.LANCZOS).save(buf, "JPEG", quality=round(quality * 100))
        with self.cond:
            self.seq += 1
            self.frame = (buf.getvalue(), *size)
            self.cond.notify_all()
            return self.seq

    def start(self) -> None:
        fake = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def reply(self, code: int, body: bytes = b"", ctype: str = "application/json", headers: dict | None = None):
                self.send_response(code)
                for k, v in (headers or {}).items():
                    self.send_header(k, str(v))
                if body:
                    self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)

            def error(self, code: int, message: str, headers: dict | None = None):
                self.reply(code, json.dumps({"error": message}).encode(), headers=headers)

            def route(self, method: str) -> bool:
                path = urlparse(self.path).path
                allowed = {"/status": "GET", "/frame.jpg": "GET", "/config": "POST"}
                if path not in allowed:
                    self.error(404, "not found")
                    return False
                if allowed[path] != method:
                    self.error(405, "method not allowed", {"Allow": allowed[path]})
                    return False
                if self.headers.get("Authorization") != f"Bearer {TOKEN}":
                    self.error(401, "unauthorized", {"WWW-Authenticate": "Bearer"})
                    return False
                return True

            def do_GET(self):
                if not self.route("GET"):
                    return
                url = urlparse(self.path)
                if url.path == "/status":
                    with fake.cond:
                        f = fake.frame
                        body = {"live": f is not None, "seq": fake.seq, "ageMs": 0, "width": f[1] if f else 0,
                                "height": f[2] if f else 0, "orientation": "up", "fpsIn": 0, "fpsOut": 0,
                                "clients": 0, "lan": fake.config["lan"]}
                    self.reply(200, json.dumps(body).encode())
                    return
                q = {k: v[0] for k, v in parse_qs(url.query).items()}
                with fake.cond:
                    if "after" in q or "wait" in q:
                        after, wait = int(q.get("after", 0)), int(q.get("wait", 0))
                        if not 0 <= wait <= 30000:
                            self.error(400, "wait must be 0 to 30000")
                            return
                        fake.cond.wait_for(lambda: fake.seq > after or fake.stopped, wait / 1000)
                        if fake.stopped:
                            self.close_connection = True  # The real server cancels waiting polls at stop.
                            return
                        if fake.seq <= after:
                            self.reply(204)
                            return
                    if fake.frame is None:
                        self.error(503, "no frame yet")
                        return
                    jpeg, w, h = fake.frame
                    seq = fake.seq
                self.reply(200, jpeg, "image/jpeg",
                           {"X-Frame-Seq": seq, "X-Frame-Age-Ms": 0, "X-Frame-Width": w, "X-Frame-Height": h,
                            "X-Frame-Orientation": "up"})

            def do_POST(self):
                if not self.route("POST"):
                    return
                patch = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
                bad = set(patch) - set(fake.config)
                if bad:
                    self.error(400, f"unknown field {bad.pop()}")
                    return
                if "maxEdge" in patch and not 320 <= patch["maxEdge"] <= 2560:
                    self.error(400, "maxEdge must be between 320 and 2560")
                    return
                if "quality" in patch and not 0.1 <= patch["quality"] <= 1.0:
                    self.error(400, "quality must be between 0.1 and 1.0")
                    return
                with fake.cond:
                    fake.config_posts.append(patch)
                    fake.config.update(patch)
                    body = json.dumps(fake.config).encode()
                self.reply(200, body)

        self.httpd = ThreadingHTTPServer(("127.0.0.1", self.port), Handler)
        self.httpd.daemon_threads = True
        # A client that exits in the middle of a reply (Ctrl-C) is expected here; its traceback is noise.
        self.httpd.handle_error = lambda request, address: None
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def stop(self) -> None:
        with self.cond:
            self.stopped = True
            self.cond.notify_all()
        assert self.httpd
        self.httpd.shutdown()
        self.httpd.server_close()


class Run:
    """`capture.py` as a child process, with its output collected in the background."""

    def __init__(self, port: int, set_name: str):
        env = {**os.environ, "HIDPHONE_TOKEN": TOKEN, "PYTHONUNBUFFERED": "1"}
        self.proc = subprocess.Popen(
            ["uv", "run", "-q", str(HERE / "capture.py"), "--base", f"http://127.0.0.1:{port}", "--set", set_name],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env,
        )
        self.lines: list[str] = []
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        assert self.proc.stdout
        for line in self.proc.stdout:
            self.lines.append(line.rstrip())
            print("    capture |", line.rstrip())

    def say(self, text: str):
        assert self.proc.stdin
        self.proc.stdin.write(text + "\n")
        self.proc.stdin.flush()

    def wait_for(self, needle: str, timeout: float, start: int = 0) -> None:
        """Waits for `needle` in the output lines from index `start` on."""
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if any(needle in line for line in self.lines[start:]):
                return
            time.sleep(0.05)
        raise AssertionError(f"capture never printed {needle!r}")

    def end(self, sig: int) -> int:
        self.proc.send_signal(sig)
        return self.proc.wait(timeout=15)


def frames(out: Path) -> list[dict]:
    path = out / "frames.jsonl"
    return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []


def check(name: str, ok: bool, detail: str = "") -> None:
    print(f"{'PASS' if ok else 'FAIL'} {name}{': ' + detail if detail else ''}", flush=True)
    if not ok:
        raise SystemExit(1)


def test() -> None:
    port = 18765
    out = HERE / "data" / SET
    shutil.rmtree(out, ignore_errors=True)
    print(f"data in {out}")

    # 1. No server yet: a clear message, and the process keeps waiting.
    run = Run(port, SET)
    run.wait_for("No frame server", 20)
    time.sleep(1.5)
    check("connection refused: message printed, still running", run.proc.poll() is None)

    # 2. The broadcast starts with a low capture config; the first frame is scaled with it.
    fake = FakeFrameServer(port, max_edge=640, quality=0.7)
    fake.start()
    fake.publish(screen(offset=0))
    run.wait_for("Capture config raised", 15)
    check("config raised", fake.config["maxEdge"] == 2560 and fake.config["quality"] == 0.9, str(fake.config_posts))
    check("config read before the change with an empty POST", fake.config_posts[0] == {}, str(fake.config_posts))
    run.say("Settings")
    time.sleep(1.0)
    check("frame scaled with the old config is not saved", frames(out) == [])

    # 3. Settle wait: five different frames 200 ms apart, then quiet. Only the last one is saved.
    burst = [fake.publish(screen(offset=40 * (i + 1))) for i in range(5) if time.sleep(0.2) is None]
    time.sleep(1.2)
    saved = frames(out)
    check("settle: one file for a burst", len(saved) == 1, str(saved))
    check("settle: the file is the last frame of the burst", saved[0]["seq"] == burst[-1], f"{saved[0]['seq']} vs {burst}")
    check("saved at the raised size", (saved[0]["width"], saved[0]["height"]) == NATIVE, str(saved[0]))
    check("app name from the terminal", saved[0]["app"] == "Settings")

    # 4. A blinking cursor and a clock tick, each settled, save nothing.
    for i in range(4):
        fake.publish(screen(offset=200, cursor=i % 2 == 0))
        time.sleep(0.6)
    fake.publish(screen(offset=200, clock="9:42"))
    time.sleep(0.8)
    check("cursor blink and clock tick: no new file", len(frames(out)) == 1, str(frames(out)))

    # 5. A scroll is saved; going back to a saved screen is not.
    fake.publish(screen(offset=600))
    time.sleep(0.8)
    fake.publish(screen(offset=200, clock="9:43"))
    time.sleep(0.8)
    check("scroll saved, return to a saved screen not saved", len(frames(out)) == 2, str(frames(out)))

    # 6. A new app, dark mode.
    run.say("Photos")
    time.sleep(0.3)
    fake.publish(screen(page="grid", dark=True))
    time.sleep(0.8)
    saved = frames(out)
    check("new page saved with the new app name", len(saved) == 3 and saved[2]["app"] == "Photos", str(saved))

    # 7. Phone lock: the server goes away. The capture says so and keeps waiting.
    n = len(run.lines)
    fake.stop()
    run.wait_for("No frame server", 10, start=n)
    time.sleep(2)
    check("server gone: message printed, still running", run.proc.poll() is None)

    # 8. A new broadcast: seq starts again at 1, config back at the defaults.
    fake = FakeFrameServer(port, max_edge=640, quality=0.7)
    fake.start()
    fake.publish(screen(page="grid"))
    deadline = time.monotonic() + 15
    while fake.config["maxEdge"] != 2560 and time.monotonic() < deadline:
        time.sleep(0.1)
    check("new broadcast: config raised again", fake.config["maxEdge"] == 2560)
    time.sleep(0.3)
    seq = fake.publish(screen(offset=1200))
    time.sleep(1.0)
    saved = frames(out)
    check("new broadcast: low seq frame saved", len(saved) == 4 and saved[3]["seq"] == seq, str(saved))

    # 9. The app pushes its own config: the capture takes ours back, and remembers the app's for the restore.
    with fake.cond:
        fake.config.update({"maxEdge": 1280, "quality": 0.7})
    deadline = time.monotonic() + 8
    while fake.config["maxEdge"] != 2560 and time.monotonic() < deadline:
        time.sleep(0.1)
    check("config replaced by the app is raised again", fake.config["maxEdge"] == 2560)

    # 10. Ctrl-C restores the owner's config and touches nothing else.
    code = run.end(signal.SIGINT)
    check("Ctrl-C: exit", code == 0, f"exit {code}")
    check("Ctrl-C: config restored", fake.config == {"fpsCap": 5.0, "maxEdge": 1280, "quality": 0.7, "lan": True},
          str(fake.config))
    check("restore sends only maxEdge and quality", fake.config_posts[-1] == {"maxEdge": 1280, "quality": 0.7})

    # 11. A second run continues the numbering, skips screens it already saved, and SIGTERM also restores.
    run = Run(port, SET)
    run.wait_for("Capture config raised", 15)
    time.sleep(0.3)
    fake.publish(screen(page="grid", dark=True))  # Saved in step 6.
    time.sleep(0.8)
    fake.publish(screen(offset=2000))
    time.sleep(0.8)
    saved = frames(out)
    check("second run: saved screen skipped, new one saved", len(saved) == 5, str(saved))
    check("second run: numbering continues", saved[4]["file"] == "images/frame-0005.jpg", saved[4]["file"])
    run.end(signal.SIGTERM)
    check("SIGTERM: config restored", fake.config["maxEdge"] == 1280 and fake.config["quality"] == 0.7, str(fake.config))
    fake.stop()
    files = sorted(p.name for p in (out / "images").iterdir())
    check("files on disk match frames.jsonl", files == [Path(r["file"]).name for r in saved], str(files))
    print("all capture checks passed")


def serve() -> None:
    """Serves a list that scrolls a little every 3 s, for trying `capture.py` by hand."""
    fake = FakeFrameServer(8765, max_edge=1280)
    fake.start()
    print("fake frame server on http://127.0.0.1:8765, token", TOKEN)
    offset = 0
    while True:
        fake.publish(screen(offset=offset))
        offset = (offset + 400) % 3000
        time.sleep(3)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--serve", action="store_true", help="serve fake frames instead of running the test")
    if ap.parse_args().serve:
        serve()
    else:
        test()
