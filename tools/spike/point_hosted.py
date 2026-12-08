#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow>=10", "requests[socks]>=2.31"]
# ///
"""Ask a hosted vision model, through OpenRouter, for the tap point of each item of a set.

    uv run tools/spike/point_hosted.py --set ssv2-ios --model google/gemini-3.8-flash [--limit N] [--workers 4] [--max-edge PX]

The answers go to `data/<set>/pred/<runner>.jsonl`, where the runner is the model id with `/` replaced by
`__`. A second run skips the ids that already have an answer without an error, so it continues the first.
The five planner candidates are the models we measure: how well each points and how long one call takes.
So the answer is a small JSON object, and reasoning is at the lowest effort.

`OPENROUTER_BASE_URL` (default `https://openrouter.ai/api/v1`) sets the endpoint. A proxy comes from the
standard `HTTPS_PROXY` variable, which `requests` reads by itself.

Each vendor has its own coordinate convention, and a wrong one shows as a systematic offset or scale error:

| Model                              | Asks for                   | Image sent                                        | Source | Checked |
| ---------------------------------- | -------------------------- | ------------------------------------------------- | ------ | ------- |
| google/gemini-3.8-flash            | `[y, x]` normalised 0-1000 | original size                                     | [1] | not run |
| anthropic/claude-sonnet-5.5        | `x, y` pixels of the image | pre-resized to the high-resolution tier limits    | [2] | not run |
| anthropic/claude-haiku-5.5         | `x, y` pixels of the image | pre-resized to the high-resolution tier limits    | [2] | not run |
| openai/gpt-6.2-sol                 | `x, y` pixels of the image | pre-resized to 2048 px and 2,500 patches, `original` detail | [3] | not run |
| openai/gpt-6-luna                  | `x, y` pixels of the image | pre-resized to 2048 px and 2,500 patches, `original` detail | [3] | not run |
| qwen/qwen3-vl-235b-a22b-instruct   | `[x, y]` normalised 0-1000 | original size                                     | [4] | all 238 |
| qwen/qwen2.5-vl-72b-instruct       | `x, y` pixels of the image | pre-resized to multiples of 28 px, 1 MP at most   | [5] | all 238 |
| qwen/qwen4-35b-a3b                 | `[x, y]` normalised 0-1000 | original size                                     | trial | 19/20 against 8/20 in pixels |
| z-ai/glm-5.4                       | `[x, y]` normalised 0-1000 | original size                                     | trial | 18/19 against 19/20 in pixels |
| moonshotai/kimi-k3.1-pro           | `[x, y]` normalised 0-1000 | original size                                     | trial | 19/20 against 19/20 in pixels |
| x-ai/grok-4.7                      | `x, y` pixels of the image | original size                                     | trial | 18/20 against 12/20 normalised |

"not run": OpenRouter refuses these models from the network of the spike (403, region), so the choice rests
on the documentation alone. "trial": no vendor document gives the convention, so `--coords` asked the first
20 targets of `ssv2-ios` in both conventions, and the table keeps the one with more hits. Those 20 targets
are all on landscape iPad screenshots.

- Gemini is trained to point as `[y, x]` normalised to 0-1000, y first, whatever the image size, so the
  size of the image does not matter for the answer.
- Claude answers in pixels of the image it processed, and works badly with normalised coordinates. Claude
  4.7 and later resize an image to 2,576 px on the long edge and 4,784 visual tokens of 28x28 px. We
  resize with Anthropic's reference function first, so the image we send is the image Claude sees, and
  scale the answer back.
- OpenAI's computer-use guide asks for `detail: "original"` and pixel coordinates of the screenshot, and
  for a downscale with a remap when the image is large. The sizing table does not list these two models,
  so we fit every image inside the strictest listed `high` rule (2048 px, 2,500 patches of 32x32 px),
  which no listed rule resizes further, and scale the answer back.
- Qwen3-VL points as `[x, y]` on a relative 0-1000 grid, x first. Qwen2.5-VL answers in pixels of the
  image after its own resize to multiples of 28 px; we do that resize first, within a 1 MP limit that is
  below any server limit we know of, and scale the answer back.

The image goes as JPEG (quality 85), like the frames of the phone, which also keeps the upload small.

[1] https://ai.google.dev/gemini-api/docs/image-understanding (object detection, 0-1000) and
    https://aistudio.google.com/docs/robotics-spatial ("points are in [y, x] format normalized to 0-1000")
[2] https://platform.claude.com/docs/en/build-with-claude/vision-coordinates and
    https://platform.claude.com/docs/en/build-with-claude/vision (resolution tiers)
[3] https://developers.openai.com/api/docs/guides/images-vision (model sizing behavior) and
    https://developers.openai.com/api/docs/guides/tools-computer-use-integration (capture screenshots)
[4] https://github.com/QwenLM/Qwen3-VL/issues/1560 (maintainer: "relative 1000x1000 grid ... [x, y]")
[5] https://qwenlm.github.io/blog/qwen2.5-vl/ ("actual size scale of the image, without ... normalization")
"""

