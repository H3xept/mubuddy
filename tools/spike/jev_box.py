#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["requests>=2.31", "pillow>=10"]
# ///
"""Measurement 3 for Jev with the screenshot: a Box question returns where the target is.

One request holds the screenshot and two questions:

    box      a Box: the element to tap
    visible  a Noul: is that element on the screen (a Box always returns a box, also for an absent target)

The tap point is the centre of the box. Images and Box are a preview of the TypeSafe API.

    uv run tools/spike/jev_box.py --set ssv2-ios
    uv run tools/spike/jev_box.py --set ssv2-ios --max-side 1024 --quality 60   # a smaller upload
    uv run tools/spike/jev_box.py --set ssv2-ios --absent   # each screenshot with the task of another one

`--absent` measures the answer for a target that is not on the screen: `visible` must be low there.
"""

from __future__ import annotations

import argparse
import base64
import io
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

import requests
from PIL import Image

from spikelib import Item, absent_tasks, done_ids, load_items, pred_path, typesafe_key, write_pred

API = "https://api.typesafe.ai/v1/systemone"
MODEL = "jev-1.14.0"
API_MAX_SIDE = 1568  # the API rejects a larger image; it never resizes

_local = threading.local()
_write_lock = threading.Lock()


def session() -> requests.Session:
    if not hasattr(_local, "s"):
        _local.s = requests.Session()
        _local.s.headers.update({"Authorization": f"Bearer {typesafe_key()}", "TypeSafe-Danger-Zone-Images": "true"})
    return _local.s


def jpeg_for_api(item: Item, max_side: int, quality: int) -> bytes:
    image = Image.open(item.image).convert("RGB")
    scale = max_side / max(image.size)
    if scale < 1:
        image = image.resize((round(image.width * scale), round(image.height * scale)), Image.LANCZOS)
    buffer = io.BytesIO()
    image.save(buffer, "JPEG", quality=quality)
    return buffer.getvalue()


def run_one(item: Item, task: str, runner: str, out, max_side: int, quality: int) -> None:
    ref = str(uuid.uuid4())
    jpeg = jpeg_for_api(item, max_side, quality)
    body = {
        "model": MODEL,
        "state": {"screen": ref, "task": task},
        "assets": {ref: {"type": "image", "format": "jpg", "data_base64": base64.b64encode(jpeg).decode("ascii")}},
        "questions": {
            "box": {"type": "box", "instructions": "the element in the phone screenshot `screen` that the user must tap to do `task`"},
            "visible": {"type": "noul", "instructions": "Is the element that the user must tap to do `task` visible in the phone screenshot `screen`?"},
        },
    }
    try:
        for attempt in range(6):
            start = time.perf_counter()
            r = session().post(API, json=body, timeout=120)
            elapsed = time.perf_counter() - start
            if r.status_code not in (429, 529, 502, 503):
                break
            time.sleep(2**attempt)
        r.raise_for_status()
        reply = r.json()
        box = reply["answers"]["box"]
        edges = box["box"]
        with _write_lock:
            write_pred(
                out,
                id=item.id,
                runner=runner,
                x=(edges["left"] + edges["right"]) / 2 * item.width,
                y=(edges["top"] + edges["bottom"]) / 2 * item.height,
                latency_s=elapsed,
                confidence=box["confidence"],
                visible=reply["answers"]["visible"]["noul"],
                box=[edges["left"] * item.width, edges["top"] * item.height, edges["right"] * item.width, edges["bottom"] * item.height],
                input_tokens=reply["usage"]["input_tokens"],
                jpeg_bytes=len(jpeg),
                task=task,
            )
    except Exception as e:  # one bad item must not stop a paid run; the error is in the file
        detail = getattr(getattr(e, "response", None), "text", "")[:200]
        with _write_lock:
            write_pred(out, id=item.id, runner=runner, x=None, y=None, latency_s=0, error=f"{type(e).__name__}: {e} {detail}"[:400])


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--set", required=True)
    p.add_argument("--max-side", type=int, default=API_MAX_SIDE, help=f"long side of the image that is sent, at most {API_MAX_SIDE}")
    p.add_argument("--quality", type=int, default=90, help="JPEG quality of the image that is sent")
    p.add_argument("--absent", action="store_true", help="ask each screenshot for the task of another screenshot")
    p.add_argument("--workers", type=int, default=4)
    p.add_argument("--limit", type=int)
    a = p.parse_args()
    if not 280 <= a.max_side <= API_MAX_SIDE:
        p.error(f"--max-side must be 280 to {API_MAX_SIDE}")

    runner = "jev-box"
    if (a.max_side, a.quality) != (API_MAX_SIDE, 90):
        runner += f"-{a.max_side}q{a.quality}"
    if a.absent:
        runner += "-absent"
    out = pred_path(a.set, runner)
    seen = done_ids(out)
    everything = load_items(a.set)
    tasks = absent_tasks(everything) if a.absent else {i.id: i.instruction for i in everything}
    items = [i for i in everything if i.id not in seen][: a.limit]
    with ThreadPoolExecutor(a.workers) as pool:
        work = pool.map(lambda i: run_one(i, tasks[i.id], runner, out, a.max_side, a.quality), items)
        for n, _ in enumerate(work, 1):
            print(f"\r{runner}: {n}/{len(items)}", end="", flush=True)
    print()


if __name__ == "__main__":
    main()
