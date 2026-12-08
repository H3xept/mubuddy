#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow", "numpy"]
# ///
"""Build the deck: inline every local image and stylesheet of cad/deck/src/<name>.html and
print the result to PDF with headless Chrome.

    uv run cad/deck/build.py [name ...]      (default: every src/*.html)

Outputs cad/deck/<name>.html (self-contained) and cad/deck/<name>.pdf. The page size comes
from the document's own `@page` rule. The images come from `cad/render/out`: render first.
"""
import base64
import io
import mimetypes
import os
import pathlib
import re
import subprocess
import sys

from PIL import Image

import bake

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE / "src"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
MAX_W = 2200  # px; wider images are scaled down before embedding


# Grey box used for an image that does not exist yet (only with ALLOW_MISSING=1).
PLACEHOLDER = "data:image/svg+xml;base64," + base64.b64encode(
    b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1600 1000"><rect width="1600" height="1000" '
    b'fill="#c9c7c0"/><path d="M0 0L1600 1000M1600 0L0 1000" stroke="#8a8c91" stroke-width="3"/></svg>').decode()


def data_uri(path: pathlib.Path) -> str:
    if path.suffix.lower() in (".png", ".jpg", ".jpeg"):
        im = Image.open(path)
        if im.width > MAX_W:
            im = im.resize((MAX_W, round(im.height * MAX_W / im.width)), Image.LANCZOS)
        buf = io.BytesIO()
        alpha = im.mode in ("RGBA", "LA") and im.getchannel("A").getextrema()[0] < 255
        if alpha:
            im.save(buf, "PNG", optimize=True)
            mime = "image/png"
        else:
            im.convert("RGB").save(buf, "JPEG", quality=88, optimize=True)
            mime = "image/jpeg"
        data = buf.getvalue()
    else:
        data = path.read_bytes()
        mime = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
    return f"data:{mime};base64,{base64.b64encode(data).decode()}"


def inline(html: str, base: pathlib.Path) -> str:
    missing = []

    def sub(m):
        ref = m.group(2)
        if re.match(r"(data:|https?:|#)", ref):
            return m.group(0)
        p = (base / ref).resolve()
        if not p.is_file():
            missing.append(ref)
            return m.group(1) + PLACEHOLDER + m.group(3)
        return m.group(1) + data_uri(p) + m.group(3)

    def css(m):
        p = (base / m.group(1)).resolve()
        return "<style>\n" + p.read_text() + "\n</style>"

    html = re.sub(r"""<link\b[^>]*\brel=["']stylesheet["'][^>]*\bhref=["']([^"':]+)["'][^>]*>""", css, html)
    html = re.sub(r"""(<img\b[^>]*?\bsrc=["'])([^"']+)(["'])""", sub, html)
    html = re.sub(r"""(url\(["']?)([^"')]+)(["']?\))""", sub, html)
    if missing and not os.environ.get("ALLOW_MISSING"):
        sys.exit(f"missing images: {missing}")
    if missing:
        print(f"PLACEHOLDERS for missing images: {missing}")
    return html


def build(name: str):
    if name == "showcase":
        bake.main()  # flat dark-stage images from cad/render/out
    src = SRC / f"{name}.html"
    out_html = HERE / f"{name}.html"
    out_pdf = HERE / f"{name}.pdf"
    out_html.write_text(inline(src.read_text(), SRC))
    subprocess.run(
        [CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer", "--virtual-time-budget=4000",
         f"--print-to-pdf={out_pdf}", out_html.as_uri()],
        check=True, capture_output=True, timeout=180)
    print(f"{name}: {out_html.stat().st_size / 1e6:.1f} MB html, {out_pdf.stat().st_size / 1e6:.1f} MB pdf")


if __name__ == "__main__":
    names = sys.argv[1:] or sorted(p.stem for p in SRC.glob("*.html"))
    for n in names:
        build(n)
