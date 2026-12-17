#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11,<3.13"
# dependencies = ["numpy"]
# ///
"""Bambu Studio print project and actual sliced-toolpath checks.

    uv run cad/shell.py && uv run cad/fdm_plate.py

The latest square has no supports or pause: its ring and internal cover install after printing.
Earlier sealed versions retain their insertion-pause workflow.
Historical versions have an external groove that opens toward the bed. Its ceiling is a ring
4.6 mm wide, and a slicer bridges it in one direction, so near the two points where the bridge lines run along the ring they
cross the groove as chords up to 30 mm long. This script paints the groove ceiling as a support
enforcer and sets the supports to manual, so the groove is the only place that gets supports.

It writes `cad/out/print_plate.3mf`: all printed pieces on one plate of a Bambu Lab P2S with a
0.4 mm nozzle, 0.20 mm Standard and Bambu PETG Basic. It slices that project with the Bambu
Studio command line, reads the G-code back and writes `cad/out/fdm_slice.md`. It exits with
status 1 when a check fails. Another printer: change the presets below, or the printer in
Bambu Studio, then re-slice and check the skin and cover.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
import struct
import zlib
from types import SimpleNamespace
from pathlib import Path

import numpy as np
from mesh_render import mesh_image


def thumbnail(facets, faces):
    mesh = SimpleNamespace(triangles=facets["points"], face_normals=facets["normal"], faces=faces)
    pixels = (mesh_image({"plate": mesh}, ("plate",), {"plate": "#ddd5c4"}, 512, 512) * 255).astype(np.uint8)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = b''.join(b'\0' + row.tobytes() for row in pixels)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack(">2I5B", 512, 512, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))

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
    report = Path(cwd) / "result.json"
    report.unlink(missing_ok=True)
    r = subprocess.run([str(STUDIO), "--skip-useless-pick", "--min-save", *args],
                       cwd=cwd, capture_output=True, text=True, timeout=600)
    res = json.loads(report.read_text()) if report.exists() else {}
    if r.returncode != 0 or res.get("return_code", 0) != 0:
        sys.exit(f"Bambu Studio exited {r.returncode}: {res.get('error_string', 'no result report')}\n"
                 f"{r.stdout[-2000:]}\n{r.stderr[-2000:]}")


def preset(category, name):
    """Resolve Bambu's inherited presets and G-code includes before passing them to the CLI."""
    paths = {f.stem: f for f in (PROFILES / category).rglob("*.json")}

    def resolve(key, chain=()):
        if key in chain:
            raise ValueError(f"Preset inheritance cycle: {chain} -> {key}")
        data = json.loads(paths[key].read_text())
        out = resolve(data["inherits"], (*chain, key)) if data.get("inherits") else {}
        for include in data.get("include", []):
            out.update(resolve(include, (*chain, key)))
        out.update({k: v for k, v in data.items() if k not in ("inherits", "include")})
        return out

    return resolve(name)


