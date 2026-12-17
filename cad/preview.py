#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11,<3.13"
# dependencies = ["trimesh>=4", "numpy", "matplotlib"]
# ///
"""Draw the actual exported meshes and a section through the enclosed magnet ring.

    uv run cad/preview.py                 # cad/out/preview.png
    uv run cad/preview.py --out DIR       # another shell output directory
"""
import argparse
import json
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.collections import LineCollection
import numpy as np
import trimesh

from mesh_render import mesh_image


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--out", type=Path, default=Path(__file__).resolve().parent / "out")
    out = ap.parse_args().out
    p = json.loads((out / "params.json").read_text())
    manifest = json.loads((out / "render/manifest.json").read_text())
    meshes = {b["body"]: trimesh.load_mesh(out / "render" / b["file"]) for b in manifest["bodies"]}
    colors = {"tray": "#ddd5c4", "lid": "#ddd5c4", "ring": "#dc7738", "cell": "#acbbc5",
              "cell_tape": "#c69b40", "module_pcb": "#204559", "mic_pcb": "#398571",
              "mic_capsule": "#9ca4a2", "mic_felt": "#252e2d",
              "module_clip_1": "#ddd5c4", "module_clip_2": "#ddd5c4", "mic_clip": "#ddd5c4", "magnet_cover": "#ddd5c4"}
    fig = plt.figure(figsize=(12, 12), facecolor="#f6f5f1")
    fig.text(0.055, 0.96, "TESSERA / RING-SIZED SQUARE", fontsize=23, weight="bold", color="#26383c")
    fig.text(0.055, 0.93, f'{p["X"]:g} × {p["Y"]:g} × {p["Z"]:g} mm  ·  ring OD {p["ring_od"]:g} mm  ·  integral board clips · 3 printed pieces',
             fontsize=12, color="#526466")
    inside_loading = p.get("ring_loading") == "inside"
    back = meshes["tray"].copy()
    back.apply_transform(trimesh.transformations.rotation_matrix(np.pi, (0, 1, 0), (p["X"] / 2, p["Y"] / 2, p["Z"] / 2)))
    stage_path = out / "render/magnet_stage.stl"
    panels = [
        ((0.03, 0.56, 0.45, 0.33), "OUTWARD FACE / OPEN MICROPHONE PORT", meshes, ("tray", "lid", "mic_capsule", "mic_felt"), 75),
        ((0.52, 0.56, 0.45, 0.33), "ASSEMBLED / BOARDS CLIP INTO THE CASE", meshes,
         tuple(n for n in meshes if n not in ("lid", "ring") and not n.startswith("wires")), 62),
        ((0.03, 0.23, 0.45, 0.31), "OPEN MIC WELL / SUPPORT ONLY AT PCB EDGES", meshes, ("tray", "magnet_cover"), 62),
    ]
    clips = [n for n in manifest.get("printed_parts", []) if n not in ("tray", "lid", "magnet_cover")]
    if clips:
        arranged, cursor = {}, 0.0
        for name in clips:
            m = meshes[name].copy()
            lo, hi = m.bounds
            m.apply_translation((cursor - lo[0], -lo[1], -lo[2]))
            cursor += hi[0] - lo[0] + 3
            arranged[name] = m
        panels[2] = ((0.03, 0.23, 0.45, 0.31), "PRINTED CLIPS / NO SCREWS", arranged, tuple(clips), 48)
    colors["back"] = colors["tray"]
    if inside_loading:
        # Actual tray with the internal cover lifted off: no roof is cut away for this view.
        stage = {"stage": meshes["tray"], "ring": meshes["ring"]}
        cover = meshes["magnet_cover"].copy()
        cover.apply_translation((68, 0, 0))
        stage["magnet_cover"] = cover
        colors["stage"] = colors["tray"]
        panels.append(((0.52, 0.23, 0.45, 0.31), "DROP IN RING / SNAP IN INTERNAL COVER", stage, tuple(stage), 75))
    elif stage_path.exists():
        stage = {"stage": trimesh.load_mesh(stage_path), "ring": meshes["ring"]}
        colors["stage"] = colors["tray"]
        panels.append(((0.52, 0.23, 0.45, 0.31), "MAGNETS INSIDE / ROOF REMOVED", stage, ("stage", "ring"), 75))
    for bounds, title, bodies, names, elevation in panels:
        ax = fig.add_axes(bounds, facecolor=fig.get_facecolor())
        pixels = mesh_image(bodies, names, colors, elevation=elevation, azimuth=-90 if "OUTWARD" in title else -63,
                            recess_plane=p["Z"] - p.get("logo_relief", 0.4) if "OUTWARD" in title else None)
        ax.imshow(pixels)
        ax.set_axis_off()
        ax.set_title(title, fontsize=11, color="#526466", pad=0)
        if "OUTWARD" in title:
            plt.imsave(out / "outward_face.png", pixels)
        if "OPEN MIC WELL" in title:
            plt.imsave(out / "clips.png", pixels)
        if "DROP IN" in title:
            plt.imsave(out / "magnet_loading.png", pixels)

    plt.imsave(out / "phone_back.png", mesh_image({"back": back}, ("back",), colors, elevation=75, azimuth=-90))
    ax = fig.add_axes((0.075, 0.105, 0.85, 0.09), facecolor=fig.get_facecolor())
    for name in (("tray", "ring", "magnet_cover") if inside_loading else ("tray", "ring")):
        segments = trimesh.intersections.mesh_plane(meshes[name], (0, 1, 0), (0, p["ring_cy"], 0))
        ax.add_collection(LineCollection(segments[:, :, [0, 2]], colors=colors[name] if name == "ring" else "#526466",
                                         linewidths=3 if name == "ring" else 1.4))
    ax.set(xlim=(-0.5, p["X"] + 0.5), ylim=(-0.15, 2.5), xlabel="x / mm", ylabel="z / mm")
    ax.set_title('ACTUAL SECTION THROUGH MAGNET CENTRE', loc="left", fontsize=11, color="#526466", pad=12)
    ax.spines[["top", "right"]].set_visible(False)
    ax.tick_params(labelsize=9, colors="#526466")
    ax.grid(axis="y", alpha=0.15)
    fig.text(0.075, 0.043, f'Orange: ring inside the case  ·  phone skin {p["ring_skin"]:g} mm  ·  internal cover {p["floor_hi"] - p["groove_depth"]:g} mm  ·  no print pause',
             fontsize=11, color="#9d4c1d")
    fig.text(0.075, 0.018, "Capsule uses its own grille through the lid opening. No shaped supports under mic components. Physical fit untested.",
             fontsize=9, color="#526466")
    fig.savefig(out / "preview.png", dpi=160)
    plt.close(fig)
    print(out / "preview.png")


if __name__ == "__main__":
    main()
