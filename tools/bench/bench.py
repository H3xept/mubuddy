#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pyserial>=3.5"]
# ///
"""Bench test for the HIDPhone board: does the board move, tap, drag, and type on the iPhone?

The Mac drives the board over USB serial. The iPhone opens a page from this
script in Safari; the page reports every touch back. The script compares
where the board aimed with where the touch landed.

    uv run tools/bench/bench.py              # full test
    uv run tools/bench/bench.py --drags 200  # repeat the drag, log the page events of each run
    uv run tools/bench/bench.py --watchdog   # 60 s longpress; on the hang drill build, the restart
    uv run tools/bench/bench.py --repl       # type board commands by hand
"""

from __future__ import annotations

import argparse
import glob
import json
import queue
import socket
import sys
import threading
import time
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import serial

ABS_MAX = 32767
PAGE = Path(__file__).with_name("touchpad.html").read_bytes()
LOG_DIR = Path(__file__).resolve().parents[2] / "build" / "bench"
# WATCHDOG_TIMEOUT_MS in firmware/src/watchdog.h.
WATCHDOG_S = 8.0


# --- board -----------------------------------------------------------------


class BoardError(Exception):
    pass


class Board:
    """Line protocol over USB serial: send '<id> verb args', read '<id> ok|err ...'."""

    def __init__(self, port: str):
        self.port = port
        self.ser = serial.Serial(port, 115200, timeout=0.2)
        self.next_id = 1
        self.buf = b""

    def _lines(self, deadline: float):
        while time.monotonic() < deadline:
            chunk = self.ser.read(256)
            if chunk:
                self.buf += chunk
            while b"\n" in self.buf:
                line, self.buf = self.buf.split(b"\n", 1)
                yield line.decode(errors="replace").strip()

    def send(self, command: str, timeout: float = 15.0) -> str:
        """Runs one command. Returns the detail after 'ok'; raises BoardError on 'err'."""
        cid = self.next_id
        self.next_id += 1
        self.ser.write(f"{cid} {command}\n".encode())
        prefix = f"{cid} "
        for line in self._lines(time.monotonic() + timeout):
            if line.startswith("log "):
                print(f"  [board] {line[4:]}")
            elif line.startswith(prefix):
                status, _, detail = line[len(prefix):].partition(" ")
                if status == "ok":
                    return detail
                raise BoardError(f"{command}: {detail}")
            elif line:
                print(f"  [board?] {line}")
        raise BoardError(f"{command}: no reply in {timeout:.0f} s")

    def drain_logs(self) -> None:
        for line in self._lines(time.monotonic() + 0.3):
            if line:
                print(f"  [board] {line.removeprefix('log ')}")

    def info(self) -> dict[str, str]:
        return dict(kv.split("=", 1) for kv in self.send("info").split())

    def reconnect(self, timeout: float) -> None:
        """Reopens the port after the board restarted. The port name stays the same."""
        self.ser.close()
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if Path(self.port).exists():
                try:
                    self.ser = serial.Serial(self.port, 115200, timeout=0.2)
                    self.buf = b""
                    self.send("ping", timeout=1)
                    return
                except (serial.SerialException, BoardError):
                    self.ser.close()  # The firmware does not read the port yet.
            time.sleep(0.5)
        raise BoardError(f"no answer on {self.port} within {timeout:.0f} s of the restart")


def find_port() -> str:
    ports = sorted(glob.glob("/dev/cu.usbmodem*"))
    if not ports:
        sys.exit("No /dev/cu.usbmodem* port. Plug in the board (running the app, not the bootloader).")
    if len(ports) > 1:
        print(f"Several ports: {', '.join(ports)}. Using {ports[0]}; pass --port to choose.")
    return ports[0]


# --- page server -----------------------------------------------------------


class Page:
    """State shared with the iPhone page: touch events in, status and commands out."""

    def __init__(self):
        self.events: queue.Queue[dict] = queue.Queue()
        self.cond = threading.Condition()
        self.state = {"v": 1, "status": "connected", "text": "hide"}
        self.hello: dict | None = None

    def show(self, status: str, text: str | None = None) -> None:
        with self.cond:
            self.state = {"v": self.state["v"] + 1, "status": status,
                          "text": text or self.state["text"]}
            self.cond.notify_all()

    def wait_state(self, v: int) -> dict:
        with self.cond:
            self.cond.wait_for(lambda: self.state["v"] != v, timeout=20)
            return dict(self.state)

    def clear(self) -> None:
        while not self.events.empty():
            self.events.get_nowait()

    def collect(self, seconds: float) -> list[dict]:
        """All events that arrive in the next `seconds`."""
        out, end = [], time.monotonic() + seconds
        while (left := end - time.monotonic()) > 0:
            try:
                out.append(self.events.get(timeout=left))
            except queue.Empty:
                break
        return out