def base_project(mesh_path, dst, config):
    """Package the exact STL in native 3MF, without the CLI's display-dependent thumbnail exporter."""
    raw = mesh_path.read_bytes()
    count = struct.unpack_from("<I", raw, 80)[0]
    if len(raw) != 84 + 50 * count:
        raise ValueError("Expected the binary STL exported by shell.py")
    facets = np.frombuffer(raw, dtype=np.dtype([("normal", "<f4", (3,)), ("points", "<f4", (3, 3)), ("attr", "<u2")]), offset=84)
    vertices, indices = np.unique(facets["points"].reshape(-1, 3), axis=0, return_inverse=True)
    faces = indices.reshape(-1, 3)
    lo, hi = vertices.min(axis=0), vertices.max(axis=0)
    bed = np.array([[float(v) for v in q.lower().split("x")] for q in config["printable_area"]])
    shift = (bed.min(axis=0) + bed.max(axis=0) - lo[:2] - hi[:2]) / 2
    header = ('<?xml version="1.0" encoding="UTF-8"?><model unit="millimeter" '
              'xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" '
              'xmlns:BambuStudio="http://schemas.bambulab.com/package/2021" '
              'xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06" requiredextensions="p">'
              '<metadata name="Application">BambuStudio-02.09.01.70</metadata>'
              '<metadata name="BambuStudio:3mfVersion">1</metadata>')
    mesh = header + '<resources><object id="1" type="model"><mesh><vertices>'
    mesh += ''.join(f'<vertex x="{x:.9g}" y="{y:.9g}" z="{z:.9g}"/>' for x, y, z in vertices)
    mesh += '</vertices><triangles>' + ''.join(f'<triangle v1="{a}" v2="{b}" v3="{c}"/>' for a, b, c in faces)
    mesh += '</triangles></mesh></object></resources><build/></model>'
    model = header + ('<resources><object id="2" type="model"><components>'
                      '<component p:path="/3D/Objects/object_1.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0"/>'
                      '</components></object></resources><build>')
    model += f'<item objectid="2" transform="1 0 0 0 1 0 0 0 1 {shift[0]:.9g} {shift[1]:.9g} 0" printable="1"/></build></model>'
    relation = 'http://schemas.openxmlformats.org/package/2006/relationships'
    png = thumbnail(facets, faces)
    with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr('[Content_Types].xml', '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
                   '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                   '<Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>'
                   '<Default Extension="config" ContentType="text/plain"/><Default Extension="xml" ContentType="application/xml"/>'
                   '<Default Extension="png" ContentType="image/png"/></Types>')
        z.writestr('_rels/.rels', f'<Relationships xmlns="{relation}"><Relationship Target="/3D/3dmodel.model" Id="rel-1" '
                   'Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>'
                   '<Relationship Target="/Metadata/plate_1.png" Id="rel-2" '
                   'Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/thumbnail"/></Relationships>')
        z.writestr('3D/_rels/3dmodel.model.rels', f'<Relationships xmlns="{relation}"><Relationship Target="/3D/Objects/object_1.model" '
                   'Id="rel-1" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>')
        z.writestr('3D/3dmodel.model', model)
        z.writestr('3D/Objects/object_1.model', mesh)
        z.writestr('Metadata/project_settings.config', json.dumps(config))
        z.writestr('Metadata/model_settings.config', '<config><object id="2"><metadata key="name" value="TESSERA print plate"/>'
                   '<metadata key="extruder" value="1"/><part id="1" subtype="normal_part"><metadata key="name" value="printed enclosure pieces"/>'
                   '<metadata key="matrix" value="1 0 0 0 0 1 0 0 0 0 1 0 0 0 0 1"/></part></object>'
                   '<plate><metadata key="plater_id" value="1"/><metadata key="thumbnail_file" value="Metadata/plate_1.png"/>'
                   '<metadata key="thumbnail_no_light_file" value="Metadata/plate_no_light_1.png"/>'
                   '<model_instance><metadata key="object_id" value="2"/>'
                   '<metadata key="instance_id" value="0"/><metadata key="identify_id" value="1"/></model_instance></plate></config>')
        z.writestr('Metadata/plate_1.png', png)
        z.writestr('Metadata/plate_no_light_1.png', png)
        z.writestr('Metadata/plate_1_small.png', png)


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


def patch(src: Path, dst: Path, g, embedded=False, inside=False):
    """Copy the project, adding either an insertion pause or external-groove support painting.
    Returns the painted count and the card frame point at the mesh origin."""
    with zipfile.ZipFile(src) as zin:
        top = zin.read("3D/3dmodel.model").decode()
        offsets = {path: np.array([float(x) for x in tf.split()[9:12]])
                   for path, tf in re.findall(r'<component p:path="([^"]+)" objectid="\d+"[^>]*transform="([^"]+)"', top)}
        painted = 0
        with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
            for item in zin.infolist():
                data = zin.read(item.filename)
                if "/" + item.filename in offsets and not (embedded or inside):
                    xml, k = paint(data.decode(), offsets["/" + item.filename], g)
                    painted += k
                    data = xml.encode()
                elif item.filename == "Metadata/project_settings.config":
                    cfg = json.loads(data)
                    cfg.update({"enable_support": "0", "layer_height": "0.2", "initial_layer_print_height": "0.2"}
                               if embedded or inside else SUPPORT)
                    data = json.dumps(cfg, indent=4).encode()
                zout.writestr(item, data)
            if embedded:
                # Bambu Studio's native pause event (PausePrint = 1), re-sliceable in the UI.
                # https://github.com/bambulab/BambuStudio/blob/master/src/libslic3r/Format/bbs_3mf.cpp
                pause_z = g[4] + 0.2
                zout.writestr("Metadata/custom_gcode_per_layer.xml", f'''<?xml version="1.0" encoding="UTF-8"?>
<custom_gcodes_per_layer><plate><plate_info id="1"/>
<layer top_z="{pause_z:.2f}" type="1" extruder="1" color="" extra="Insert magnet ring, phone-attracting side down" gcode="M400 U1"/>
<mode value="SingleExtruder"/></plate></custom_gcodes_per_layer>
''')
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


