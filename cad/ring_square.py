"""Ring-sized layout. Dimensions remain those of the bought components, in millimetres."""
from dataclasses import replace
from pathlib import Path
import json
import math

import cadquery as cq

from shell import box, rbox, cyl, tube, prism, stadium_y, bay, build_lid, build_parts, mic_pads, switch_pins, wire, vol, grille, build_lid_tab


def logo(p):
    """The supplied white mark, read from the outward lid (+Z)."""
    data = json.loads((Path(__file__).with_name("logo.json")).read_text())
    mark = cq.Workplane("XY")
    for row in sorted(data["loops"], key=lambda r: r["hole"]):
        pts = [(p.ring_cx + x * p.logo_size, p.ring_cy + y * p.logo_size) for x, y in row["points"]]
        profile = cq.Workplane("XY").polyline(pts).close()
        if not row["hole"] and max(max(abs(x), abs(y)) for x, y in row["points"]) < 0.15:
            profile = profile.offset2D(p.logo_center_bold)
        body = profile.extrude(p.logo_relief + 0.01)
        mark = mark.cut(body) if row["hole"] else mark.union(body)
    return mark


def wire_paths(p):
    bp, bm, gnd, vcc, ain = (p.pad(*q) for q in (("R", 1), ("L", 1), ("R", 3), ("R", 5), ("R", 8)))
    out, ground, power = mic_pads(p)
    low, high, zp = 6.4, 7.8, p.mod_zt + 0.55
    tx, ty = p.cell_xc, p.cell_y1 - 0.8
    tab_z = p.floor_hi + p.cell_tape + p.cell_t - 0.7
    yl = p.sw_yf - p.sw_body_d - 0.4
    xl, xm, _ = switch_pins(p)
    def end(x, pad, z):
        return [(x, pad[1], z), (pad[0], pad[1], z), (pad[0], pad[1], zp)]
    return {
        "red_cell": [(tx, ty, tab_z), (tx, ty, 8.0), (xm, yl, 8.0)],
        "black_cell": [(tx + 4, ty - 1.4, tab_z), (tx + 4, ty - 1.4, 8.0), (22.8, ty - 1.4, 8.0),
                       (22.8, 4.5, 8.0), (22.8, 4.5, 5.1), (bm[0], bm[1], zp)],
        "red_switch": [(xl, yl, 8.0), (23.0, yl, 8.0), (23.0, yl, low), (23.0, 32.8, low), (6.7, 32.8, low)] + end(6.7, bp, low),
        "white": [(out[0], out[1], p.mic_zt + 0.7), (18.8, out[1], 5.1), (18.8, 34.6, 5.1),
                  (18.8, 34.6, low), (5.1, 34.6, low)] + end(5.1, ain, low),
        "black_mic": [(ground[0], ground[1], p.mic_zt + 0.7), (20.2, ground[1], 5.1), (20.2, ground[1], low),
                      (20.2, 36.4, low), (3.3, 36.4, low)] + end(3.3, gnd, low),
        "yellow": [(power[0], power[1], p.mic_zt + 0.7), (20.0, power[1], p.mic_zt + 0.7), (20.0, power[1], high),
                   (20.0, 31.3, high), (3.3, 31.3, high)] + end(3.3, vcc, high),
    }


COVER_T = 0.6


def deflection(s, amount):
    """Cantilever end-load displacement, normalised to the clear flexible span."""
    s = max(0.0, min(1.0, s))
    return amount * s * s * (3 - s) / 2


BOARD_BEND = 0.24
BOARD_ROOT_Z = 0.4


def board_clip_specs(p):
    # (name, PCB edge x, centre y, width, spring thickness, PCB top)
    return [("module_front", p.mod_x1, 9.0, 3.6, 1.1, p.mod_zt),
            ("module_rear", p.mod_x1, 29.6, 3.6, 1.1, p.mod_zt),
            ("microphone", p.mic_x1, 47.5, 4.4, 1.0, p.mic_zt)]