def serve(page: Page, port: int) -> ThreadingHTTPServer:
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _send(self, body: bytes, ctype: str) -> None:
            self.send_response(200)
            self.send_header("content-type", ctype)
            self.send_header("cache-control", "no-store")
            self.send_header("content-length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            url = urlparse(self.path)
            if url.path == "/":
                self._send(PAGE, "text/html; charset=utf-8")
            elif url.path == "/poll":
                v = int(parse_qs(url.query).get("v", ["0"])[0])
                self._send(json.dumps(page.wait_state(v)).encode(), "application/json")
            else:
                self.send_error(404)

        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["content-length"])))
            body["rx"] = time.monotonic()
            if body.get("e") == "hello":
                page.hello = body
            else:
                page.events.put(body)
            self._send(b"{}", "application/json")

    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def lan_ip() -> str:
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("10.255.255.255", 1))  # no packet is sent; this picks the LAN interface
        return s.getsockname()[0]


# --- test ------------------------------------------------------------------


@dataclass
class Fit:
    """page_px = a * hid + b, per axis."""

    ax: float
    bx: float
    ay: float
    by: float

    def page(self, hx: float, hy: float) -> tuple[float, float]:
        return self.ax * hx + self.bx, self.ay * hy + self.by

    def hid(self, px: float, py: float) -> tuple[int, int]:
        return round((px - self.bx) / self.ax), round((py - self.by) / self.ay)


class Results:
    def __init__(self):
        self.rows: list[tuple[str, bool, str]] = []

    def add(self, name: str, ok: bool, detail: str) -> None:
        self.rows.append((name, ok, detail))
        print(f"  {'PASS' if ok else 'FAIL'}  {name}: {detail}")

    def report(self) -> int:
        print("\nSummary")
        for name, ok, detail in self.rows:
            print(f"  {'PASS' if ok else 'FAIL'}  {name:<14} {detail}")
        failed = sum(not ok for _, ok, _ in self.rows)
        print(f"\n{len(self.rows) - failed}/{len(self.rows)} passed")
        return 1 if failed else 0


def h(fx: float, fy: float) -> tuple[int, int]:
    return round(fx * ABS_MAX), round(fy * ABS_MAX)


def downs_ups(events: list[dict]) -> tuple[list[dict], list[dict], list[dict]]:
    pick = lambda name: [e for e in events if e["e"] == name]
    return pick("down"), pick("up"), pick("cancel")


def tap_and_catch(board: Board, page: Page, hx: int, hy: int) -> dict | None:
    """Taps (hx, hy) and returns the page's 'down' event, or None if the tap missed the page."""
    page.clear()
    board.send(f"tap {hx} {hy}")
    downs, _, _ = downs_ups(page.collect(0.6))
    return downs[0] if downs else None


def calibrate(board: Board, page: Page) -> tuple[Fit, float] | None:
    """Taps two known points and fits HID units to page px. Returns the fit and the viewport height."""
    (h1, h2) = points = [h(0.25, 0.35), h(0.75, 0.75)]
    got = [tap_and_catch(board, page, *p) for p in points]
    if None in got:
        return None
    g1, g2 = got
    ax = (g2["x"] - g1["x"]) / (h2[0] - h1[0])
    ay = (g2["y"] - g1["y"]) / (h2[1] - h1[1])
    return Fit(ax=ax, bx=g1["x"] - h1[0] * ax, ay=ay, by=g1["y"] - h1[1] * ay), g2["vh"]


def dist(event: dict, x: float, y: float) -> float:
    return ((event["x"] - x) ** 2 + (event["y"] - y) ** 2) ** 0.5


def wait_until(what: str, check, poll: float = 1.0) -> None:
    print(f"Waiting: {what}")
    while not check():
        time.sleep(poll)


DRAG_START, DRAG_END, DRAG_MS = h(0.2, 0.4), h(0.8, 0.7), 400
# Safari can resize its toolbars, which moves the page origin: the drag runs recalibrate this often.
RECALIBRATE_EVERY = 25