from __future__ import annotations

import argparse
import base64
import io
import json
import math
import os
import re
import statistics
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, replace
from typing import Any, Callable

import requests
from PIL import Image

from spikelib import Item, done_ids, load_items, openrouter_key, pred_path, read_jsonl, write_pred

URL = os.environ.get("OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1").rstrip("/") + "/chat/completions"
JPEG_QUALITY = 85
ATTEMPTS = 4
MAX_TOKENS = 120


def claude_size(width: int, height: int, max_edge: int = 2576, max_tokens: int = 4784) -> tuple[int, int]:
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
        h, w = claude_size(height, width, max_edge, max_tokens)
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


def openai_size(width: int, height: int, max_edge: int = 2048, max_patches: int = 2500) -> tuple[int, int]:
    """The largest size within 2048 px and 2,500 patches of 32x32 px: no listed OpenAI rule resizes it again."""
    scale = min(1.0, max_edge / max(width, height))
    w, h = width * scale, height * scale
    while math.ceil(w / 32) * math.ceil(h / 32) > max_patches:
        scale *= 0.99
        w, h = width * scale, height * scale
    return max(int(w), 1), max(int(h), 1)


def qwen25_size(width: int, height: int, max_pixels: int = 1280 * 28 * 28) -> tuple[int, int]:
    """Qwen2.5-VL's own `smart_resize`: both sides a multiple of 28 px, at most `max_pixels`."""
    w, h = max(28, round(width / 28) * 28), max(28, round(height / 28) * 28)
    if w * h > max_pixels:
        beta = math.sqrt(width * height / max_pixels)
        w, h = math.floor(width / beta / 28) * 28, math.floor(height / beta / 28) * 28
    return w, h


@dataclass(frozen=True)
class Convention:
    # "pixel": x, y in pixels of the image sent; "norm1000_yx" or "norm1000_xy": a point on a 0-1000 grid
    coords: str
    fit: Callable[[int, int], tuple[int, int]] | None  # size to send, or None for the original size
    text_first: bool  # Gemini wants the text before a single image; the others the image first
    reasoning: dict[str, Any] | None  # None: the model does not reason, so the request leaves it out
    detail: str | None = None
    max_tokens: int = MAX_TOKENS  # a model that must reason needs room for its reasoning before the answer


MODELS: dict[str, Convention] = {
    "google/gemini-3.8-flash": Convention("norm1000_yx", None, True, {"effort": "minimal"}),
    "anthropic/claude-sonnet-5.5": Convention("pixel", claude_size, False, {"enabled": False}),
    "anthropic/claude-haiku-5.5": Convention("pixel", claude_size, False, {"enabled": False}),
    "openai/gpt-6.2-sol": Convention("pixel", openai_size, False, {"effort": "none"}, "original"),
    "openai/gpt-6-luna": Convention("pixel", openai_size, False, {"effort": "none"}, "original"),
    "qwen/qwen3-vl-235b-a22b-instruct": Convention("norm1000_xy", None, False, None),
    "qwen/qwen2.5-vl-72b-instruct": Convention("pixel", qwen25_size, False, None),
    # Served from every region. No vendor document gives their convention: `--coords` tried both on 20 targets.
    "qwen/qwen4-35b-a3b": Convention("norm1000_xy", None, False, {"enabled": False}),
    "z-ai/glm-5.4": Convention("norm1000_xy", None, False, {"effort": "low"}, max_tokens=1500),
    "moonshotai/kimi-k3.1-pro": Convention("norm1000_xy", None, False, {"enabled": False}),
    "x-ai/grok-4.7": Convention("pixel", None, False, None),
}


