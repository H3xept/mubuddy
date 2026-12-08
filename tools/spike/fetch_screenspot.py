#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["remotezip>=0.12", "pillow>=10", "requests>=2.31"]
# ///
"""Fetch the iPhone part of ScreenSpot-v2 into `data/ssv2-ios/`.

ScreenSpot-v2 (Apache-2.0) labels 238 targets on 110 iOS screenshots. This is the public check of the
spike: every model has a published score on the whole mobile split, so a wrong setup shows here first.

The images sit in one 1.3 GB zip. The script reads only the iOS files from it, with HTTP range requests.

    uv run tools/spike/fetch_screenspot.py
"""

from __future__ import annotations

import json

import requests
from PIL import Image
from remotezip import RemoteZip

from spikelib import set_dir

BASE = "https://huggingface.co/datasets/OS-Copilot/ScreenSpot-v2/resolve/main"


def main() -> None:
    out = set_dir("ssv2-ios")
    images = out / "images"
    images.mkdir(parents=True, exist_ok=True)

    rows = requests.get(f"{BASE}/screenspot_mobile_v2.json", timeout=60).json()
    rows = [r for r in rows if r["data_source"] == "ios"]
    wanted = sorted({r["img_filename"] for r in rows})

    missing = [name for name in wanted if not (images / name).exists()]
    if missing:
        with RemoteZip(f"{BASE}/screenspotv2_image.zip") as z:
            by_name = {info.filename.rsplit("/", 1)[-1]: info for info in z.infolist()}
            for i, name in enumerate(missing, 1):
                (images / name).write_bytes(z.read(by_name[name]))
                print(f"\r{i}/{len(missing)} images", end="", flush=True)
        print()

    sizes = {name: Image.open(images / name).size for name in wanted}
    with open(out / "items.jsonl", "w") as f:
        for n, r in enumerate(rows):
            x, y, w, h = r["bbox"]  # ScreenSpot-v2 stores left, top, width, height
            width, height = sizes[r["img_filename"]]
            f.write(
                json.dumps(
                    {
                        "id": f"ssv2-ios-{n:03d}",
                        "image": f"images/{r['img_filename']}",
                        "width": width,
                        "height": height,
                        "instruction": r["instruction"],
                        "bbox": [x, y, x + w, y + h],
                        "kind": r["data_type"],
                        "source": "screenspot-v2",
                    }
                )
                + "\n"
            )
    print(f"{len(rows)} targets on {len(wanted)} images in {out}")


if __name__ == "__main__":
    main()