def drag_once(board: Board, page: Page, fit: Fit) -> dict:
    """Runs the bench drag. Returns its page events in page order, and where the press and the lift landed."""
    page.clear()
    board.send(f"drag {DRAG_START[0]} {DRAG_START[1]} {DRAG_END[0]} {DRAG_END[1]} {DRAG_MS}")
    events = sorted(page.collect(1.0), key=lambda e: e["seq"])
    downs, ups, cancels = downs_ups(events)
    run = {"downs": len(downs), "ups": len(ups), "cancels": len(cancels),
           "moves": sum(e["e"] == "move" for e in events), "events": events}
    (sx, sy), (ex, ey) = fit.page(*DRAG_START), fit.page(*DRAG_END)
    if downs:
        run["press_px"] = dist(downs[0], sx, sy)
        # The press's distance from the start, measured along the path: a late press lands a glide step on.
        run["press_along_px"] = (((downs[0]["x"] - sx) * (ex - sx) + (downs[0]["y"] - sy) * (ey - sy))
                                 / ((ex - sx) ** 2 + (ey - sy) ** 2) ** 0.5)
    if ups:
        run["lift_px"] = dist(ups[-1], ex, ey)
    return run


def describe_drag(run: dict) -> str:
    text = f"{run['downs']} down, {run['ups']} up, {run['cancels']} cancel, {run['moves']} moves"
    if "press_px" in run:
        text += f", press {run['press_px']:.1f} px from target ({run['press_along_px']:.1f} px along the path)"
    if "lift_px" in run:
        text += f", lift {run['lift_px']:.1f} px from target"
    return text


def print_events(events: list[dict]) -> None:
    t0 = events[0]["t"] if events else 0
    for e in events:
        print(f"        {e['e']:<6} pointer {e.get('id')}  {e['t'] - t0:6.0f} ms  ({e['x']:.1f}, {e['y']:.1f})")


def prepare(board: Board, page: Page, url: str, res: Results) -> tuple[dict, dict]:
    """Checks 1 to 3: the board answers, the phone is paired, the page is loaded. Returns `info` and the page's hello."""
    print("\n1. Board")
    info = board.info()
    print(f"  {info}")
    res.add("board", True, f"fw {info['fw']}, pointer {info['ptr']}")

    print("\n2. Pairing")
    if info["ready"] != "1":
        print("  On the iPhone: Settings > Accessibility > Touch > AssistiveTouch: turn it on,")
        print("  then AssistiveTouch > Devices > Bluetooth Devices > 'HIDPhone Board' > Pair.")
    wait_until("board paired and the iPhone subscribed to the mouse report",
               lambda: board.info()["ready"] == "1")
    res.add("pairing", True, f"bonds {board.info()['bonds']}")

    print("\n3. Page")
    if page.hello is None:
        print(f"  On the iPhone, open Safari at {url}")
        print("  (Tip: Share > Add to Home Screen, then open it from there for a full-screen page.)")
    wait_until("page loaded", lambda: page.hello is not None)
    hello = page.hello
    print(f"  screen {hello['sw']}x{hello['sh']} pt, page {hello['vw']}x{hello['vh']} px, "
          f"standalone={hello['standalone']}")
    return info, hello