def board_clip(p, spec, bend=0.0):
    name, edge, y, width, thickness, pcb_top = spec
    xi, catch_z = edge + 0.1, pcb_top + 0.25
    zs = [BOARD_ROOT_Z + (catch_z - BOARD_ROOT_Z) * i / 16 for i in range(17)]
    inner = [(xi + deflection(i / 16, bend), y - width / 2, z) for i, z in enumerate(zs)]
    outer = [(xi + thickness + deflection(i / 16, bend), y - width / 2, z) for i, z in enumerate(zs)]
    arm = prism(inner + outer[::-1], (0, width, 0))
    root = box(xi, xi + thickness, y - width / 2, y + width / 2, 0.3, BOARD_ROOT_Z + 0.01)
    tip = box(xi, xi + thickness, y - width / 2, y + width / 2, catch_z, catch_z + 1.0)
    tooth = prism([(xi - BOARD_BEND, y - width / 2, catch_z),
                   (xi, y - width / 2, catch_z + 1.0), (xi, y - width / 2, catch_z)], (0, width, 0))
    return root.union(arm).union(tip.union(tooth).translate((bend, 0, 0))).clean()


def board_relief(p, spec):
    name, edge, y, width, thickness, pcb_top = spec
    xi = edge + 0.1
    return box(xi - BOARD_BEND - 0.3, xi + thickness + BOARD_BEND + 0.3,
               y - width / 2 - 0.3, y + width / 2 + 0.3, BOARD_ROOT_Z, p.Z + 1)


def integral_board_mounts(p, tray, cover):
    for spec in board_clip_specs(p):
        relief = board_relief(p, spec)
        tray = tray.cut(relief)
        cover = cover.cut(relief)
        tray = tray.union(board_clip(p, spec))
    # Slide the left edges under these broad fixed ledges, then snap the right edges down.
    tray = tray.union(box(2.4, 3.1, 7.3, 13.5, 1.3, p.mod_zt + 1.05))
    tray = tray.union(box(2.4, p.mod_x0 + 0.45, 7.3, 13.5, p.mod_zt + 0.25, p.mod_zt + 1.05))
    for y0, y1 in ((42.5, 45.0), (46.0, 48.0)):
        tray = tray.union(box(1.3, p.mic_x0 + 0.45, y0, y1, p.mic_zt + 0.25, p.mic_zt + 1.05))
    for y0, y1 in ((42.5, 44.5), (46.0, 48.0)):
        tray = tray.union(box(1.3, p.mic_x0 + 0.6, y0, y1, 0.3, p.mic_zb))
    for y0, y1 in ((35.8, 37.8), (46.6, 48.6)):
        seat = box(p.mic_x1 - 0.6, p.mic_x1, y0, y1, 0.3, p.mic_zb)
        tray = tray.union(seat)
        cover = cover.cut(box(p.mic_x1 - 0.8, p.mic_x1 + 0.2, y0 - 0.2, y1 + 0.2, 0.4, p.Z))
    for y0, y1 in ((34.6, 34.9), (49.3, 49.6)):
        stop = box(21.2, 22.7, y0, y1, 0.3, p.mic_zb + 0.8)
        tray = tray.union(stop)
        cover = cover.cut(box(21.0, 22.9, y0 - 0.2, y1 + 0.2, 0.4, p.Z))
    return tray.clean(), cover.clean()


def open_microphone_well(p, tray, cover):
    well = box(p.mic_x0 - 0.2, p.mic_x1 + 0.2, p.mic_y0 - 0.2, p.mic_y1 + 0.2,
               p.mic_floor, p.Z + 1)
    tray = tray.cut(well)
    # Keep insulation over the magnet band; remove the central slab below the mic.
    centre = cyl(p.ring_cx, p.ring_cy, p.groove_id / 2, p.mic_floor, p.Z + 1)
    cover = cover.cut(well.intersect(centre))
    return tray.clean(), cover.clean()


DECK_R = 27.1
ENTRY_R = 27.3
DECK_BEND = 0.35
DECK_FLEX = 4.4