def prompt(instruction: str, conv: Convention, width: int, height: int) -> str:
    head = (
        "This is a screenshot of an iPhone or iPad. Find the one element to tap for this instruction:\n"
        f"{instruction}\n\n"
    )
    # Every convention answers with a "point" list: grounding models are trained on that shape, and
    # Qwen2.5-VL broke a separate "x" and "y" into lists.
    if conv.coords == "pixel":
        order = "x, y"
        where = (
            f"The image is {width} x {height} pixels. Give the tap point at the centre of the element as [x, y] "
            f"in pixel coordinates of this image: x from 0 at the left to {width}, y from 0 at the top to {height}.\n"
        )
    else:
        order = "y, x" if conv.coords == "norm1000_yx" else "x, y"
        where = f"Give the tap point at the centre of the element as [{order}], normalized to 0-1000.\n"
    return (
        head
        + where
        + f'Answer with JSON only: {{"found": true, "point": [<{order[0]}>, <{order[-1]}>]}}.\n'
        + 'If the element is not on the screen, answer {"found": false}.'
    )


def encode(item: Item, conv: Convention, max_edge: int | None) -> tuple[str, int, int]:
    """The JPEG data URL to send, and its size in pixels."""
    with Image.open(item.image) as im:
        im = im.convert("RGB")
    w, h = im.size
    if max_edge and max(w, h) > max_edge:
        s = max_edge / max(w, h)
        w, h = max(round(w * s), 1), max(round(h * s), 1)
    if conv.fit:
        w, h = conv.fit(w, h)
    if (w, h) != im.size:
        im = im.resize((w, h), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, "JPEG", quality=JPEG_QUALITY)
    return "data:image/jpeg;base64," + base64.b64encode(buf.getvalue()).decode(), w, h


def parse(text: str) -> dict[str, Any]:
    match = re.search(r"\{.*\}", text, re.S)
    if not match:
        raise ValueError("no JSON object in the answer")
    return json.loads(match.group(0))


_local = threading.local()


def session() -> requests.Session:
    # One session per worker keeps its TLS connection warm, as a loop that calls the model often would.
    if not hasattr(_local, "s"):
        _local.s = requests.Session()
        _local.s.headers["Authorization"] = f"Bearer {openrouter_key()}"
    return _local.s


def ask(model: str, conv: Convention, item: Item, max_edge: int | None) -> dict[str, Any]:
    """One answer as keyword arguments of `write_pred`, in pixels of the original image."""
    url, w, h = encode(item, conv, max_edge)
    image: dict[str, Any] = {"type": "image_url", "image_url": {"url": url}}
    if conv.detail:
        image["image_url"]["detail"] = conv.detail
    text = {"type": "text", "text": prompt(item.instruction, conv, w, h)}
    body: dict[str, Any] = {
        "model": model,
        "messages": [{"role": "user", "content": [text, image] if conv.text_first else [image, text]}],
        "max_tokens": conv.max_tokens,
        "temperature": 0,
        "usage": {"include": True},
    }
    if conv.reasoning is not None:
        body["reasoning"] = conv.reasoning
    last = ""
    for attempt in range(ATTEMPTS):
        t0 = time.monotonic()
        try:
            r = session().post(URL, json=body, timeout=120)
            latency = time.monotonic() - t0
        except requests.RequestException as e:
            last = f"{type(e).__name__}: {e}"
            time.sleep(2**attempt)
            continue
        if r.status_code == 429 or r.status_code >= 500:
            last = f"HTTP {r.status_code}: {r.text[:300]}"
            time.sleep(2**attempt * 2)
            continue
        try:
            data = r.json()
        except ValueError:
            last = f"HTTP {r.status_code}: not JSON: {r.text[:300]}"
            time.sleep(2**attempt)
            continue
        if r.status_code != 200 or "choices" not in data:
            # A request error (4xx) repeats on a retry; a missing answer with status 200 may not.
            last = f"HTTP {r.status_code}: {json.dumps(data)[:300]}"
            if 400 <= r.status_code < 500:
                break
            time.sleep(2**attempt)
            continue
        answer = data["choices"][0]["message"].get("content") or ""
        raw = {
            "text": answer,
            "usage": data.get("usage"),
            "provider": data.get("provider"),
            "sent": [w, h],
            "coords": conv.coords,
        }
        try:
            obj = parse(answer)
            if not obj.get("found", True):
                return {"x": None, "y": None, "abstain": True, "latency_s": latency, "raw": raw}
            a, b = obj["point"]
            px, py = (float(b), float(a)) if conv.coords == "norm1000_yx" else (float(a), float(b))
            if conv.coords == "pixel":
                x, y = px * item.width / w, py * item.height / h
            else:
                x, y = px / 1000 * item.width, py / 1000 * item.height
        except (ValueError, KeyError, TypeError) as e:
            return {"x": None, "y": None, "latency_s": latency, "raw": raw, "error": f"parse: {e}"}
        return {"x": round(x, 1), "y": round(y, 1), "latency_s": latency, "raw": raw}
    return {"x": None, "y": None, "latency_s": 0.0, "error": last}