def run_test(board: Board, page: Page, url: str, tolerance: float) -> int:
    res = Results()
    info, hello = prepare(board, page, url, res)

    if info["ptr"] != "abs":
        return run_relative(board, page, res)

    print("\n4. Calibration: two taps")
    page.show("calibrating")
    cal = calibrate(board, page)
    if cal is None:
        res.add("calibration", False, "a calibration tap did not reach the page. Is AssistiveTouch on and the page in front?")
        return res.report()
    fit, _ = cal
    span_x, span_y = fit.ax * ABS_MAX, fit.ay * ABS_MAX
    full_x, full_y = hello["sw"], hello["sh"]
    res.add("calibration", abs(span_x - full_x) / full_x < 0.05 and abs(span_y - full_y) / full_y < 0.05,
            f"HID range spans {span_x:.0f}x{span_y:.0f} px; screen is {full_x}x{full_y} pt "
            f"(page origin at screen y={-fit.by:.0f})")

    print("\n5. Accuracy: 3x3 grid")
    page.show("accuracy grid")
    errors, missed = [], 0
    for fy in (0.3, 0.55, 0.8):
        for fx in (0.15, 0.5, 0.85):
            hx, hy = h(fx, fy)
            down = tap_and_catch(board, page, hx, hy)
            if down is None:
                missed += 1
                continue
            px, py = fit.page(hx, hy)
            errors.append(((down["x"] - px) ** 2 + (down["y"] - py) ** 2) ** 0.5)
    worst = max(errors, default=float("inf"))
    res.add("accuracy", missed == 0 and worst <= tolerance,
            f"worst {worst:.1f} px, mean {sum(errors) / max(len(errors), 1):.1f} px, missed {missed}/9 "
            f"(tolerance {tolerance} px)")

    print("\n6. Rapid taps: every press must lift")
    page.show("rapid taps")
    page.clear()
    n = 20
    t0 = time.monotonic()
    for i in range(n):
        hx, hy = h(0.3 + 0.1 * (i % 5), 0.5)
        board.send(f"tap {hx} {hy}")
    elapsed = time.monotonic() - t0
    downs, ups, cancels = downs_ups(page.collect(1.0))
    res.add("rapid taps", len(downs) == n and len(ups) == n and not cancels,
            f"{len(downs)} down, {len(ups)} up, {len(cancels)} cancel of {n}; "
            f"{elapsed / n * 1000:.0f} ms per tap")

    # Safari can resize its toolbars between checks, which moves the page origin. Recalibrate.
    print("\n7. Drag: path and lift point")
    page.show("drag")
    cal = calibrate(board, page)
    if cal is None:
        res.add("drag", False, "recalibration tap missed the page")
    else:
        run = drag_once(board, page, cal[0])
        res.add("drag", run["downs"] == 1 and run["ups"] == 1 and run["moves"] >= 5
                and run["press_px"] <= tolerance and run["lift_px"] <= tolerance, describe_drag(run))

    print("\n8. Stuck button safety: press, then nothing for 6 s")
    page.show("idle release")
    page.clear()
    board.send(f"move {h(0.5, 0.5)[0]} {h(0.5, 0.5)[1]}")
    board.send("press")
    time.sleep(6.0)
    board.drain_logs()
    _, ups, cancels = downs_ups(page.collect(0.5))
    released = board.info()["buttons"] == "0"
    res.add("idle release", released and bool(ups or cancels),
            f"board buttons={'0' if released else 'held'}, page saw {len(ups)} up, {len(cancels)} cancel")

    print("\n9. Keyboard")
    page.show("keyboard", text="show")
    time.sleep(0.5)
    cal = calibrate(board, page)
    if cal is None:
        res.add("keyboard", False, "recalibration tap missed the page")
    else:
        fit, vh = cal
        # The text field sits at 12 % of the viewport height and is 36 px tall (touchpad.html).
        fx, fy = fit.hid(hello["vw"] * 0.5, vh * 0.12 + 18)
        page.clear()
        board.send(f"tap {fx} {fy}")
        focused = any(e["e"] == "focus" for e in page.collect(0.8))
        sample = "Hello, iPhone 42!"
        board.send(f"type {sample}")
        texts = [e["value"] for e in page.collect(1.0) if e["e"] == "text"]
        typed = texts[-1] if texts else ""
        res.add("keyboard", typed == sample,
                f"typed {typed!r}" + ("" if focused else "; the tap did not focus the text field"))
    page.show("done", text="hide")

    return res.report()


def run_relative(board: Board, page: Page, res: Results) -> int:
    print("\n4. Relative pointer: click, move, click")
    page.show("relative pointer")
    page.clear()
    board.send("click")
    board.send("moveby 100 0")
    board.send("click")
    downs, ups, _ = downs_ups(page.collect(1.0))
    if len(downs) == 2:
        dx = downs[1]["x"] - downs[0]["x"]
        res.add("relative", len(ups) == 2 and dx > 0, f"moveby 100 moved {dx:.0f} px; {len(ups)} up")
    else:
        res.add("relative", False, f"{len(downs)} down: move the pointer over the page first")
    return res.report()


def run_drags(board: Board, page: Page, url: str, count: int, log_path: Path | None) -> int:
    """Repeats the bench drag. Each run passes with one press and one lift. Logs every run's page events."""
    res = Results()
    info, _ = prepare(board, page, url, res)
    if info["ptr"] != "abs":
        sys.exit("The drag runs need the absolute pointer build.")
    log_path = log_path or LOG_DIR / f"drags-{info['fw']}-{time.strftime('%Y%m%d-%H%M%S')}.jsonl"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    print(f"\n4. Drags: {count} runs, every run's page events in {log_path}")
    failed, along = [], []
    with log_path.open("w") as log:
        for i in range(1, count + 1):
            if i % RECALIBRATE_EVERY == 1:
                page.show(f"drag {i} of {count}: calibrating")
                cal = calibrate(board, page)
                if cal is None:
                    res.add("drags", False, f"a calibration tap before run {i} missed the page")
                    return res.report()
                fit, _ = cal
            page.show(f"drag {i} of {count}")
            run = drag_once(board, page, fit)
            log.write(json.dumps({"run": i, "fw": info["fw"], **run}) + "\n")
            ok = run["downs"] == 1 and run["ups"] == 1
            print(f"  {'ok  ' if ok else 'FAIL'} {i:>4}: {describe_drag(run)}")
            if ok:
                along.append(run["press_along_px"])
            else:
                failed.append(i)
                print_events(run["events"])
    page.show("done")
    along.sort()
    res.add("drags", not failed,
            f"{count - len(failed)}/{count} with one press and one lift; failed runs {failed or 'none'}; "
            f"press along the path in passing runs: median {along[len(along) // 2] if along else 0:.1f} px, "
            f"max {max(along, default=0):.1f} px")
    return res.report()