def deck_tabs(p, bend=0.0):
    """Four vertical cantilevers on the removable cover, flexing toward the centre."""
    z0, z1 = p.floor_hi, p.floor_hi + DECK_FLEX
    zs = [z0 + DECK_FLEX * i / 16 for i in range(17)]
    inner = [(26.6 - deflection(i / 16, bend), -1.6, z) for i, z in enumerate(zs)]
    outer = [(27.2 - deflection(i / 16, bend), -1.6, z) for i, z in enumerate(zs)]
    arm = prism(inner + outer[::-1], (0, 3.2, 0))
    hook = prism([(27.2, -1.6, z1 - 1.0), (27.55, -1.6, z1 - 0.5),
                  (27.55, -1.6, z1), (27.2, -1.6, z1)], (0, 3.2, 0)).translate((-bend, 0, 0))
    # Small overlap into the 0.4 mm deck gives the arm a continuous printed root.
    root = box(26.6, 27.2, -1.6, 1.6, p.groove_depth, z0 + 0.05)
    tab = arm.union(hook).union(root)
    result = cq.Workplane("XY")
    for a in (0, 90, 180, 270):
        result = result.add(tab.rotate((0, 0, 0), (0, 0, 1), a).translate((p.ring_cx, p.ring_cy, 0)).vals())
    return result


def split_magnet_cover(p, original):
    """Open the ring from inside; move the thin roof and its board seats onto a lift-out deck."""
    footprint = cyl(p.ring_cx, p.ring_cy, DECK_R, p.groove_depth, p.Z + 1)
    deck = original.intersect(footprint)
    # High perimeter wall arcs belong to the case, not the electronics cover.
    outer = box(-1, p.X + 1, -1, p.Y + 1, p.floor_hi, p.Z + 1)
    inner = rbox(p.wall, p.X - p.wall, p.wall, p.Y - p.wall, p.floor_hi - 0.01, p.Z + 2, p.corner_r - p.wall)
    deck = deck.cut(outer.cut(inner)).union(deck_tabs(p)).clean()
    tray = original.cut(cyl(p.ring_cx, p.ring_cy, ENTRY_R, p.groove_depth, p.Z + 1))
    tray = tray.cut(tube(p.ring_cx, p.ring_cy, ENTRY_R, p.groove_id / 2, p.ring_skin, p.groove_depth + 0.01))
    # Blind catches in the remaining side wall; no slot reaches the phone-facing skin.
    notch = box(27.15, 27.85, -1.85, 1.85, p.floor_hi + DECK_FLEX - 1.2, p.floor_hi + DECK_FLEX + 0.15)
    root_clearance = box(27.15, 27.45, -1.85, 1.85, p.groove_depth, p.floor_hi + DECK_FLEX - 1.19)
    for a in (0, 90, 180, 270):
        tray = tray.cut(notch.union(root_clearance).rotate((0, 0, 0), (0, 0, 1), a).translate((p.ring_cx, p.ring_cy, 0)))
    return tray.clean(), deck