def summary(set_name: str, runner: str, items: list[Item]) -> str:
    """A quick check of the file: hit rates, abstains, latency, tokens and cost of the answers without an error."""
    by_id = {it.id: it for it in items}
    rows = {r["id"]: r for r in read_jsonl(pred_path(set_name, runner)) if not r.get("error") and r["id"] in by_id}
    errors = len(items) - len(rows)

    def rate(kind: str | None) -> str:
        sel = [r for r in rows.values() if kind is None or by_id[r["id"]].kind == kind]
        hits = sum(1 for r in sel if r["x"] is not None and by_id[r["id"]].hit(r["x"], r["y"]))
        return f"{hits}/{len(sel)} = {hits / len(sel):.1%}" if sel else "-"

    lat = sorted(r["latency_s"] for r in rows.values())
    usage = [(r.get("raw") or {}).get("usage") or {} for r in rows.values()]
    tokens = [u.get("prompt_tokens", 0) for u in usage]
    cost = sum(u.get("cost") or 0 for u in usage)
    p90 = lat[min(len(lat) - 1, math.ceil(0.9 * len(lat)) - 1)] if lat else 0
    return "\n".join(
        [
            f"{runner}: {len(rows)} answers, {errors} missing or with an error",
            f"  hit all {rate(None)}, text {rate('text')}, icon {rate('icon')}",
            f"  abstain {sum(1 for r in rows.values() if r['abstain'])}",
            f"  latency median {statistics.median(lat) if lat else 0:.2f} s, p90 {p90:.2f} s",
            f"  mean prompt tokens {statistics.mean(tokens) if tokens else 0:.0f}, cost {cost:.4f} USD",
        ]
    )


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--set", required=True)
    ap.add_argument("--model", required=True, choices=sorted(MODELS))
    ap.add_argument("--limit", type=int, help="answer only the first N items of the set")
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--max-edge", type=int, help="downscale the long edge to this many pixels first")
    ap.add_argument("--coords", choices=["pixel", "norm1000_xy", "norm1000_yx"], help="try another convention; the runner name gets it as a suffix")
    args = ap.parse_args()

    conv = MODELS[args.model]
    runner = args.model.replace("/", "__")
    if args.coords:
        conv = replace(conv, coords=args.coords, fit=None)
        runner += f"@{args.coords}"
    items = load_items(args.set)[: args.limit]
    path = pred_path(args.set, runner)
    done = done_ids(path)
    todo = [it for it in items if it.id not in done]
    print(f"{runner}: {len(todo)} to ask, {len(items) - len(todo)} done")

    with ThreadPoolExecutor(args.workers) as pool:
        futures = {pool.submit(ask, args.model, conv, it, args.max_edge): it for it in todo}
        for n, fut in enumerate(as_completed(futures), 1):
            it = futures[fut]
            ans = fut.result()
            write_pred(path, id=it.id, runner=runner, **ans)
            mark = "error" if ans.get("error") else "abstain" if ans.get("abstain") else (
                "hit" if it.hit(ans["x"], ans["y"]) else "miss"
            )
            print(f"[{n}/{len(todo)}] {it.id} {mark} {ans['latency_s']:.2f}s {ans.get('error') or ''}", flush=True)

    print(summary(args.set, runner, items))


if __name__ == "__main__":
    main()
