"""Bake the showcase's dark-stage images into flat pictures.

The renders sit on the slide's ink background with a `lighten` blend and faded edges. PDF
viewers flatten blend modes and CSS masks differently (macOS Preview draws them as black boxes),
so the blend and the fades are computed here and the slide gets a plain opaque image.

Each entry reproduces the CSS box: object-fit cover/contain, object-position, the fade mask.
Output: cad/deck/src/img/<name>.jpg, at source resolution, the box's aspect ratio.
"""
import pathlib

import numpy as np
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[1]  # cad/
OUT = ROOT / "deck/src/img"
INK = np.array([0x0E, 0x0F, 0x12], np.float32)

# name: (render, box w, box h, fit, object-position x %, y %, fades)
# A fade is (edge, start, end) in fractions of the box: transparent at `start`, opaque from `end`,
# measured from that edge. Several fades multiply (CSS mask-composite: intersect).
SHOTS = {
    "cover": ("hero", 1360, 850, "cover", 50, 50, [("left", 0, .20), ("top", 0, .14)]),
    "phone": ("phone", 1920, 1080, "cover", 50, 50, []),
    "inside": ("exploded_dark", 1240, 930, "contain", 50, 50, [("left", .05, .21), ("bottom", 0, .24)]),
    "hack": ("macro", 900, 1080, "cover", 70, 50, [("right", 0, .16)]),
    "ear": ("ports", 1120, 1080, "cover", 55, 50, [("left", 0, .22), ("bottom", 0, .16)]),
    "build": ("open", 1200, 1080, "cover", 22, 50, [("left", 0, .22)]),
    "close": ("hero", 1800, 1500, "cover", 40, 50, [("left", 0, .22)]),
}

# Overlapping images become one picture: name: (canvas left, top, w, h in slide px, [(shot, left, top)]).
# Later layers lighten over earlier ones, as they did on the slide.
GROUPS = {
    "remix": (700, 0, 1220, 1030, [
        (("hero_bone", 1220, 700, "cover", 50, 45, [("left", 0, .22)]), 700, 0),
        (("ring_side", 800, 470, "cover", 50, 55, [("left", 0, .22)]), 1120, 560),
    ]),
}
PX = 2  # canvas pixels per slide px for groups


def ramp(n, start, end):
    t = (np.arange(n, dtype=np.float32) + .5) / n
    return np.clip((t - start) / (end - start), 0, 1)


def bake(src, bw, bh, fit, px, py, fades):
    img = np.asarray(Image.open(ROOT / f"render/out/{src}.png").convert("RGB"), np.float32)
    ih, iw = img.shape[:2]
    if fit == "cover":
        # crop the source to the box aspect, positioned like object-position
        if iw / ih > bw / bh:
            cw = round(ih * bw / bh)
            x0 = round((iw - cw) * px / 100)
            img = img[:, x0:x0 + cw]
        else:
            ch = round(iw * bh / bw)
            y0 = round((ih - ch) * py / 100)
            img = img[y0:y0 + ch]
    else:
        # pad the source with ink to the box aspect, centred
        if iw / ih > bw / bh:
            ch = round(iw * bh / bw)
            pad = np.broadcast_to(INK, (ch, iw, 3)).copy()
            y0 = (ch - ih) // 2
            pad[y0:y0 + ih] = img
        else:
            cw = round(ih * bw / bh)
            pad = np.broadcast_to(INK, (ih, cw, 3)).copy()
            x0 = (cw - iw) // 2
            pad[:, x0:x0 + iw] = img
        img = pad
    h, w = img.shape[:2]
    a = np.ones((h, w), np.float32)
    for edge, start, end in fades:
        if edge in ("left", "right"):
            r = ramp(w, start, end)
            a *= (r if edge == "left" else r[::-1])[None, :]
        else:
            r = ramp(h, start, end)
            a *= (r if edge == "top" else r[::-1])[:, None]
    return img, a


def over(base, img, a):
    """mix-blend-mode: lighten, masked by alpha a."""
    return base + (np.maximum(img, base) - base) * a[..., None]


def to_image(arr):
    return Image.fromarray(np.clip(arr + .5, 0, 255).astype(np.uint8))


def resized(arr, w, h):
    return np.asarray(Image.fromarray(arr.astype(np.float32)).resize((w, h), Image.LANCZOS), np.float32) \
        if arr.ndim == 2 else np.asarray(to_image(arr).resize((w, h), Image.LANCZOS), np.float32)


def main():
    OUT.mkdir(exist_ok=True)
    for name, spec in SHOTS.items():
        img, a = bake(*spec)
        to_image(over(np.broadcast_to(INK, img.shape), img, a)).save(OUT / f"{name}.jpg", quality=90, optimize=True)
    for name, (gx, gy, gw, gh, layers) in GROUPS.items():
        canvas = np.broadcast_to(INK, (gh * PX, gw * PX, 3)).astype(np.float32)
        for spec, x, y in layers:
            img, a = bake(*spec)
            w, h = spec[1] * PX, spec[2] * PX
            x0, y0 = (x - gx) * PX, (y - gy) * PX
            sub = canvas[y0:y0 + h, x0:x0 + w]
            canvas[y0:y0 + h, x0:x0 + w] = over(sub, resized(img, w, h)[:sub.shape[0], :sub.shape[1]],
                                                resized(a, w, h)[:sub.shape[0], :sub.shape[1]])
        to_image(canvas).save(OUT / f"{name}.jpg", quality=90, optimize=True)


if __name__ == "__main__":
    main()