def build(p):
    # Build the measured microphone in its original frame, then turn the complete board, including its underside parts.
    parts = build_parts(replace(p, mic_turn=0), include_wires=False)
    centre = ((p.mic_x0 + p.mic_x1) / 2, p.mic_cy, 0)
    for name in tuple(parts):
        if name.startswith("mic_"):
            parts[name] = parts[name].rotate(centre, (centre[0], centre[1], 1), 180)
        if name.startswith("wires_"):
            del parts[name]
    # The switch legs turn upward before the battery end, rather than entering the cell's envelope.
    bent = cq.Workplane("XY")
    yb = p.sw_yf - p.sw_body_d
    for x in switch_pins(p):
        bent = bent.add(box(x - 0.75, x + 0.75, yb - 0.4, yb, p.sw_zc - 0.25, p.sw_zc + 0.25).vals())
        bent = bent.add(box(x - 0.75, x + 0.75, yb - 0.65, yb - 0.15, p.sw_zc, p.sw_zc + p.sw_pin_len - 0.4).vals())
    parts["switch_pins"] = bent
    leads = cq.Workplane("XY")
    for x in switch_pins(p)[:2]:
        leads = leads.add(cyl(x, yb - 0.4, 0.2, p.sw_zc + p.sw_pin_len - 0.45, 7.9).vals())
    parts["switch_leads"] = leads  # short stripped wire ends above the two connected switch legs
    for colour in ("red", "black", "yellow", "white"):
        body = cq.Workplane("XY")
        for name, path in wire_paths(p).items():
            if name.startswith(colour):
                body = body.add(wire(path, p.wire_d))
        parts[f"wires_{colour}"] = body

    extra = {}
    t = rbox(0, p.X, 0, p.Y, 0, p.Z, p.corner_r).faces("<Z").chamfer(0.2).faces(">Z").chamfer(0.2)
    t = t.cut(rbox(p.lip, p.X - p.lip, p.lip, p.Y - p.lip, p.lid_z0, p.Z + 1, p.corner_r - p.lip))
    t = t.cut(rbox(p.wall, p.X - p.wall, p.wall, p.Y - p.wall, p.floor_hi, p.Z + 1, p.corner_r - p.wall))
    # Module seats, close guides and end stops. The pad rows remain clear underneath.
    t = t.union(box(p.mod_x0 + 3.6, p.mod_x1 - 3.6, 10, p.mod_y1 - 1.2, p.floor_hi - 0.1, p.mod_zb))
    for y in (7.5, 29.6):
        t = t.union(box(18.5, 20.5, y - 1, y + 1, p.floor_hi - 0.1, p.mod_zb))
    for y in (8.5, 25.0):
        for x0, x1 in ((p.mod_x0 - 1.1, p.mod_x0 - 0.3), (p.mod_x1 + 0.3, p.mod_x1 + 1.1)):
            t = t.union(box(x0, x1, y, y + 3, p.floor_hi - 0.1, p.mod_zt))
    for x in (p.mod_x0 + 1, p.mod_x1 - 2):
        t = t.union(box(x, x + 1, p.mod_y1 + 0.5, p.mod_y1 + 1.0, p.floor_hi - 0.1, p.mod_zt))
    # The microphone gets an open well and seats only under bare PCB edges.
    # Cell bay fits the actual 503040 cell. The switch body is beyond its tab end.
    t = t.union(box(p.cell_x0 - p.rib_t, p.cell_x0, p.cell_bay_y0, p.cell_y1 + 0.45,
                    p.floor_hi - 0.1, p.rib_top).cut(box(22, 25, 34.8, 49.5, p.floor_hi, p.Z)))
    for a, b in ((p.cell_bay_y0 - 0.7, p.cell_bay_y0), (p.cell_y1 + 0.45, p.cell_y1 + 1.15)):
        stop = box(p.cell_x0 - p.rib_t, p.X - p.wall + 0.1, a, b, p.floor_hi - 0.1, p.rib_top)
        if a > p.cell_bay_y0:
            stop = stop.cut(box(p.sw_xc - p.sw_body_l / 2 - 0.6, p.sw_xc + p.sw_body_l / 2 + 0.6,
                                p.sw_yf - p.sw_body_d - 0.1, p.Y, p.floor_hi, p.Z))
        t = t.union(stop)
    sx, yf, sz = p.sw_xc, p.sw_yf, p.sw_zc
    t = t.union(box(sx - p.sw_flange_l / 2 - 0.7, sx + p.sw_flange_l / 2 + 0.7,
                    yf + 0.1, p.Y - p.wall + 0.1, p.floor_hi - 0.1, p.lid_z0))
    for sg in (-1, 1):
        x0, x1 = sorted((sx + sg * (p.sw_body_l / 2 + 0.25), sx + sg * (p.sw_body_l / 2 + 1.5)))
        t = t.union(box(x0, x1, yf - p.sw_body_d + 0.4, yf - 0.6, p.floor_hi - 0.1, sz + 1.6))
    # All catches and their reliefs remain inside the case, above its uninterrupted floor.


    # USB, switch and lid interfaces use the same clearances as the earlier measured print.
    zs = (p.usb_z0 + p.usb_z1) / 2
    for z in (zs - p.usb_gap_bot + p.usb_gap, zs + p.usb_gap_top - p.usb_gap):
        t = t.cut(stadium_y(p.usb_x, z, p.usb_w + 2 * p.usb_gap, p.usb_h + 2 * p.usb_gap, -1, p.wall + 0.2))
    t = t.cut(box(p.mod_x0 - 0.3, p.mod_x1 + 0.3, p.mod_y0, p.wall + 0.2, p.floor_hi, p.mod_zt + 0.9))
    t = t.cut(bay(p, p.sw_shelf, p.Z + 1))
    t = t.cut(box(sx - p.sw_slot, sx + p.sw_slot, yf - 0.1, yf + p.sw_wall + 0.1,
                  sz - p.sw_knob / 2 - 0.3, p.lid_z0 + 0.01))
    for xc, yw, sg, wd in p.tabs:
        ya, yb = sorted((yw, yw - sg * (p.tab_engage + 0.2)))
        t = t.cut(box(xc - wd / 2 - 0.5, xc + wd / 2 + 0.5, ya, yb, p.tab_bead_z - 0.45, p.tab_bead_z + 0.4))
    for yc, xw, sg, wd in p.side_tabs:
        xa, xb = sorted((xw, xw - sg * (p.tab_engage + 0.2)))
        t = t.cut(box(xa, xb, yc - wd / 2 - 0.5, yc + wd / 2 + 0.5, p.tab_bead_z - 0.45, p.tab_bead_z + 0.4))
    t = t.cut(box(p.X - p.lip - 0.01, p.X - p.lip + 0.4, 12, p.Y - 12, p.lid_z0, p.lid_z0 + 0.45))
    t = t.cut(box(-1, p.lip + p.lid_gap, p.ring_cy - 4, p.ring_cy + 4, p.lid_z0 + 0.3, p.Z + 1))
    t = t.cut(tube(p.ring_cx, p.ring_cy, p.groove_od / 2, p.groove_id / 2, p.ring_skin, p.groove_depth))
    if p.ring_loading == "inside":
        t, extra["magnet_cover"] = split_magnet_cover(p, t)
        t, extra["magnet_cover"] = open_microphone_well(p, t, extra["magnet_cover"])
        t, extra["magnet_cover"] = integral_board_mounts(p, t, extra["magnet_cover"])
    lid = build_lid(p)
    # Both the grille and the logo face outward. Keep the full phone contact surface plain.
    half = p.logo_size / 2 + 1.2
    recess = rbox(p.ring_cx - half, p.ring_cx + half, p.ring_cy - half, p.ring_cy + half,
                  p.Z - p.logo_relief, p.Z + 0.1, 2.0)
    lid = lid.cut(recess).union(logo(p).translate((0, 0, p.Z - p.logo_relief - 0.01))).clean()
    rows = checks(p, t, lid, extra, parts)
    return t, lid, extra, parts, rows


