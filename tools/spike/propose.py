#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow>=10", "requests>=2.31"]
# ///
"""Ask a vision model for 3 tap targets on each captured frame, so that the owner only reviews them in `label.py`.

    uv run tools/spike/propose.py                      # set "ours", anthropic/claude-opus-5.5
    uv run tools/spike/propose.py --limit 3            # a cheap trial
    uv run tools/spike/propose.py --model qwen/qwen3-vl-235b-a22b-instruct

Frames: `data/<set>/frames.jsonl` (written by `capture.py`), else every file in `data/<set>/images/`.
Output: one line per frame in `data/<set>/proposals.jsonl`. A frame that already has proposals without an
error from the same model is skipped, so a second run continues the first.

Each target is a short instruction as a user would say it ("the Wi-Fi row"), a kind (`icon` when the target has
no text of its own, else `text`), and a box [left, top, right, bottom] in pixels of the original image.

Boxes come back in each model family's own coordinates (`CONVENTIONS`):
- anthropic: pixels of the image Claude sees. Claude downscales an image to its tier's limits (Claude 4.7 and
  later: long edge 2576 px, 4784 visual tokens of 28x28 px). The script applies the same resize before sending,
  following the reference implementation in Anthropic's "Coordinates and bounding boxes" guide, so the boxes
  map back by the ratio of the original to the sent size.
- qwen3-vl: a 0 to 1000 grid relative to the image width and height (Qwen3-VL cookbook "2d_grounding").
"""

from __future__ import annotations

import argparse
import base64
import json
import math
import re
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from io import BytesIO
from pathlib import Path

import requests
from PIL import Image

from spikelib import openrouter_key, read_jsonl, set_dir

URL = "https://openrouter.ai/api/v1/chat/completions"
IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png", ".webp"}


def anthropic_size(width: int, height: int, max_edge: int = 2576, max_tokens: int = 4784) -> tuple[int, int]:
    """The size Claude resizes an image to before padding (Anthropic's reference implementation)."""

    def fits(w: int, h: int) -> bool:
        return (
            math.ceil(w / 28) * 28 <= max_edge
            and math.ceil(h / 28) * 28 <= max_edge
            and math.ceil(w / 28) * math.ceil(h / 28) <= max_tokens
        )

    if fits(width, height):
        return width, height
    if height > width:
        h, w = anthropic_size(height, width, max_edge, max_tokens)
        return w, h
    aspect = width / height
    lo, hi = 1, width
    while lo + 1 < hi:
        mid = (lo + hi) // 2
        if fits(mid, max(round(mid / aspect), 1)):
            lo = mid
        else:
            hi = mid
    return lo, max(round(lo / aspect), 1)


@dataclass(frozen=True)
class Convention:
    """How one model family reads an image and writes a box."""

    name: str
    # Size to send for an original of (width, height).
    send_size: callable
    # Words for the prompt that state the box coordinates, given the sent size.
    box_words: callable
    # Scale factors (x, y) from the model's numbers to pixels of the original, given original and sent size.
    to_pixels: callable


CONVENTIONS = {
    "anthropic": Convention(
        "anthropic",
        lambda w, h: anthropic_size(w, h),
        lambda w, h: f"in pixel coordinates of this image, which is {w} x {h} pixels (origin top left)",
        lambda ow, oh, sw, sh: (ow / sw, oh / sh),
    ),
    "qwen3-vl": Convention(
        "qwen3-vl",
        lambda w, h: (w, h),
        lambda w, h: "on a 0 to 1000 grid relative to the image width and height (origin top left)",
        lambda ow, oh, sw, sh: (ow / 1000, oh / 1000),
    ),
}
# Model id prefix -> convention. `--convention` names one for a model not listed here.
FAMILIES = {"anthropic/": "anthropic", "qwen/qwen3-vl": "qwen3-vl"}