def deposition_components(segments, width):
    """Connected beads in an actual sliced layer, including overlap across adjacent paths."""
    if not segments:
        return 0
    lines = np.array(segments)
    parent = list(range(len(lines)))
    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    def cross(a, b):
        return a[..., 0] * b[..., 1] - a[..., 1] * b[..., 0]
    def point_distance(q, a, b):
        d = b - a
        t = np.clip(((q - a) * d).sum(axis=-1) / np.maximum((d * d).sum(axis=-1), 1e-12), 0, 1)
        return np.linalg.norm(q - a - t[..., None] * d, axis=-1)
    for i, (a, b) in enumerate(lines):
        others = lines[i + 1:]
        if not len(others):
            continue
        c, d = others[:, 0], others[:, 1]
        gap = np.minimum.reduce([point_distance(a, c, d), point_distance(b, c, d),
                                 point_distance(c, a, b), point_distance(d, a, b)])
        intersects = ((cross(b - a, c - a) * cross(b - a, d - a) < 0)
                      & (cross(d - c, a - c) * cross(d - c, b - c) < 0))
        gap[intersects] = 0
        for j in np.flatnonzero(gap <= width + 1e-5):
            parent[root(i + 1 + int(j))] = root(i)
    return len({root(i) for i in range(len(lines))})


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--out", type=Path, default=OUT, help="shell output directory (default: cad/out)")
    args = ap.parse_args()
    out = args.out
    if not STUDIO.exists():
        sys.exit(f"Bambu Studio not found at {STUDIO}; set BAMBU_STUDIO")
    p = json.loads((out / "params.json").read_text())
    g = groove(p)
    inside = p.get("ring_loading") == "inside"
    embedded = p.get("ring_skin", 0) > 0 and not inside
    if embedded and any(abs(p[k] / 0.2 - round(p[k] / 0.2)) > 1e-6 for k in ("ring_skin", "groove_depth")):
        sys.exit("The enclosed ring skin and cavity roof must align with the 0.2 mm print layers")
    rows = []

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        for category, name in (("machine", MACHINE), ("process", PROCESS), ("filament", FILAMENT)):
            (tmp / f"{category}.json").write_text(json.dumps(preset(category, name)))
        settings = f"{tmp}/machine.json;{tmp}/process.json"
        studio("--load-settings", settings, "--load-filaments", str(tmp / "filament.json"),
               "--export-settings", str(tmp / "settings.json"), cwd=tmp)
        config = json.loads((tmp / "settings.json").read_text())
        if config["filament_type"] != ["PETG"]:
            sys.exit(f"Expected the resolved PETG preset, got {config['filament_type']}")
        config["curr_bed_type"] = "Textured PEI Plate"
        base_project(out / "print_plate.stl", tmp / "base.3mf", config)
        painted, centre = patch(tmp / "base.3mf", out / "print_plate.3mf", g, embedded, inside)
        if not (embedded or inside):
            rows.append(("Groove ceiling triangles painted as support enforcers", str(painted), "> 0", painted > 0))

        shutil.copy(out / "print_plate.3mf", tmp / "plate.3mf")
        studio("--slice", "0", "--outputdir", str(tmp), str(tmp / "plate.3mf"), cwd=tmp)
        gcode = (tmp / "plate_1.gcode").read_text()
        with zipfile.ZipFile(tmp / "plate.3mf") as z:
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

    if inside:
        pauses = list(re.finditer(r"^M400\s+U1\s*$", gcode, re.M))
        rows.append(("Mid-print magnet insertion pauses", str(len(pauses)), "0", not pauses))
        rows.append(("Support moves", str(len(support)), "0", not support))
        loading = []
        skin = []
        for m in moves:
            count = max(2, math.ceil(math.dist(m[2:4], m[4:6]) / 0.4) + 1)
            cross = any(p["ring_id"] / 2 + 0.1 < math.hypot(x - cx, y - cy) < p["ring_od"] / 2 - 0.1
                        for x, y in zip(np.linspace(m[2], m[4], count), np.linspace(m[3], m[5], count)))
            if cross:
                (skin if m[0] <= p["ring_skin"] + 1e-6 else loading).append(m)
        rows.append(("Tray toolpaths blocking the ring loading path", str(len(loading)), "0", not loading))
        rows.append(("Printed phone-facing skin under the ring", str(len(skin)), "> 0 moves", bool(skin)))
        skin_layers = sorted({m[0] for m in skin})
        expected_layers = [round(0.2 * i, 2) for i in range(1, round(p["ring_skin"] / 0.2) + 1)]
        rows.append(("Phone-facing magnet skin: printed layers", str(skin_layers), str(expected_layers), skin_layers == expected_layers))
        with zipfile.ZipFile(out / "print_plate.3mf") as z:
            custom = "Metadata/custom_gcode_per_layer.xml" in z.namelist()
        rows.append(("Custom magnet-pause metadata", str(custom), "False", not custom))
        # The logo is on the lid, which prints flipped about X and shifted to y < -6.
        logo_cx, logo_cy = ox + p["ring_cx"], oy - p["ring_cy"] - 6
        for height, width in ((0.2, float(config["initial_layer_line_width"])),
                              (0.4, float(config["outer_wall_line_width"]))):
            segments = [[m[2:4], m[4:6]] for m in moves if abs(m[0] - height) < 1e-6
                        and all(abs(x - logo_cx) < p["logo_size"] * 0.18 and abs(y - logo_cy) < p["logo_size"] * 0.18
                                for x, y in (m[2:4], m[4:6]))]
            count = deposition_components(segments, width)
            rows.append((f"Centre logo connected at z = {height:g} mm", str(count), "1 connected deposition", count == 1))
        layout = json.loads((out / "print_layout.json").read_text())
        for name, bounds in layout.items():
            lo, hi = bounds
            hits = [m for m in moves if any(lo[0] - 0.01 < x - ox < hi[0] + 0.01 and lo[1] - 0.01 < y - oy < hi[1] + 0.01
                                           for x, y in (m[2:4], m[4:6]))]
            rows.append((name + ": sliced separately on the plate", str(len(hits)), "> 0 extrusion moves", bool(hits)))
        write_checks(out, rows, gcode, "No print pause or supports; ring and internal cover install after printing.")
        return

    if embedded:
        check_embedded(p, gcode, moves, support, (cx, cy, ri, ro, zc), rows)
        write_checks(out, rows, gcode, "Supports disabled; native magnet insertion pause before the cavity roof.")
        return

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

    write_checks(out, rows, gcode, f"Supports: {', '.join(f'{k} = {v}' for k, v in SUPPORT.items())}.")


