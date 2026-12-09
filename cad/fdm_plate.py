#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11,<3.13"
# dependencies = ["numpy"]
# ///
"""Bambu Studio project of the FDM print plate, with supports in the ring groove only.

    uv run cad/shell.py && uv run cad/fdm_plate.py

The ring groove opens toward the bed. Its ceiling is a ring 4.6 mm wide, and a slicer bridges
it in one direction, so near the two points where the bridge lines run along the ring they
cross the groove as chords up to 30 mm long. This script paints the groove ceiling as a support
enforcer and sets the supports to manual, so the groove is the only place that gets supports.

It writes `cad/out/print_plate.3mf`: the tray and the lid on one plate of a Bambu Lab P2S with a
0.4 mm nozzle, 0.20 mm Standard and Bambu PETG Basic. It slices that project with the Bambu
Studio command line, reads the G-code back and writes `cad/out/fdm_slice.md`. It exits with
status 1 when a check fails. Another printer: change the presets below, or the printer in
Bambu Studio; the painted faces stay.
"""
from __future__ import annotations

import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
STUDIO = Path(os.environ.get("BAMBU_STUDIO", "/Applications/BambuStudio.app/Contents/MacOS/BambuStudio"))
PROFILES = STUDIO.parent.parent / "Resources" / "profiles" / "BBL"
MACHINE = "Bambu Lab P2S 0.4 nozzle"
PROCESS = "0.20mm Standard @BBL P2S"
FILAMENT = "Bambu PETG Basic @BBL P2S 0.4 nozzle"
SUPPORT = {"enable_support": "1", "support_type": "normal(manual)", "support_on_build_plate_only": "1", "raft_first_layer_expansion": "0"}
ENFORCER = "4"   # value of the triangle attribute paint_supports for a support enforcer


def studio(*args, cwd):
    r = subprocess.run([str(STUDIO), *args], cwd=cwd, capture_output=True, text=True, timeout=600)
    res = json.loads((Path(cwd) / "result.json").read_text())
    if res.get("return_code", 0) != 0:
        sys.exit(f"Bambu Studio failed: {res.get('error_string')}\n{r.stdout[-2000:]}")


def groove(p):
    return (p["ring_cx"], p["ring_cy"], p["groove_id"] / 2, p["groove_od"] / 2, p["groove_depth"])


def paint(model_xml: str, offset, g) -> tuple[str, int]:
    """Mark the triangles of the groove ceiling as support enforcers. offset: object frame minus mesh frame."""
    cx, cy, ri, ro, zc = g
    v = np.array([[float(a) for a in m] for m in re.findall(r'<vertex x="([^"]+)" y="([^"]+)" z="([^"]+)"', model_xml)]) + offset
    n = 0

    def mark(m):
        nonlocal n
        a, b, c = (int(m.group(i)) for i in (1, 2, 3))
        t = v[[a, b, c]]
        normal = np.cross(t[1] - t[0], t[2] - t[0])
        r = math.hypot(*(t[:, :2].mean(axis=0) - (cx, cy)))
        if np.all(abs(t[:, 2] - zc) < 1e-3) and normal[2] < 0 and ri < r < ro:
            n += 1
            return f'<triangle v1="{a}" v2="{b}" v3="{c}" paint_supports="{ENFORCER}"/>'
        return m.group(0)

    xml = re.sub(r'<triangle v1="(\d+)" v2="(\d+)" v3="(\d+)"/>', mark, model_xml)
    return xml, n


def patch(src: Path, dst: Path, g):
    """Copy the project, painting the groove and switching the supports to manual.
    Returns the painted count and the card frame point at the mesh origin."""
    with zipfile.ZipFile(src) as zin:
        top = zin.read("3D/3dmodel.model").decode()
        offsets = {path: np.array([float(x) for x in tf.split()[9:12]])
                   for path, tf in re.findall(r'<component p:path="([^"]+)" objectid="\d+"[^>]*transform="([^"]+)"', top)}
        painted = 0
        with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
            for item in zin.infolist():
                data = zin.read(item.filename)
                if "/" + item.filename in offsets:
                    xml, k = paint(data.decode(), offsets["/" + item.filename], g)
                    painted += k
                    data = xml.encode()
                elif item.filename == "Metadata/project_settings.config":
                    cfg = json.loads(data)
                    cfg.update(SUPPORT)
                    data = json.dumps(cfg, indent=4).encode()
                zout.writestr(item, data)
    (centre,) = offsets.values()
    return painted, centre


def extrusions(gcode: str):
    """(layer z, feature, x0, y0, x1, y1) for every extruding move."""
    z, feat, x, y, out = 0.0, None, 0.0, 0.0, []
    for ln in gcode.splitlines():
        if ln.startswith("; Z_HEIGHT:"):
            z = round(float(ln.split(":")[1]), 2)
        elif ln.startswith("; FEATURE:"):
            feat = ln.split(":", 1)[1].strip()
        elif ln.startswith(("G1 ", "G0 ")):
            mx, my, me = (re.search(k + r"([-\d.]+)", ln) for k in ("X", "Y", "E"))
            nx = float(mx.group(1)) if mx else x
            ny = float(my.group(1)) if my else y
            if me and float(me.group(1)) > 0 and (nx, ny) != (x, y):
                out.append((z, feat, x, y, nx, ny))
            x, y = nx, ny
    return out