PROMPT = """This is a screenshot of an iPhone screen. Pick 3 different elements that a person could tap, and for each one write the instruction that a person would give to say which element to tap.

Rules:
- The instruction is short and natural, as a user would phrase it: "the Wi-Fi row", "the back button", "the search field", "the share icon at the top right". It names exactly one element on this screen. Do not give coordinates in it.
- kind is "icon" when the element has no text of its own (a glyph, a symbol, a picture, a toggle), else "text".
- Include at least one "icon" element when the screen has one, and at least one "text" element when the screen has one.
- Spread the 3 elements over the screen; prefer elements that matter for using the app. Skip the status bar (clock, battery, signal).
- bbox is the tight box around the tappable element, [left, top, right, bottom], {box_words}.

Answer with JSON only, no other text:
{{"targets": [{{"instruction": "...", "kind": "text", "bbox": [0, 0, 0, 0]}}]}}"""


class RegionBlocked(Exception):
    pass


def frames_of(base: Path) -> list[str]:
    """Image files of the set, relative to it: from frames.jsonl when capture.py wrote one, else the images folder."""
    log = base / "frames.jsonl"
    if log.exists():
        return [r["file"] for r in read_jsonl(log)]
    return sorted(f"images/{p.name}" for p in (base / "images").iterdir() if p.suffix.lower() in IMAGE_SUFFIXES)


def encode(path: Path, size: tuple[int, int]) -> tuple[str, str]:
    """The image as a data URL at `size`. A JPEG at its own size goes as it is; the rest as JPEG 92 to save data."""
    image = Image.open(path)
    if image.size == size and image.format == "JPEG":
        data = path.read_bytes()
    else:
        image = image.convert("RGB")
        if image.size != size:
            image = image.resize(size, Image.Resampling.LANCZOS)
        buf = BytesIO()
        image.save(buf, "JPEG", quality=92)
        data = buf.getvalue()
    return f"data:image/jpeg;base64,{base64.b64encode(data).decode()}", f"{len(data) // 1024} KB"


def parse(text: str) -> list[dict]:
    """The targets from a model answer: a JSON object with "targets", or a bare list, maybe inside a code fence."""
    match = re.search(r"[\[{].*[\]}]", text, re.S)
    if not match:
        raise ValueError("no JSON in the answer")
    value = json.loads(match.group(0))
    targets = value.get("targets") if isinstance(value, dict) else value
    if not isinstance(targets, list):
        raise ValueError("no targets list")
    return targets


def to_original(raw: list[dict], sx: float, sy: float, width: int, height: int) -> list[dict]:
    out = []
    for t in raw:
        box = t.get("bbox") or t.get("bbox_2d")
        if not (isinstance(box, list) and len(box) == 4 and all(isinstance(v, (int, float)) for v in box)):
            continue
        x1, x2 = sorted((box[0] * sx, box[2] * sx))
        y1, y2 = sorted((box[1] * sy, box[3] * sy))
        x1, x2 = max(0.0, x1), min(float(width), x2)
        y1, y2 = max(0.0, y1), min(float(height), y2)
        if x2 - x1 < 2 or y2 - y1 < 2 or not str(t.get("instruction", "")).strip():
            continue
        kind = t.get("kind") if t.get("kind") in ("text", "icon") else "text"
        out.append({"instruction": str(t["instruction"]).strip(), "kind": kind,
                    "bbox": [round(x1, 1), round(y1, 1), round(x2, 1), round(y2, 1)]})
    return out[:3]


