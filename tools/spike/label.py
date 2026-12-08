#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow>=10"]
# ///
"""Review page for the targets of a set: accept, fix, delete or add boxes, frame by frame.

    uv run tools/spike/label.py                 # set "ours", opens http://127.0.0.1:8770
    uv run tools/spike/label.py --set label-test --port 8771 --no-open

Frames: `data/<set>/frames.jsonl` (from `capture.py`), else every file in `data/<set>/images/`.
Proposals: `data/<set>/proposals.jsonl` (from `propose.py`), if any; the page works without them.
Every change is saved at once into `data/<set>/review.json` (the full review state, so a restart resumes) and
`data/<set>/items.jsonl` (the accepted targets of the frames not discarded, in the format of `spikelib.Item`).
The page lists its keyboard shortcuts.
"""

from __future__ import annotations

import argparse
import json
import mimetypes
import os
import threading
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from PIL import Image

from spikelib import read_jsonl, set_dir

PAGE = Path(__file__).with_name("label.html")
IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png", ".webp"}
KINDS = ("text", "icon")
STATES = ("proposed", "accepted", "deleted")
STATUSES = ("todo", "done", "discarded")


def write_atomic(path: Path, text: str) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(text)
    os.replace(tmp, path)


class Review:
    """The frames of a set, their proposals, and the owner's decisions."""

    def __init__(self, set_name: str):
        self.set = set_name
        self.base = set_dir(set_name)
        self.state_path = self.base / "review.json"
        self.items_path = self.base / "items.jsonl"
        self.lock = threading.Lock()
        log = self.base / "frames.jsonl"
        if log.exists():
            self.frames = [{"file": r["file"], "app": r.get("app"), "width": r["width"], "height": r["height"]}
                           for r in read_jsonl(log)]
        else:
            self.frames = [{"file": f"images/{p.name}", "app": None, "width": None, "height": None}
                           for p in sorted((self.base / "images").iterdir()) if p.suffix.lower() in IMAGE_SUFFIXES]
        for f in self.frames:
            if f["width"] is None:
                f["width"], f["height"] = Image.open(self.base / f["file"]).size
        self.state = json.loads(self.state_path.read_text()) if self.state_path.exists() else {"next_id": 1, "frames": {}}

    def proposals(self) -> dict[str, dict]:
        """The latest proposals without an error per file. Read at each call: propose.py may still be running."""
        latest: dict[str, dict] = {}
        for r in read_jsonl(self.base / "proposals.jsonl"):
            if not r.get("error") and r.get("targets"):
                latest[r["file"]] = r
        return latest

    def frame(self, i: int) -> dict:
        meta = self.frames[i]
        with self.lock:
            saved = self.state["frames"].get(meta["file"])
        if saved is None:
            p = self.proposals().get(meta["file"])
            targets = [
                {"uid": f"p{k}", "id": None, "instruction": t["instruction"], "kind": t["kind"], "bbox": t["bbox"],
                 "state": "proposed", "origin": p["model"]}
                for k, t in enumerate(p["targets"])
            ] if p else []
            saved = {"status": "todo", "targets": targets}
        return {"i": i, **meta, **saved}

    def save(self, i: int, body: dict) -> dict:
        """Replaces the decisions on frame i, gives each accepted target an id, and rewrites both files."""
        meta = self.frames[i]
        status = body["status"]
        if status not in STATUSES:
            raise ValueError(f"status must be one of {STATUSES}")
        targets = []
        for t in body["targets"]:
            if t["kind"] not in KINDS or t["state"] not in STATES:
                raise ValueError(f"bad target {t}")
            l, tp, r, b = (float(v) for v in t["bbox"])
            l, r = sorted((min(max(l, 0), meta["width"]), min(max(r, 0), meta["width"])))
            tp, b = sorted((min(max(tp, 0), meta["height"]), min(max(b, 0), meta["height"])))
            targets.append({"uid": str(t["uid"]), "id": t.get("id"), "instruction": str(t["instruction"]).strip(),
                            "kind": t["kind"], "bbox": [round(l, 1), round(tp, 1), round(r, 1), round(b, 1)],
                            "state": t["state"], "origin": t.get("origin", "hand")})
        with self.lock:
            for t in targets:
                if t["state"] == "accepted" and not t["id"]:
                    t["id"] = f"{self.set}-{self.state['next_id']:04d}"
                    self.state["next_id"] += 1
            self.state["frames"][meta["file"]] = {"status": status, "targets": targets}
            write_atomic(self.state_path, json.dumps(self.state, ensure_ascii=False, indent=1))
            write_atomic(self.items_path, "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in self.items()))
        return {"frame": self.frame(i), "progress": self.progress()}

    def items(self) -> list[dict]:
        """The accepted targets with a sentence, of the frames not discarded, in frame order (lock held)."""
        out = []
        for meta in self.frames:
            saved = self.state["frames"].get(meta["file"])
            if not saved or saved["status"] == "discarded":
                continue
            for t in saved["targets"]:
                if t["state"] != "accepted" or not t["instruction"]:
                    continue
                item = {"id": t["id"], "image": meta["file"], "width": meta["width"], "height": meta["height"],
                        "instruction": t["instruction"], "bbox": t["bbox"], "kind": t["kind"], "source": "ours"}
                if meta["app"]:
                    item["app"] = meta["app"]
                out.append(item)
        return out

    def progress(self) -> dict:
        with self.lock:
            items = self.items()
            statuses = [self.state["frames"].get(m["file"], {}).get("status", "todo") for m in self.frames]
        apps: dict[str, int] = {}
        for it in items:
            apps[it.get("app") or "?"] = apps.get(it.get("app") or "?", 0) + 1
        return {
            "frames": len(self.frames),
            "reviewed": sum(s != "todo" for s in statuses),
            "discarded": statuses.count("discarded"),
            "statuses": statuses,
            "accepted": len(items),
            "text": sum(it["kind"] == "text" for it in items),
            "icon": sum(it["kind"] == "icon" for it in items),
            "apps": apps,
            "proposed_frames": len(self.proposals()),
        }

    def first_todo(self) -> int:
        statuses = self.progress()["statuses"]
        return statuses.index("todo") if "todo" in statuses else 0


def serve(review: Review, port: int) -> ThreadingHTTPServer:
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def send(self, code: int, body: bytes, ctype: str) -> None:
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def json(self, value, code: int = 200) -> None:
            self.send(code, json.dumps(value, ensure_ascii=False).encode(), "application/json")

        def index(self) -> int:
            i = int(parse_qs(urlparse(self.path).query)["i"][0])
            if not 0 <= i < len(review.frames):
                raise IndexError(i)
            return i

        def do_GET(self):
            path = urlparse(self.path).path
            try:
                if path == "/":
                    self.send(200, PAGE.read_bytes(), "text/html; charset=utf-8")
                elif path == "/api/start":
                    self.json({"set": review.set, "frames": len(review.frames), "first_todo": review.first_todo(),
                               "progress": review.progress()})
                elif path == "/api/frame":
                    self.json(review.frame(self.index()))
                elif path == "/img":
                    file = review.base / review.frames[self.index()]["file"]
                    self.send(200, file.read_bytes(), mimetypes.guess_type(file.name)[0] or "application/octet-stream")
                else:
                    self.json({"error": "not found"}, 404)
            except (KeyError, ValueError, IndexError) as e:
                self.json({"error": f"bad request: {e}"}, 400)

        def do_POST(self):
            if urlparse(self.path).path != "/api/frame":
                self.json({"error": "not found"}, 404)
                return
            try:
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                self.json(review.save(self.index(), body))
            except (KeyError, ValueError, IndexError, TypeError) as e:
                self.json({"error": f"bad request: {e}"}, 400)

    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    server.daemon_threads = True
    return server


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--set", default="ours", help="set name: data/<set>/ (default ours)")
    ap.add_argument("--port", type=int, default=8770)
    ap.add_argument("--no-open", action="store_true", help="do not open the browser")
    args = ap.parse_args()
    review = Review(args.set)
    p = review.progress()
    server = serve(review, args.port)
    url = f"http://127.0.0.1:{args.port}/"
    print(f"{review.base}: {p['frames']} frames, {p['proposed_frames']} with proposals, {p['reviewed']} reviewed, "
          f"{p['accepted']} targets accepted. Review page: {url}  (Ctrl-C ends)", flush=True)
    if not args.no_open:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
