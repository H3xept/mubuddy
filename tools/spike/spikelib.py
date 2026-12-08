"""File formats that every script of the spike shares.

A *set* is a folder `tools/spike/data/<set>/`:

    items.jsonl        one target per line (see `Item`)
    images/            the screenshots that the items name
    ocr/<level>.jsonl  the text lines that Vision read from each image (written by ocr.swift)
    pred/<runner>.jsonl  one answer per item from one model (see `write_pred`)

All coordinates are pixels of the original image, with the origin at the top left.
`data/` is not in git: it holds screenshots of a real phone and downloaded test sets.
"""

from __future__ import annotations

import json
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterator

ROOT = Path(__file__).resolve().parent
DATA = ROOT / "data"


@dataclass(frozen=True)
class Item:
    """One target: a sentence that names one thing on one screenshot, and the box that holds it."""

    id: str
    image: Path  # absolute
    width: int
    height: int
    instruction: str
    bbox: tuple[float, float, float, float]  # left, top, right, bottom
    kind: str  # "text" or "icon"
    source: str  # "screenspot-v2" or "ours"
    app: str | None = None

    def hit(self, x: float, y: float) -> bool:
        left, top, right, bottom = self.bbox
        return left <= x <= right and top <= y <= bottom


def set_dir(set_name: str) -> Path:
    return DATA / set_name


def load_items(set_name: str) -> list[Item]:
    base = set_dir(set_name)
    items = []
    with open(base / "items.jsonl") as f:
        for line in f:
            if not line.strip():
                continue
            r = json.loads(line)
            items.append(
                Item(
                    id=r["id"],
                    image=base / r["image"],
                    width=r["width"],
                    height=r["height"],
                    instruction=r["instruction"],
                    bbox=tuple(r["bbox"]),
                    kind=r["kind"],
                    source=r["source"],
                    app=r.get("app"),
                )
            )
    return items


def absent_tasks(items: list[Item]) -> dict[str, str]:
    """Map each item id to the instruction of an item on another screenshot, from another app when known.

    The pairing depends only on the item ids, so a rerun asks the same questions. A borrowed instruction can
    by chance name an element that this screenshot also has ("back"); the share of such pairs is not known.
    """
    ordered = sorted(items, key=lambda i: i.id)
    n = len(ordered)
    tasks: dict[str, str] = {}
    for k, item in enumerate(ordered):
        others = [ordered[(k + n // 2 + j) % n] for j in range(n)]
        other_image = [o for o in others if o.image != item.image]
        other_app = [o for o in other_image if item.app and o.app and o.app != item.app]
        tasks[item.id] = (other_app or other_image)[0].instruction
    return tasks


def read_jsonl(path: Path) -> Iterator[dict[str, Any]]:
    if not path.exists():
        return
    with open(path) as f:
        for line in f:
            if line.strip():
                yield json.loads(line)


def pred_path(set_name: str, runner: str) -> Path:
    path = set_dir(set_name) / "pred" / f"{runner}.jsonl"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def done_ids(path: Path) -> set[str]:
    """Ids that already have an answer without an error, so that a second run continues the first."""
    return {r["id"] for r in read_jsonl(path) if not r.get("error")}


def write_pred(
    path: Path,
    *,
    id: str,
    runner: str,
    x: float | None,
    y: float | None,
    latency_s: float,
    confidence: float | None = None,
    abstain: bool = False,
    raw: Any = None,
    error: str | None = None,
    **extra: Any,
) -> None:
    """Append one answer. `x`, `y` are the tap point in pixels of the original image, or None.

    `abstain` is true when the model said that the target is not on the screen.
    `extra` holds what only one runner knows, e.g. the probabilities of a Choice.
    """
    record = {
        "id": id,
        "runner": runner,
        "x": x,
        "y": y,
        "abstain": abstain,
        "confidence": confidence,
        "latency_s": round(latency_s, 4),
        "raw": raw,
        "error": error,
        **extra,
    }
    with open(path, "a") as f:
        f.write(json.dumps(record, ensure_ascii=False) + "\n")


def typesafe_key() -> str:
    """The TypeSafe key: `TYPESAFE_API_KEY`, else the key that the `jevgrep` tool stores."""
    key = os.environ.get("TYPESAFE_API_KEY")
    if key:
        return key
    stored = Path.home() / ".config/jevgrep/credentials.json"
    return json.loads(stored.read_text())["apiKey"]


def openrouter_key() -> str:
    return os.environ["OPENROUTER_API_KEY"]