def propose(session: requests.Session, model: str, conv: Convention, base: Path, file: str) -> dict:
    path = base / file
    width, height = Image.open(path).size
    sw, sh = conv.send_size(width, height)
    url, size = encode(path, (sw, sh))
    body = {
        "model": model,
        "max_tokens": 1500,
        "temperature": 0,
        "usage": {"include": True},
        "messages": [{"role": "user", "content": [
            {"type": "image_url", "image_url": {"url": url}},
            {"type": "text", "text": PROMPT.format(box_words=conv.box_words(sw, sh))},
        ]}],
    }
    record = {"file": file, "width": width, "height": height, "model": model, "convention": conv.name,
              "sent": [sw, sh], "targets": [], "latency_s": None, "cost": 0.0, "raw": None, "error": None}
    start = time.monotonic()
    try:
        r = session.post(URL, json=body, timeout=180)
        record["latency_s"] = round(time.monotonic() - start, 2)
        reply = r.json()
        if r.status_code == 403 and "region" in json.dumps(reply):
            raise RegionBlocked(reply.get("error", {}).get("message", "403"))
        if "error" in reply:
            raise RuntimeError(f"{r.status_code}: {reply['error'].get('message')}")
        record["cost"] = reply.get("usage", {}).get("cost", 0.0) or 0.0
        text = reply["choices"][0]["message"]["content"] or ""
        record["raw"] = text
        sx, sy = conv.to_pixels(width, height, sw, sh)
        record["targets"] = to_original(parse(text), sx, sy, width, height)
        if not record["targets"]:
            record["error"] = "no usable target in the answer"
    except RegionBlocked:
        raise
    except Exception as e:  # One bad frame must not stop the run; the record keeps the reason.
        record["error"] = f"{type(e).__name__}: {e}"
    record["sent_kb"] = size
    return record


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--set", default="ours", help="set name: data/<set>/ (default ours)")
    ap.add_argument("--model", default="anthropic/claude-opus-5.5", help="OpenRouter model id")
    ap.add_argument("--convention", choices=sorted(CONVENTIONS), help="box convention for a model not in FAMILIES")
    ap.add_argument("--limit", type=int, help="ask for at most N frames")
    ap.add_argument("--jobs", type=int, default=4, help="requests at the same time")
    ap.add_argument("--max-usd", type=float, default=8.0, help="stop sending new requests above this spend")
    args = ap.parse_args()

    name = args.convention or next((c for p, c in FAMILIES.items() if args.model.startswith(p)), None)
    if not name:
        ap.error(f"no box convention known for {args.model}; pass --convention ({', '.join(CONVENTIONS)})")
    conv = CONVENTIONS[name]
    base = set_dir(args.set)
    out = base / "proposals.jsonl"
    done = {r["file"] for r in read_jsonl(out) if not r.get("error") and r.get("model") == args.model}
    todo = [f for f in frames_of(base) if f not in done][: args.limit]
    print(f"{len(todo)} frames to propose with {args.model} ({conv.name} boxes); {len(done)} already done.")

    session = requests.Session()
    session.headers["Authorization"] = f"Bearer {openrouter_key()}"
    lock = threading.Lock()
    spent, n = 0.0, 0
    stop = threading.Event()

    def one(file: str) -> dict | None:
        return None if stop.is_set() else propose(session, args.model, conv, base, file)

    with ThreadPoolExecutor(args.jobs) as pool:
        futures = [pool.submit(one, f) for f in todo]
        try:
            for fut in as_completed(futures):
                record = fut.result()
                if record is None:
                    continue
                with lock:
                    with open(out, "a") as f:
                        f.write(json.dumps(record, ensure_ascii=False) + "\n")
                    spent += record["cost"]
                    n += 1
                kinds = " ".join(t["kind"] for t in record["targets"])
                status = record["error"] or kinds
                print(f"[{n}/{len(todo)}] {record['file']} {record['latency_s']}s ${record['cost']:.4f} {status}", flush=True)
                if spent >= args.max_usd and not stop.is_set():
                    print(f"Spent ${spent:.2f} >= --max-usd {args.max_usd}: no new requests.")
                    stop.set()
        except RegionBlocked as e:
            stop.set()
            for fut in futures:
                fut.cancel()
            sys.exit(f"OpenRouter does not serve {args.model} from this network (403: {e}). No proposals written for it.")
    print(f"Done: {n} frames, ${spent:.4f} spent. Proposals in {out}")


if __name__ == "__main__":
    main()