def check_embedded(p, gcode, moves, support, g, rows):
    """Check the actual slice, including that the insertion pause precedes the first roof extrusion."""
    cx, cy, ri, ro, zc = g
    pauses = list(re.finditer(r"^M400\s+U1\s*$", gcode, re.M))
    pause_z = None
    if len(pauses) == 1:
        heights = re.findall(r"^; Z_HEIGHT:\s*([\d.]+)", gcode[:pauses[0].start()], re.M)
        pause_z = float(heights[-1]) if heights else None
    rows.append(("Magnet insertion pauses / layer height", f"{len(pauses)} / {pause_z}", f"1 / {zc + 0.2:.2f}",
                 len(pauses) == 1 and pause_z is not None and abs(pause_z - zc - 0.2) < 1e-6))
    rows.append(("Support moves (sealed magnet cavity must stay empty)", str(len(support)), "0", not support))

    def crosses_ring(m):
        # Sample segments, including long infill chords that could cross the cavity with both ends outside it.
        n = max(2, math.ceil(math.dist(m[2:4], m[4:6]) / 0.4) + 1)
        return any(ri + 0.1 < math.hypot(x - cx, y - cy) < ro - 0.1
                   for x, y in zip(np.linspace(m[2], m[4], n), np.linspace(m[3], m[5], n)))

    cavity = [m for m in moves if p["ring_skin"] + 1e-6 < m[0] <= zc + 1e-6 and crosses_ring(m)]
    rows.append(("Extrusions inside the magnet cavity before insertion", str(len(cavity)), "0", not cavity))
    skin = [m for m in moves if m[0] <= p["ring_skin"] + 1e-6 and crosses_ring(m)]
    roof = [m for m in moves if abs(m[0] - zc - 0.2) < 1e-6 and crosses_ring(m)]
    rows.append(("Printed skin / first roof moves across the ring", f"{len(skin)} / {len(roof)}", "> 0 / > 0", bool(skin and roof)))
    before = extrusions(gcode[:pauses[0].start()]) if len(pauses) == 1 else []
    early_roof = [m for m in before if m[0] > zc + 1e-6 and crosses_ring(m)]
    rows.append(("Roof extrusions before the insertion pause", str(len(early_roof)), "0", len(pauses) == 1 and not early_roof))


def write_checks(out, rows, gcode, settings):
    est = re.search(r"; model printing time: ([^;\n]+)", gcode) or re.search(r"; estimated printing time[^=]*= ([^\n]+)", gcode)
    ok = all(r[3] for r in rows)
    lines = ["# FDM slice checks", "",
             f"Written by `cad/fdm_plate.py` from a slice of `print_plate.3mf` by the Bambu Studio command line: {MACHINE}, {PROCESS}, {FILAMENT}.",
             f"{settings} Estimated print time: {est.group(1).strip() if est else 'not in the G-code'}.",
             "", "| Check | Value | Limit | Result |", "|---|---|---|---|"]
    lines += [f"| {n} | {v} | {lim} | {'pass' if k else '**FAIL**'} |" for n, v, lim, k in rows]
    lines += ["", f"{sum(r[3] for r in rows)} of {len(rows)} pass."]
    (out / "fdm_slice.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines[2:]))
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
