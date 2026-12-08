#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["requests>=2.31"]
# ///
"""Measurement 1 and 2: can Jev pick the tap target from the text that Vision reads off a screenshot?

Jev gets no image. It gets the recognized text lines of the screenshot and the instruction, and answers
one request with two questions:

    target  a Choice over the lines: which line must be tapped
    listed  a Noul: is the thing to tap one of the lines at all

The tap point is the centre of the chosen line's box. The scoring decides later which answers to trust,
from `confidence` (of the Choice) and `listed`; this script stores both and never drops an answer.

    uv run tools/spike/jev_text.py --set ssv2-ios                 # lines in reading order
    uv run tools/spike/jev_text.py --set ssv2-ios --shuffle 1     # options in a random order (seed 1)
    uv run tools/spike/jev_text.py --set ssv2-ios --absent        # each screenshot with the task of another one

`--absent` measures the answer for a target that is not on the screen: `listed` must be low there.

Run `ocr.swift` first: this script reads `data/<set>/ocr/<level>.jsonl`.
"""

from __future__ import annotations

import argparse
import random
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from typing import Any

import requests

from spikelib import Item, absent_tasks, done_ids, load_items, pred_path, read_jsonl, set_dir, typesafe_key, write_pred

API = "https://api.typesafe.ai/v1/systemone"
MODEL = "jev-1.14.0"  # pinned: thresholds found here hold for this version only
MAX_OPTIONS = 255  # the API rejects a Choice with more options

TARGET = (
    "`lines` holds every piece of text that is visible on a phone screen, in reading order. "
    "Which entry of `lines` must the user tap to do `task`?"
)
LISTED = (
    "`lines` holds every piece of text that is visible on a phone screen. Icons, images and controls "
    "without text have no entry. Is the thing that the user must tap to do `task` one of the entries of `lines`?"
)

_local = threading.local()
_write_lock = threading.Lock()


def session() -> requests.Session:
    # One connection per worker stays open, as it would in a running agent loop.
    if not hasattr(_local, "s"):
        _local.s = requests.Session()
        _local.s.headers["Authorization"] = f"Bearer {typesafe_key()}"
    return _local.s


def rows_of(lines: list[dict[str, Any]]) -> list[list[int]]:
    """Group line indexes into visual rows: two lines share a row when their vertical centres are close."""
    order = sorted(range(len(lines)), key=lambda i: (lines[i]["box"][1] + lines[i]["box"][3]) / 2)
    rows: list[list[int]] = []
    for i in order:
        top, bottom = lines[i]["box"][1], lines[i]["box"][3]
        centre = (top + bottom) / 2
        if rows:
            last = lines[rows[-1][-1]]["box"]
            if abs(centre - (last[1] + last[3]) / 2) < 0.5 * min(bottom - top, last[3] - last[1]):
                rows[-1].append(i)
                continue
        rows.append([i])
    for row in rows:
        row.sort(key=lambda i: lines[i]["box"][0])
    return rows


def build_request(item: Item, task: str, lines: list[dict[str, Any]], shuffle: int | None) -> tuple[dict[str, Any], dict[str, dict]]:
    """Return the request body and a map from option id to its OCR line."""
    entries = []
    by_id: dict[str, dict] = {}
    for row in rows_of(lines):
        for i in row:
            line = lines[i]
            entry = {"id": f"L{len(entries) + 1}", "text": line["text"]}
            others = [lines[j]["text"] for j in row if j != i]
            if others:
                entry["same_row"] = " | ".join(others)[:80]
            entries.append(entry)
            by_id[entry["id"]] = line
    entries = entries[:MAX_OPTIONS]
    if shuffle is not None:
        random.Random(f"{shuffle}:{item.id}").shuffle(entries)

    criteria = {
        e["id"]: f'The text "{e["text"]}"' + (f', in a row with "{e["same_row"]}"' if "same_row" in e else "")
        for e in entries
    }
    body = {
        "model": MODEL,
        "state": {"task": task, "lines": entries},
        "questions": {
            "target": {"type": "choice", "instructions": TARGET, "criteria": criteria},
            "listed": {"type": "noul", "instructions": LISTED},
        },
    }
    return body, by_id


def ask(body: dict[str, Any]) -> tuple[dict[str, Any], float]:
    """POST with a retry on rate limits. The time is the wall time of the attempt that succeeded."""
    for attempt in range(6):
        start = time.perf_counter()
        r = session().post(API, json=body, timeout=60)
        elapsed = time.perf_counter() - start
        if r.status_code in (429, 529, 502, 503):
            time.sleep(2**attempt)
            continue
        r.raise_for_status()
        return r.json(), elapsed
    r.raise_for_status()
    raise RuntimeError("unreachable")


def run_one(item: Item, task: str, lines: list[dict[str, Any]], shuffle: int | None, runner: str, out) -> None:
    covered = any(item.hit((l["box"][0] + l["box"][2]) / 2, (l["box"][1] + l["box"][3]) / 2) for l in lines)
    common = {"id": item.id, "runner": runner, "covered": covered, "n_options": min(len(lines), MAX_OPTIONS), "task": task}
    if not lines:
        with _write_lock:
            write_pred(out, x=None, y=None, latency_s=0, abstain=True, listed=0.0, **common)
        return
    body, by_id = build_request(item, task, lines, shuffle)
    try:
        reply, elapsed = ask(body)
        target, listed = reply["answers"]["target"], reply["answers"]["listed"]["noul"]
        box = by_id[target["choice"]]["box"]
        first = next(iter(body["questions"]["target"]["criteria"]))
        with _write_lock:
            write_pred(
                out,
                x=(box[0] + box[2]) / 2,
                y=(box[1] + box[3]) / 2,
                latency_s=elapsed,
                confidence=target["confidence"],
                listed=listed,
                chosen_text=by_id[target["choice"]]["text"],
                chose_first=target["choice"] == first,
                input_tokens=reply["usage"]["input_tokens"],
                **common,
            )
    except Exception as e:  # one bad item must not stop a paid run; the error is in the file
        with _write_lock:
            write_pred(out, x=None, y=None, latency_s=0, error=f"{type(e).__name__}: {e}"[:300], **common)


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--set", required=True)
    p.add_argument("--level", default="accurate", choices=["accurate", "fast"])
    p.add_argument("--shuffle", type=int, help="seed; shuffles the options to size the first-option lean")
    p.add_argument("--absent", action="store_true", help="ask each screenshot for the task of another screenshot")
    p.add_argument("--workers", type=int, default=4)
    p.add_argument("--limit", type=int)
    a = p.parse_args()

    ocr = {r["image"]: r["lines"] for r in read_jsonl(set_dir(a.set) / "ocr" / f"{a.level}.jsonl")}
    runner = f"jev-text-{a.level}" + (f"-shuffle{a.shuffle}" if a.shuffle is not None else "") + ("-absent" if a.absent else "")
    out = pred_path(a.set, runner)
    seen = done_ids(out)
    everything = load_items(a.set)
    tasks = absent_tasks(everything) if a.absent else {i.id: i.instruction for i in everything}
    items = [i for i in everything if i.id not in seen][: a.limit]

    with ThreadPoolExecutor(a.workers) as pool:
        work = pool.map(lambda i: run_one(i, tasks[i.id], ocr[i.image.name], a.shuffle, runner, out), items)
        for n, _ in enumerate(work, 1):
            print(f"\r{runner}: {n}/{len(items)}", end="", flush=True)
    print()


if __name__ == "__main__":
    main()