def checks(p, tray, lid, extra, parts):
    rows = []
    def add(name, value, limit, ok):
        rows.append((name, str(value), limit, bool(ok)))
    add("Ring-sized square", f"{p.X} × {p.Y}", "groove OD + 2 mm", abs(p.X - p.groove_od - 2) < 1e-6 and p.X == p.Y)
    add("Ring centred on both axes", f"{p.ring_cx} / {p.ring_cy}", "half the case width", p.ring_cx == p.X / 2 and p.ring_cy == p.Y / 2)
    add("Overall thickness", p.Z, "<= 9.8 mm with open microphone port", p.Z <= 9.8 + 1e-6)
    add("Measured mic total, including underside components", f"{p.mic_smd_h + p.mic_t + p.mic_cap_h:.2f}", "8.86 mm", abs(p.mic_smd_h + p.mic_t + p.mic_cap_h - 8.86) < 1e-6)
    for label, z0, z1 in (("Phone-side magnet skin", 0, p.ring_skin), ("Internal magnet cover", p.groove_depth, p.floor_hi)):
        r = DECK_R if z0 > 0 and p.ring_loading == "inside" else p.groove_od / 2
        band = tube(p.ring_cx, p.ring_cy, r, p.groove_id / 2, z0, z1)
        body = extra["magnet_cover"] if z0 > 0 and p.ring_loading == "inside" else tray
        missing = vol(band) - vol(band.intersect(body))
        required = 0.2
        add(label + ": thickness / missing volume", f"{z1 - z0:.2f} / {missing:.3f}", f">= {required:g} mm / 0 mm3", z1 - z0 >= required - 1e-6 and missing < 0.01)
    if p.ring_loading == "inside":
        entry = tube(p.ring_cx, p.ring_cy, p.ring_od / 2, p.ring_id / 2, p.ring_skin, p.Z + 1)
        v = vol(entry.intersect(tray))
        add("Ring drops in from the open inside after printing", f"{v:.3f}", "0 mm3 in vertical insertion path", v < 0.01)
        cover = extra["magnet_cover"]
        add("Cover overlaps magnet radially", f"{DECK_R - p.ring_od / 2:.2f}", ">= 0.05 mm", DECK_R - p.ring_od / 2 >= 0.05 - 1e-6)
        strain = 1.5 * COVER_T * DECK_BEND / DECK_FLEX ** 2
        add("Internal cover snap strain", f"{100 * strain:.2f}%", "<= 2.5%", strain <= p.strain_limit)
        v = vol(cover.translate((0, 0, 0.25)).intersect(tray))
        add("Internal cover catches engage", f"{v:.3f}", "> 0 mm3 on upward probe", v > 0.01)
        base = cover.cut(deck_tabs(p))
        flexed = base.union(deck_tabs(p, DECK_BEND))
        overlap = max(vol(flexed.translate((0, 0, dz)).intersect(tray)) for dz in (0, 0.5, 1, 2, 4, 8))
        add("Cover insertion with tabs flexed, before electronics", f"{overlap:.3f}", "0 mm3 along insertion path", overlap < 0.01)
        add("No mid-print magnet insertion", p.ring_loading, "inside", p.ring_loading == "inside")
    else:
        add("Closed magnet cavity", len(tray.val().Shells()), "2 boundary shells", len(tray.val().Shells()) == 2)
    add("Ring radial fit, outer / inner", f"{(p.groove_od - p.ring_od) / 2:.2f} / {(p.ring_id - p.groove_id) / 2:.2f}", ">= 0.2 mm", min(p.groove_od - p.ring_od, p.ring_id - p.groove_id) / 2 >= 0.2 - 1e-6)
    add("No protrusion toward the phone", f"{tray.val().BoundingBox().zmin:.3f}", ">= 0", tray.val().BoundingBox().zmin >= -1e-6)
    add("Logo relief on the outward lid", f"{p.logo_size} / {p.logo_relief}", "22 mm / 0.4 mm; clear of microphone grille",
        math.dist((p.ring_cx, p.ring_cy), (p.mic_cx, p.mic_cy)) > math.sqrt(2) * (p.logo_size / 2 + 1.2) + p.mic_bore_d / 2)
    peak = vol(cyl(p.ring_cx, p.ring_cy + 9, 0.1, p.Z - 0.1, p.Z + 0.01).intersect(lid))
    field = vol(cyl(p.ring_cx + 5, p.ring_cy + 5, 0.1, p.Z - 0.1, p.Z + 0.01).intersect(lid))
    add("Logo visibly raised on outward face", f"{peak:.4f} / {field:.4f}", "mark > 0 / recessed field = 0 mm3", peak > 0.001 and field < 0.0001)
    add("Camera-end distance above ring centre", p.X - p.ring_cx, f"< {p.camera_gap}", p.X - p.ring_cx < p.camera_gap)
    printed = {"tray": tray, "lid": lid, **extra}
    bounds = [solid.BoundingBox() for body in {**printed, **parts}.values() for solid in body.solids().vals()]
    actual = [max(getattr(b, axis + "max") for b in bounds) - min(getattr(b, axis + "min") for b in bounds) for axis in "xyz"]
    add("Actual complete assembly envelope", " × ".join(f"{v:.2f}" for v in actual), f"{p.X:g} × {p.Y:g} × {p.Z:g} mm",
        all(v <= target + 1e-5 for v, target in zip(actual, (p.X, p.Y, p.Z))))
    envs = {
        "module": parts["module_pcb"].union(parts["module_usb"]).union(parts["module_parts"]).union(parts["module_antenna"]),
        "microphone": parts["mic_pcb"].union(parts["mic_capsule"]).union(parts["mic_parts"]),
        "cell": box(p.cell_xc - p.cell_w / 2, p.cell_xc + p.cell_w / 2, p.cell_y1 - p.cell_l, p.cell_y1,
                    p.floor_hi, p.floor_hi + p.cell_tape + p.cell_t + p.cell_swell),
        "switch": parts["switch_body"].union(parts["switch_base"]).union(parts["switch_knob"]),
        "switch legs": parts["switch_pins"].union(parts["switch_leads"]), "ring": parts["ring"],
    }
    half_sweep = (p.sw_knob + p.sw_travel) / 2
    envs["switch"] = envs["switch"].union(box(p.sw_xc - half_sweep, p.sw_xc + half_sweep,
                    p.sw_yf - 0.01, p.sw_yf + p.sw_knob_len, p.sw_zc - p.sw_knob / 2, p.sw_zc + p.sw_knob / 2))
    for name, env in envs.items():
        overlaps = {n: vol(body.intersect(env)) for n, body in printed.items()}
        add(name + ": largest overlap with a printed part", f"{max(overlaps.values()):.3f} ({max(overlaps, key=overlaps.get)})", "0 mm3", max(overlaps.values()) < 0.01)
    names = list(envs)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            if {a, b} == {"switch", "switch legs"}: continue
            v = vol(envs[a].intersect(envs[b]))
            add(a + " / " + b + ": overlap", f"{v:.3f}", "0 mm3", v < 0.01)
    names = list(printed)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            v = vol(printed[a].intersect(printed[b]))
            add(a + " / " + b + ": overlap", f"{v:.3f}", "0 mm3", v < 0.01)
    for name, body in printed.items():
        add(name + " is one solid", len(body.solids().vals()), "1", len(body.solids().vals()) == 1)
    add("Only three printed pieces", len(printed), "tray, lid, internal magnet cover", len(printed) == 3)
    skin = rbox(0.4, p.X - 0.4, 0.4, p.Y - 0.4, 0, 0.2, p.corner_r - 0.4)
    missing = vol(skin) - vol(skin.intersect(tray))
    add("Plain continuous phone-contact face", f"{missing:.3f}", "0 mm3 missing; no logo or clip slots", missing < 0.01)
    if p.mic_port_mode == "open":
        opening = cyl(p.mic_cx, p.mic_cy, p.mic_bore_d / 2 - 0.01, p.lid_z0, p.Z + 0.01)
        v = vol(opening.intersect(lid))
        add("Microphone opening fully clear through outward lid", f"{v:.3f}", "0 mm3", v < 0.01)
        taller = cyl(p.mic_cx, p.mic_cy, p.mic_cap_d / 2, p.mic_zt, p.mic_top + 2.0)
        v = vol(taller.intersect(lid))
        add("Capsule 2 mm taller still cannot block lid closure", f"{v:.3f}", "0 mm3 intersecting the lid", v < 0.01)
        add("Capsule recessed below outer lid", f"{p.Z - p.mic_top:.2f}", "0 .. 0.2 mm nominal", -1e-6 <= p.Z - p.mic_top < 0.2)
        add("Capsule radial opening clearance", f"{(p.mic_bore_d - p.mic_cap_d) / 2:.2f}", ">= 0.4 mm per side", (p.mic_bore_d - p.mic_cap_d) / 2 >= 0.4)
    else:
        holes = [vol(cyl(x, y, p.mic_port_d / 2 - 0.01, p.Z - p.mic_skin, p.Z + 0.01).intersect(lid)) for x, y in grille(p)]
        add("All 19 microphone ports open outward", f"{max(holes):.3f}", "0 mm3 blocking the outward skin", len(holes) == 19 and max(holes) < 0.01)
        add("Capsule face below outward grille", f"{p.Z - p.mic_skin - p.mic_top:.2f}", ">= 0.3 mm nominal", p.Z - p.mic_skin - p.mic_top >= 0.3)
    well = box(p.mic_x0 + 0.8, p.mic_x1 - 0.8, p.mic_y0 + 0.8, p.mic_y1 - 0.8, p.mic_floor, p.mic_zb - 0.01)
    magnetic_band = tube(p.ring_cx, p.ring_cy, ENTRY_R, p.groove_id / 2, p.mic_floor, p.floor_hi)
    well = well.cut(magnetic_band)
    v = sum(vol(well.intersect(body)) for body in printed.values())
    add("Open mic well: no component-shaped supports", f"{v:.3f}", "0 mm3 of plastic inside component space", v < 0.01)
    bearing = vol(parts["mic_pcb"].translate((0, 0, -0.01)).intersect(tray)) / 0.01
    add("Microphone rests on bare PCB edge pads", f"{bearing:.2f}", ">= 3.5 mm2 bearing area", bearing >= 3.5)
    for spec in board_clip_specs(p):
        name, edge, y, width, thickness, pcb_top = spec
        length = pcb_top + 0.25 - BOARD_ROOT_Z
        strain = 1.5 * thickness * BOARD_BEND / length ** 2
        add(name + ": integral clip thickness / width", f"{thickness:.1f} / {width:.1f}", ">= 1.0 mm thick / >= 3.96 mm2 section", thickness >= 1.0 and thickness * width >= 3.96 - 1e-6)
        add(name + ": insertion strain", f"{100 * strain:.2f}%", "<= 2.5%", strain <= p.strain_limit)
        clip = board_clip(p, spec)
        pcb = parts["mic_pcb"] if name == "microphone" else parts["module_pcb"]
        v = vol(pcb.translate((0, 0, 0.35)).intersect(clip))
        add(name + ": direct PCB retention", f"{v:.3f}", "> 0 mm3 on upward PCB probe", v > 0.01)
        fixed = tray.cut(clip)
        bent = board_clip(p, spec, BOARD_BEND)
        v = max(vol(bent.intersect(body)) for body in [fixed, *extra.values(), *envs.values()])
        add(name + ": fully deflected insertion clearance", f"{v:.3f}", "0 mm3", v < 0.01)
    lid_bend = p.tab_engage + 0.05
    tab_strain = 1.5 * p.tab_root * lid_bend / (p.lid_z0 - p.tab_bead_z) ** 2
    add("Lid snap strain at full insertion clearance", f"{100 * tab_strain:.2f}%", "<= 2.5%", tab_strain <= p.strain_limit)
    frames = [("y", *q) for q in p.tabs] + [("x", *q) for q in p.side_tabs]
    for i, (axis, centre, wall, sg, wd) in enumerate(frames, 1):
        if axis == "y":
            window = box(centre - wd / 2 - 0.01, centre + wd / 2 + 0.01, wall - 0.6, wall + 0.6, p.tab_bead_z - 0.5, p.tab_bead_z + 0.9)
        else:
            window = box(wall - 0.6, wall + 0.6, centre - wd / 2 - 0.01, centre + wd / 2 + 0.01, p.tab_bead_z - 0.5, p.tab_bead_z + 0.9)
        v = vol(lid.translate((0, 0, 0.5)).intersect(tray).intersect(window))
        add(f"Lid catch {i} retained", f"{v:.3f}", "> 0 mm3 on upward probe", v > 0.01)
        bent = build_lid_tab(p, centre, wall, sg, wd, axis=axis, bend=lid_bend)
        obstacles = {"tray": tray, **extra, **envs, **{n: body for n, body in parts.items() if n.startswith("wires_")}}
        overlaps = {name: vol(bent.intersect(body)) for name, body in obstacles.items()}
        worst = max(overlaps, key=overlaps.get)
        v = overlaps[worst]
        add(f"Lid catch {i} flexes clear of parts and wires", f"{v:.3f} ({worst})", "0 mm3 at full deflection", v < 0.01)
    add("Required screw hardware", len([n for n in parts if n.startswith("screw_")]), "0", not any(n.startswith("screw_") for n in parts))
    lines = {name: cq.Wire.makePolygon([cq.Vector(*q) for q in path]) for name, path in wire_paths(p).items()}
    obstacles = {**printed, **{n: parts[n] for n in ("module_usb", "module_parts", "module_antenna", "mic_capsule")}, **envs}
    # PCB pads, battery tabs and switch pins are intentional wire terminations.
    for k in ("module", "microphone", "switch legs", "ring"):
        obstacles.pop(k, None)
    for name, ln in lines.items():
        # Only the first leg at a battery wire's tab is an intentional termination in the cell envelope.
        gaps = {}
        for n, body in obstacles.items():
            check_line = cq.Wire.makePolygon([cq.Vector(*q) for q in wire_paths(p)[name][1:]]) if n == "cell" and name in ("red_cell", "black_cell") else ln
            gaps[n] = min(check_line.distance(s) for s in body.solids().vals()) - p.wire_d / 2
        closest = min(gaps, key=gaps.get)
        add(name + ": smallest wire clearance", f"{gaps[closest]:.3f} ({closest})", ">= 0 mm", gaps[closest] >= -1e-6)
    names = list(lines)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            gap = lines[a].distance(lines[b]) - p.wire_d
            add(a + " / " + b + ": wire clearance", f"{gap:.3f}", ">= 0 mm", gap >= -1e-6)
    return rows