def run_watchdog(board: Board, page: Page, url: str) -> int:
    """A 60 s longpress to its reply; then, on the hang drill build, the restart by the watchdog."""
    res = Results()
    info, _ = prepare(board, page, url, res)
    if info["ptr"] != "abs":
        sys.exit("The watchdog checks need the absolute pointer build.")
    cx, cy = h(0.5, 0.5)

    print("\n4. Longpress of 60 s: the watchdog must not restart the board in its middle")
    page.show("longpress 60 s")
    page.clear()
    t0 = time.monotonic()
    board.send(f"longpress {cx} {cy} 60000", timeout=65)
    took = time.monotonic() - t0
    downs, ups, _ = downs_ups(page.collect(1.0))
    held = f", held {(ups[0]['t'] - downs[0]['t']) / 1000:.1f} s on the page" if downs and ups else ""
    res.add("longpress 60 s", len(downs) == 1 and len(ups) == 1,
            f"ok after {took:.1f} s, {len(downs)} down, {len(ups)} up{held}")

    print("\n5. Hang drill: press, then the worker stops (CONFIG_APP_HANG_DRILL build)")
    page.show("hang drill")
    page.clear()
    board.send(f"move {cx} {cy}")
    board.send("press")
    pressed = time.monotonic()
    while Path(board.port).exists() and time.monotonic() - pressed < WATCHDOG_S + 5:
        time.sleep(0.05)
    gone = time.monotonic() - pressed
    if Path(board.port).exists():
        res.add("hang restart", False, f"the board still runs {gone:.0f} s after the press: "
                "flash the hang drill build for this check")
        return res.report()
    board.reconnect(timeout=30)
    up_ms = board.info()["up"]
    wait_until("the iPhone reconnected", lambda: board.info()["ready"] == "1", poll=0.5)
    ready = time.monotonic() - pressed
    downs, ups, cancels = downs_ups(page.collect(0.5))
    res.add("hang restart", gone <= WATCHDOG_S + 1 and len(downs) == 1 and bool(ups or cancels),
            f"the port went away {gone:.1f} s after the press (up={up_ms} ms after the restart); "
            f"page saw {len(downs)} down, {len(ups)} up, {len(cancels)} cancel; "
            f"the iPhone was ready again {ready:.1f} s after the press")
    page.show("done")
    return res.report()


def repl(board: Board) -> None:
    print("Board commands (tap X Y, drag X1 Y1 X2 Y2 [MS], home, type TEXT, key COMBO, info...). Ctrl-D to quit.")
    while True:
        try:
            line = input("> ").strip()
        except EOFError:
            return
        if not line:
            board.drain_logs()
            continue
        try:
            detail = board.send(line)
            print(f"ok {detail}".rstrip())
        except BoardError as e:
            print(f"err {e}")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", help="serial port (default: the only /dev/cu.usbmodem*)")
    ap.add_argument("--http", type=int, default=8765, help="page server port")
    ap.add_argument("--tolerance", type=float, default=8.0, help="max tap error in page px")
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--repl", action="store_true", help="send board commands by hand")
    mode.add_argument("--drags", type=int, metavar="N", help="repeat the bench drag N times")
    mode.add_argument("--watchdog", action="store_true",
                      help="a 60 s longpress, then the hang drill (needs the CONFIG_APP_HANG_DRILL build)")
    ap.add_argument("--log", type=Path, help=f"the drag runs' event log (default: a new file in {LOG_DIR})")
    args = ap.parse_args()

    board = Board(args.port or find_port())
    board.drain_logs()
    board.send("ping", timeout=3)
    if args.repl:
        repl(board)
        return 0

    page = Page()
    serve(page, args.http)
    url = f"http://{lan_ip()}:{args.http}/"
    print(f"Page server at {url}")
    try:
        if args.drags:
            return run_drags(board, page, url, args.drags, args.log)
        if args.watchdog:
            return run_watchdog(board, page, url)
        return run_test(board, page, url, args.tolerance)
    except BoardError as e:
        print(f"\nBoard error: {e}")
        return 2
    finally:
        try:
            board.send("reset", timeout=3)
        except BoardError:
            pass


if __name__ == "__main__":
    sys.exit(main())