def main():
    if not STUDIO.exists():
        sys.exit(f"Bambu Studio not found at {STUDIO}; set BAMBU_STUDIO")
    p = json.loads((OUT / "params.json").read_text())
    g = groove(p)
    rows = []

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        # print_plate.stl holds the tray as modelled and the lid turned over beside it: one object, two bodies
        shutil.copy(OUT / "print_plate.stl", tmp / "print_plate.stl")
        settings = f"{PROFILES}/machine/{MACHINE}.json;{PROFILES}/process/{PROCESS}.json"
        studio("--orient", "0", "--arrange", "1", "--load-settings", settings, "--load-filaments", f"{PROFILES}/filament/{FILAMENT}.json",
               "--export-3mf", "base.3mf", "--outputdir", str(tmp), "print_plate.stl", cwd=tmp)
        painted, centre = patch(tmp / "base.3mf", OUT / "print_plate.3mf", g)
        rows.append(("Groove ceiling triangles painted as support enforcers", str(painted), "> 0", painted > 0))

        shutil.copy(OUT / "print_plate.3mf", tmp / "plate.3mf")
        studio("--slice", "0", "--export-3mf", "sliced.3mf", "--outputdir", str(tmp), "plate.3mf", cwd=tmp)
        with zipfile.ZipFile(tmp / "sliced.3mf") as z:
            gcode = z.read("Metadata/plate_1.gcode").decode()
            item = re.search(r'<item objectid="\d+"[^>]*transform="([^"]+)"', z.read("3D/3dmodel.model").decode()).group(1)

    moves = extrusions(gcode)
    # plate frame = card frame - mesh centre + the item's translation
    ox, oy = (float(v) - c for v, c in zip(item.split()[9:11], centre[:2]))
    cx, cy, ri, ro, zc = g
    cx, cy = cx + ox, cy + oy

    def radius(x, y):
        return math.hypot(x - cx, y - cy)

    def in_groove(m, margin=0.0):
        return all(ri - margin < radius(x, y) < ro + margin for x, y in ((m[2], m[3]), (m[4], m[5])))

    support = [m for m in moves if m[1] and m[1].startswith("Support")]
    def on_card(m):
        return any(0 < x - ox < p["X"] and 0 < y - oy < p["Y"] for x, y in ((m[2], m[3]), (m[4], m[5])))

    stray = [m for m in support if not in_groove(m, 0.4)]
    inside = [m for m in stray if on_card(m)]
    rows.append(("Support moves in the groove / elsewhere on the tray", f"{len(support) - len(stray)} / {len(inside)}", "> 0 / 0",
                 len(support) > len(stray) and not inside))
    rows.append(("Support moves on the bed beside the tray, first layer only", f"{len(stray) - len(inside)}",
                 "first layer", all(m[0] == min(x[0] for x in moves) for m in stray if m not in inside)))
    top = max((m[0] for m in support), default=0.0)
    rows.append(("Top layer of the support (groove ceiling at %.2f)" % zc, f"{top:.2f}", f"{zc - 0.25:.2f} .. {zc - 0.15:.2f}",
                 zc - 0.25 <= top <= zc - 0.15))

    # the support's top layer must reach round the whole ring: sample the groove centre line every 2 degrees
    rm = (ri + ro) / 2
    seg = np.array([(m[2], m[3], m[4], m[5]) for m in support if m[0] == top])
    miss = 0
    for k in range(180):
        a = math.radians(2 * k)
        q = np.array((cx + rm * math.cos(a), cy + rm * math.sin(a)))
        if len(seg) == 0:
            miss += 1
            continue
        a0, a1 = seg[:, :2], seg[:, 2:]
        t = np.clip(((q - a0) * (a1 - a0)).sum(1) / np.maximum(((a1 - a0) ** 2).sum(1), 1e-9), 0, 1)
        if np.min(np.linalg.norm(a0 + (a1 - a0) * t[:, None] - q, axis=1)) > 1.5:
            miss += 1
    rows.append(("Groove centre line without support within 1.5 mm, top support layer", f"{2 * miss} deg of 360", "0", miss == 0))

    est = re.search(r"; model printing time: ([^;\n]+)", gcode) or re.search(r"; estimated printing time[^=]*= ([^\n]+)", gcode)
    ok = all(r[3] for r in rows)
    lines = ["# FDM slice checks", "",
             f"Written by `cad/fdm_plate.py` from a slice of `print_plate.3mf` by the Bambu Studio command line: {MACHINE}, {PROCESS}, {FILAMENT}.",
             f"Supports: {', '.join(f'{k} = {v}' for k, v in SUPPORT.items())}. Estimated print time: {est.group(1).strip() if est else 'not in the G-code'}.",
             "", "| Check | Value | Limit | Result |", "|---|---|---|---|"]
    lines += [f"| {n} | {v} | {lim} | {'pass' if k else '**FAIL**'} |" for n, v, lim, k in rows]
    lines += ["", f"{sum(r[3] for r in rows)} of {len(rows)} pass."]
    (OUT / "fdm_slice.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines[2:]))
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
