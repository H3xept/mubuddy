#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11,<3.13"
# dependencies = ["cadquery>=2.5", "trimesh>=4", "numpy"]
# ///
"""TESSERA shell for the HIDPhone board: a square enclosure with an enclosed magnet ring.

    uv run cad/shell.py                      # build cad/out/
    uv run cad/shell.py --set ring_t=0.8     # any field of P

Card frame, millimetres. Hold the enclosure with the lid face toward you; the lid face is the
face away from the phone. The default square runs 0..56.6 in x and y. The origin is the lower
left corner. z = 0 is the phone face, z = 9.8 is the lid face. The edge x = 56.6 points to
the cameras. Insert the ring after printing, then snap in the internal electronics deck.

Four parts drop into pockets of the tray: the Pro Micro nRF52840 module, the 503040 cell,
the SS12F15G5 slide switch and the GY-MAX4466 microphone board. The lid closes over them with
four snap tabs and a toe at the far end; integral spring clips hold the two boards.
The thin square has an open microphone port; the capsule uses its own grille.
`cad/README.md` describes the design; `cad/out/checks.md` is written by this script.
"""
from __future__ import annotations

import argparse
import json
import math
from dataclasses import asdict, dataclass, fields
from pathlib import Path

import cadquery as cq
import trimesh

HERE = Path(__file__).resolve().parent


@dataclass
class P:
    layout: str = "legacy"
    # ---- card ---------------------------------------------------------------------
    X: float = 85.6
    Y: float = 56.6             # 54.0 + 2.6: the ring groove needs a rim on both long sides
    Z: float = 11.8             # floor 0.6, air 0.2, parts 1.5, microphone board and capsule 8.86, air 0.24, grille skin 0.4
    corner_r: float = 3.2
    wall: float = 1.6
    lid_t: float = 1.5
    lip: float = 0.8            # outer part of the wall that surrounds the lid
    lid_gap: float = 0.15       # lid outline to lip
    fit: float = 0.2            # printed pocket to part, per side (FDM, 0.4 nozzle)
    floor_lo: float = 1.5       # floor top under the module and the switch
    floor_hi: float = 2.3       # floor top over the ring groove
    step_x: float = 24.0        # floor step between the two
    step_groove: float = 1.0    # the low floor also ends this far before the ring groove
    # ---- magnet ring (MagSafe accessory side, OD 54 / ID 46) -------------------------
    ring_od: float = 54.1
    ring_id: float = 46.0
    ring_t: float = 1.0         # thin rings are sold 0.55, 0.7, 0.8 and 1.0 thick
    ring_adhesive: float = 0.1
    ring_skin: float = 0.0     # phone-side plastic under the ring; latest square loads from inside after printing
    ring_loading: str = "pause"  # latest square: inside, through a removable internal cover
    part_lift: float = 0.0     # lift of the fixed-height wire waypoints in the square version
    ring_cx: float = 57.3
    ring_cy: float = 28.3
    groove_od: float = 54.6
    groove_id: float = 45.4
    groove_margin: float = 0.1  # ring face below the phone face
    camera_gap: float = 28.51   # ring centre to the camera plateau, iPhone 16 Pro (the worst case)
    # ---- module: Pro Micro nRF52840 (SuperMini, board mark V1940; maker's drawing 33.0 x 17.78) ----
    mod_w: float = 17.78
    mod_l: float = 33.0
    mod_t: float = 1.6
    mod_x0: float = 5.6
    mod_y0: float = 1.2         # board edge of the USB end: it lies against the front face of the wall slot
    mod_fit_w: float = 0.3      # module to its guide posts and to the sides of the wall slot, per side
    mod_l_plus: float = 0.4     # the longest board the pocket takes, over mod_l: two stops stand 0.1 behind it
    mod_stand: float = 0.8      # module underside above floor_lo
    mod_part_h: float = 1.5     # tallest part above the module top
    usb_w: float = 8.94
    usb_h: float = 3.16
    usb_len: float = 7.35
    usb_overhang: float = 1.0   # shell front past the module edge: 0.7 to 1.05 on drawings and photos
    usb_below: float = 1.2      # shell underside below the module top. Not measured: the first print showed
    #                             the shell above the 1.6 of a connector that is flush with the board underside
    usb_gap: float = 0.25       # window beside the shell
    usb_gap_bot: float = 0.65   # window sill under the shell: it also takes a shell that is flush with the board underside
    usb_gap_top: float = 0.6    # window ceiling above the shell: a bridge that sags, and usb_below is an estimate
    latch_t: float = 0.8
    latch_len: float = 12.0
    latch_pre: float = 0.2      # the pad at the free end of the arm stands this far in front of the far edge of a
    #                             board of mod_l: the bent arm presses the board against the wall slot
    latch_nub: float = 0.6      # the hook's reach over a board that lies on the pad
    latch_over: float = 0.3     # hook underside above a board of mod_t. The face is flat: a sloped one would
    #                             let a shock on the board push the arm back
    latch_w: float = 2.0        # width of the hook and the pad, at the free end of the arm
    mod_retention: str = "clip" # historical through-floor spring, or an internal retaining pad under the lid
    mod_lid_gap: float = 0.35   # takes a board 0.3 thicker than nominal, with 0.05 to the retaining pad
    wire_d: float = 1.3         # thickest wire over its insulation (26 AWG)
    # ---- cell 503040 (KXW). The largest sizes of this format in three makers' sheets, not measured ----
    cell_l: float = 43.0        # 40.5 of pouch, and 2.5 for the protection board under its tape
    cell_w: float = 30.5
    cell_t: float = 5.0
    cell_swell: float = 0.4     # the sheets allow 5.4 after cycling
    cell_tape: float = 0.2
    cell_bay_w: float = 31.1
    cell_bay_l: float = 43.9    # from the wall y = Y, where the tabs are; a stop rib closes the other end
    cell_yshift: float = 0.0
    rib_t: float = 0.9
    rib_top: float = 4.9
    rib_notch_y0: float = 47.0  # the wires leave the cell bay through a notch of the rib, from here to y = 53
    # ---- switch SS12F15G5 (Hanxia drawing HX SS12F15G5), on its side at the edge y = Y ---
    sw_name: str = "SS12F15G5"
    sw_xc: float = 30.0         # centre of the slide travel
    sw_flange_l: float = 19.6
    sw_flange_t: float = 0.4
    sw_ear_w: float = 4.8       # the flange outside the body
    sw_hole_pitch: float = 15.0
    sw_hole_d: float = 2.2
    sw_body_l: float = 10.6
    sw_body_w: float = 5.8      # across the slide direction: the card's z
    sw_body_d: float = 5.0      # flange face to the back of the body
    sw_pin_len: float = 3.0
    sw_pin_pitch: float = 3.0
    sw_knob: float = 3.0        # square section
    sw_knob_len: float = 5.0
    sw_travel: float = 3.2
    sw_bay_d: float = 4.0       # thumb bay, from the card edge
    sw_bay_w: float = 16.0
    sw_wall: float = 1.2        # between the bay and the flange
    sw_floor: float = 1.3       # floor under the body
    sw_shelf: float = 1.5       # floor of the bay
    # ---- microphone board GY-MAX4466 with the tall capsule (layout of the Adafruit 1063) ----
    mic_l: float = 20.8
    mic_w: float = 13.8
    mic_t: float = 1.6
    mic_cap_d: float = 9.7
    mic_cap_h: float = 7.26     # legacy height; latest square uses 5.76 because 8.86 includes the underside parts
    mic_cap_off: float = 13.9   # capsule centre from the header end
    mic_smd_h: float = 1.5      # the trimmer, on the face away from the capsule
    mic_smd_a: float = 3.5      # the parts of that face lie between these two distances
    mic_smd_b: float = 16.3     # from the header end
    mic_x0: float = 1.9         # header end
    mic_y0: float = 36.8
    mic_zb: float = 2.3         # underside of the board
    mic_floor: float = 0.6      # floor left under the parts of the board
    mic_bore_d: float = 10.6    # lid recess around the capsule
    mic_collar: float = 0.8     # wall of the collar under the lid
    mic_skin: float = 0.4       # lid left over the capsule, with the sound holes
    mic_turn: float = 0.0
    mic_port_mode: str = "printed"  # thin square uses the capsule's own grille through an open lid port
    logo_size: float = 22.0
    logo_relief: float = 0.4
    logo_center_bold: float = 0.15  # outward offset of the centre mark, preserving its first-layer diagonal
    mic_port_d: float = 1.2     # sound hole
    mic_port_pitch: float = 2.0  # radius of the first ring of holes; the second ring has twice that
    # ---- lid ------------------------------------------------------------------------
    tab_root: float = 0.8
    tab_tip: float = 0.55
    tab_tip_z: float = 5.7
    tab_engage: float = 0.25
    tab_bead_z: float = 6.35
    strain_limit: float = 0.025
    led_d: float = 3.0
    led_skin: float = 0.4
    tab_lo_x1: float = 27.5     # snap tab centres on the wall y = 0
    tab_lo_x2: float = 39.0
    tab_hi_x1: float = 10.0     # and on the wall y = Y
    tab_hi_x2: float = 45.4
    tab_hi_w2: float = 4.4      # width of that tab; the other three are 6.0 wide

    # ---- derived ----------------------------------------------------------------------
    @property
    def lid_z0(self):
        return self.Z - self.lid_t

    @property
    def sw_yf(self):
        """Outer face of the switch flange: the knob starts here and points to +y."""
        return self.Y - self.sw_bay_d - self.sw_wall

    @property
    def sw_zc(self):
        return self.sw_floor + self.fit + self.sw_body_w / 2

    @property
    def sw_lid_z(self):
        """Face of the lid over the switch body: a pocket in the lid where the body reaches above lid_z0,
        a pad under the lid where it ends below."""
        return self.sw_floor + 2 * self.fit + self.sw_body_w

    @property
    def sw_slot(self):
        """Half width of the knob's sweep with its clearance."""
        return (self.sw_knob + self.sw_travel) / 2 + 0.35

    @property
    def mic_x1(self):
        return self.mic_x0 + self.mic_l

    @property
    def mic_y1(self):
        return self.mic_y0 + self.mic_w

    @property
    def mic_zt(self):
        return self.mic_zb + self.mic_t

    @property
    def mic_top(self):
        return self.mic_zt + self.mic_cap_h

    @property
    def mic_cx(self):
        return self.mic_x1 - self.mic_cap_off if self.mic_turn == 180 else self.mic_x0 + self.mic_cap_off

    @property
    def mic_cy(self):
        return self.mic_y0 + self.mic_w / 2

    @property
    def mic_pocket(self):
        """Pocket in the floor under the parts of the board: x0, x1, y0, y1."""
        return (self.mic_x0 + self.mic_smd_a - 0.5, self.mic_x0 + self.mic_smd_b + 1.0, self.mic_y0 + 0.6, self.mic_y1 - 0.6)

    @property
    def sw_recess(self):
        """Low floor under the switch body: x0, x1, y0, y1."""
        h = self.sw_body_l / 2 + 0.25
        return (self.sw_xc - h, self.sw_xc + h, self.sw_yf - self.sw_body_d - 0.1, self.sw_yf + 0.1)

    @property
    def mod_x1(self):
        return self.mod_x0 + self.mod_w

    @property
    def mod_y1(self):
        return self.mod_y0 + self.mod_l

    @property
    def mod_zb(self):
        return self.floor_lo + self.mod_stand

    @property
    def mod_zt(self):
        return self.mod_zb + self.mod_t

    @property
    def latch_y0(self):
        """Front face of the latch arm: 0.1 behind the far edge of the longest board."""
        return self.mod_y1 + self.mod_l_plus + 0.1

    @property
    def latch_pad_y(self):
        """Face of the pad at the free end of the latch arm, at rest."""
        return self.mod_y1 - self.latch_pre

    @property
    def latch_room(self):
        """Slit behind the latch arm: the arm bends this far when the longest board passes the hook."""
        return self.latch_pre + self.mod_l_plus + self.latch_nub

    @property
    def usb_x(self):
        return self.mod_x0 + self.mod_w / 2

    @property
    def usb_z0(self):
        return self.mod_zt - self.usb_below

    @property
    def usb_z1(self):
        return self.usb_z0 + self.usb_h

    @property
    def groove_depth(self):
        return round(self.ring_skin + self.ring_t + self.ring_adhesive + self.groove_margin, 3)

    @property
    def ring_z0(self):
        return self.ring_skin if self.ring_skin > 0 else self.groove_margin

    @property
    def cell_x0(self):
        return self.X - self.wall - self.cell_bay_w

    @property
    def cell_xc(self):
        return self.cell_x0 + self.cell_bay_w / 2

    @property
    def cell_bay_y0(self):
        """End of the cell bay toward y = 0."""
        return self.Y - self.wall - self.cell_bay_l + self.cell_yshift

    @property
    def cell_y1(self):
        """Tab end of the cell, which lies centred in the length of its bay."""
        return self.Y - self.wall - (self.cell_bay_l - self.cell_l) / 2 + self.cell_yshift

    @property
    def tabs(self):
        """Snap tabs normal to y: (x centre, wall y, cavity sign, width)."""
        w, Y = self.wall, self.Y
        north = [(self.tab_hi_x1, Y - w, -1, 6.0), (self.tab_hi_x2, Y - w, -1, self.tab_hi_w2)]
        if self.layout == "ring":
            return north
        return [(self.tab_lo_x1, w, 1, 6.0), (self.tab_lo_x2, w, 1, 6.0), *north]

    @property
    def side_tabs(self):
        """Left-edge catches avoid the battery bay during insertion."""
        return [(5.0, self.wall, 1, 3.6), (21.0, self.wall, 1, 6.0)] if self.layout == "ring" else []

    def pad(self, row, i):
        """Centre of module pad L1..L13 / R1..R13 in the card frame."""
        xm = 1.27 if row == "L" else 16.51
        return (self.mod_x0 + self.mod_w - xm, self.mod_y0 + 1.27 + 2.54 * (i - 1))


# Other versions of the card: `--variant NAME` sets these fields before `--set` applies.
VARIANTS = {
    # Superseded square: retained for reproducing that geometry.
    "wide-square": dict(X=78.2, Y=78.2, Z=12.4, ring_cx=49.9, ring_cy=39.1,
                   ring_skin=0.6, ring_adhesive=0.0, groove_margin=0.2, part_lift=0.6,
                   floor_lo=2.1, floor_hi=2.9, sw_floor=1.9, sw_shelf=2.1,
                   mic_zb=2.9, mic_floor=1.2, rib_top=5.5, rib_notch_y0=68.6,
                   tab_tip_z=6.3, tab_bead_z=6.95, tab_hi_x2=43.0, mod_retention="lid"),
    # Ring-sized square, integral board clips and outward logo.
    # Open mic well, one-layer ring shield and a flush capsule port remove the old vertical stack.
    "square": dict(layout="ring", X=56.6, Y=56.6, Z=9.8, ring_cx=28.3, ring_cy=28.3,
                   ring_skin=0.2, ring_loading="inside", ring_adhesive=0.0, groove_margin=0.2, floor_lo=2.0, floor_hi=1.6, lid_t=1.0,
                   mod_x0=3.4, mod_stand=0.6, mod_retention="integral-clips", cell_yshift=-9.0, rib_top=3.6,
                   mic_x0=1.9, mic_y0=35.2, mic_zb=2.4, mic_floor=0.4, mic_cap_h=5.76, mic_turn=180, mic_port_mode="open",
                   sw_xc=40.0, sw_floor=1.6, sw_shelf=1.6,
                   tab_tip_z=3.7, tab_bead_z=4.3, tab_engage=0.35, tab_lo_x1=36.0, tab_lo_x2=45.0,
                   tab_hi_x1=8.0, tab_hi_x2=18.0, tab_hi_w2=6.0),
    "card": {},               # previous full-length design with its exposed adhesive groove
    # 7.4 mm shorter. The cell bay moves toward the switch block. The ring stays 28.3 from the camera end,
    # so it moves with the bay and passes under the switch and its thumb bay: their floor rises to 0.6 over
    # the groove. The tabs leave the cell bay.
    "compact": dict(X=78.2, ring_cx=49.9, sw_floor=1.8, sw_shelf=1.8,
                    tab_lo_x2=36.0, tab_hi_x1=8.6, tab_hi_x2=15.8, tab_hi_w2=6.0),
}


# ------------------------------------------------------------------------------ primitives
def box(x0, x1, y0, y1, z0, z1):
    return cq.Workplane("XY").box(x1 - x0, y1 - y0, z1 - z0, centered=False).translate((x0, y0, z0))


def rbox(x0, x1, y0, y1, z0, z1, r):
    w = cq.Workplane("XY").workplane(offset=z0).center((x0 + x1) / 2, (y0 + y1) / 2).rect(x1 - x0, y1 - y0)
    w = w.extrude(z1 - z0)
    return w.edges("|Z").fillet(r) if r > 0 else w


def cyl(cx, cy, r, z0, z1):
    return cq.Workplane("XY").workplane(offset=z0).center(cx, cy).circle(r).extrude(z1 - z0)


def tube(cx, cy, ro, ri, z0, z1):
    return cq.Workplane("XY").workplane(offset=z0).center(cx, cy).circle(ro).circle(ri).extrude(z1 - z0)


def prism(pts, vec):
    """Polygon through 3D points, extruded along vec."""
    def make(p):
        face = cq.Face.makeFromWires(cq.Wire.makePolygon([cq.Vector(*q) for q in p], close=True))
        return cq.Solid.extrudeLinear(face, cq.Vector(*vec))
    s = make(pts)
    if s.Volume() < 0:
        s = make(pts[::-1])
    return cq.Workplane("XY").add(s)


def cyl_y(cx, cz, r, y0, y1):
    return cq.Workplane("XY").add(cq.Solid.makeCylinder(r, y1 - y0, cq.Vector(cx, y0, cz), cq.Vector(0, 1, 0)))


def stadium_y(cx, cz, w, h, y0, y1):
    """Stadium section w x h in the xz plane, from y0 to y1."""
    r, hw = h / 2, w / 2 - h / 2
    s = box(cx - hw, cx + hw, y0, y1, cz - r, cz + r)
    for sg in (-1, 1):
        s = s.union(cq.Workplane("XY").add(
            cq.Solid.makeCylinder(r, y1 - y0, cq.Vector(cx + sg * hw, y0, cz), cq.Vector(0, 1, 0))))
    return s


def rod(a, b, r):
    a, b = cq.Vector(*a), cq.Vector(*b)
    return cq.Solid.makeCylinder(r, (b - a).Length, a, b - a)


def wire(points, d):
    """Insulated wire as rods with ball joints (a render stand-in, not a swept solid)."""
    r, out = d / 2, cq.Workplane("XY")
    for a, b in zip(points, points[1:]):
        out = out.add(rod(a, b, r))
    for p in points:
        out = out.add(cq.Solid.makeSphere(r, cq.Vector(*p)))
    return out


def inner(p: P, z0, z1):
    """Cavity outline: the wall offset, with square corners at the cell end."""
    w = p.wall
    return rbox(w, p.X - w, w, p.Y - w, z0, z1, p.corner_r - w).union(box(p.X - w - 14, p.X - w, w, p.Y - w, z0, z1))


# ------------------------------------------------------------------------------------ tray
def build_tray(p: P):
    X, Y, Z, w = p.X, p.Y, p.Z, p.wall
    lo, hi = p.floor_lo, p.floor_hi
    t = rbox(0, X, 0, Y, 0, Z, p.corner_r)
    t = t.faces("<Z").chamfer(0.3).faces(">Z").chamfer(0.3)
    t = t.cut(rbox(p.lip, X - p.lip, p.lip, Y - p.lip, p.lid_z0, Z + 1, p.corner_r - p.lip))   # lid rebate
    t = t.cut(inner(p, hi, Z + 1))
    low = inner(p, lo, hi + 0.01).intersect(box(0, p.step_x, 0, Y, 0, Z))          # the low floor keeps away from the groove
    t = t.cut(low.cut(cyl(p.ring_cx, p.ring_cy, p.groove_od / 2 + p.step_groove, 0, Z)))

    # module: pedestal between the pad rows, guide posts, latch anchor
    zt = p.mod_zt
    fw = p.mod_fit_w
    f3 = 0.3                                    # microphone board to its fence
    zl = zt + 1.5                               # top of the latch
    t = t.union(box(p.mod_x0 + 3.6, p.mod_x1 - 3.6, 10.0, p.mod_y1 - 1.2, lo - 0.2, p.mod_zb))
    for y0 in (8.5, 25.0):                      # between the pads that take a wire
        t = t.union(box(p.mod_x0 - fw - 0.8, p.mod_x0 - fw, y0, y0 + 3.0, lo - 0.2, zt))
        t = t.union(box(p.mod_x1 + fw, p.mod_x1 + fw + 1.0, y0, y0 + 3.0, lo - 0.2, zt))
    ay0 = p.latch_y0                            # latch arm, front face
    ax0 = p.mod_x0 + 0.3                        # the wires of the microphone pass between the anchor and the wall
    ax1 = ax0 + 2.4 + p.latch_len               # free end of the arm
    t = t.union(box(ax0, ax0 + 2.4, ay0, p.mic_y0 - f3, lo - 0.2, zl))

    # microphone board: a seat at the board's underside, a pocket in the floor under its parts
    mx0, mx1, my0, my1, mb = p.mic_x0, p.mic_x1, p.mic_y0, p.mic_y1, p.mic_zb
    t = t.union(box(w - 0.2, mx1 + f3, my0 - f3, my1 + f3, lo - 0.2, mb))
    for x0 in (5.0, 15.0):                                                           # fence on the side y1
        t = t.union(box(x0, x0 + 2.0, my1 + f3, my1 + f3 + 0.8, lo - 0.2, p.mic_zt - 0.2))
    # and on the side y0, past the latch slit: this one reaches forward to the latch's front face and stops the module there
    t = t.union(box(ax1 + 0.7, mx1 - 0.1, ay0, my0 - f3, lo - 0.2, p.mic_zt - 0.2))

    # switch: a block between the flange and the edge, cheeks beside the body, stops behind it
    sx, yf, sz = p.sw_xc, p.sw_yf, p.sw_zc
    hb = p.sw_body_l / 2
    t = t.union(box(sx - p.sw_flange_l / 2 - 0.7, sx + p.sw_flange_l / 2 + 0.7, yf + 0.1, Y - w + 0.1, lo - 0.2, p.lid_z0))
    for sg in (-1, 1):
        xa, xb = sorted((sx + sg * (hb + 0.25), sx + sg * (hb + 1.7)))
        t = t.union(box(xa, xb, yf - p.sw_body_d + 0.6, yf - p.sw_flange_t - 0.2, hi - 0.2, sz + 1.6))
        xa, xb = sorted((sx + sg * (hb - 1.0), sx + sg * hb))
        t = t.union(box(xa, xb, yf - p.sw_body_d - 1.2, yf - p.sw_body_d - 0.1, hi - 0.2, sz))

    # cell bay rib with the wire notch at the tab end
    rib = box(p.cell_x0 - p.rib_t, p.cell_x0, w - 0.2, Y - w + 0.2, hi - 0.2, p.rib_top)
    t = t.union(rib.cut(box(p.cell_x0 - p.rib_t - 1, p.cell_x0 + 1, p.rib_notch_y0, Y - w - 2.0, hi, Z)))
    if p.cell_bay_y0 - p.rib_t > w:             # a cell shorter than the card is wide: a stop rib at its far end
        t = t.union(box(p.cell_x0 - p.rib_t, X - w + 0.2, p.cell_bay_y0 - p.rib_t, p.cell_bay_y0, hi - 0.2, p.rib_top))

    # ---- cuts ------------------------------------------------------------------------
    t = t.cut(tube(p.ring_cx, p.ring_cy, p.groove_od / 2, p.groove_id / 2,
                   p.ring_skin if p.ring_skin > 0 else -1, p.groove_depth))
    g, gb, gt = p.usb_gap, p.usb_gap_bot, p.usb_gap_top
    # USB window: the shell's section with usb_gap around it, swept from the lowest shell it takes to the highest
    zs, ws, hs = (p.usb_z0 + p.usb_z1) / 2, p.usb_w + 2 * g, p.usb_h + 2 * g
    for z in (zs - gb + g, zs + gt - g):
        t = t.cut(stadium_y(p.usb_x, z, ws, hs, -1, w + 0.2))
    t = t.cut(box(p.usb_x - ws / 2, p.usb_x + ws / 2, -1, w + 0.2, zs - gb + g, zs + gt - g))
    t = t.cut(box(p.mod_x0 - fw, p.mod_x1 + fw, p.mod_y0, w + 0.2, lo, zt + 0.9))   # module front edge in the wall: no play in y
    x0, x1, y0, y1 = p.mic_pocket
    t = t.cut(box(x0, x1, y0, y1, p.mic_floor, mb + 0.01))                           # under the parts, a thin floor stays
    t = t.cut(box(mx0 + f3, x0 + 0.01, p.mic_cy - 4.5, p.mic_cy + 4.5, lo, mb + 0.01))   # under the header joints
    x0, x1, y0, y1 = p.sw_recess
    t = t.cut(box(x0, x1, y0, y1, p.sw_floor, hi + 0.01))                            # low floor under the switch body
    t = t.cut(box(sx - p.sw_flange_l / 2 - 0.3, sx + p.sw_flange_l / 2 + 0.3, yf - p.sw_flange_t - 0.3, yf + 0.1,
                  sz - p.sw_ear_w / 2 - 0.3, hi + 0.01))                             # under the flange ears
    t = t.cut(bay(p, p.sw_shelf, Z + 1))
    t = t.cut(box(sx - p.sw_slot, sx + p.sw_slot, yf - 0.1, yf + p.sw_wall + 0.1, sz - p.sw_knob / 2 - 0.3, p.lid_z0 + 0.01))
    for xc, yw, sg, wd in p.tabs:
        x0, x1 = xc - wd / 2 - 0.5, xc + wd / 2 + 0.5
        ya, yb = sorted((yw, yw - sg * (p.tab_engage + 0.2)))
        t = t.cut(box(x0, x1, ya, yb, p.tab_bead_z - 0.45, p.tab_bead_z + 0.4))       # bead groove
    t = t.cut(box(X - p.lip - 0.01, X - p.lip + 0.4, 12.0, Y - 12.0, p.lid_z0, p.lid_z0 + 0.45))   # toe groove
    t = t.cut(box(-1, p.lip + p.lid_gap, p.ring_cy - 4, p.ring_cy + 4, p.lid_z0 + 0.3, Z + 1))     # pry notch

    # latch arm behind the module: prints from the bed, a slit through the floor frees it. At its free end a pad
    # stands latch_pre in front of the far edge of a board of mod_l, so the arm presses every board against the
    # wall slot, and a hook lies over that edge. The slit also cuts back the seat of the microphone board.
    if p.mod_retention == "clip":
        yp = p.latch_pad_y
        t = t.cut(box(ax0 + 2.4, ax1 + 0.6, yp - 0.3, ay0 + p.latch_t + p.latch_room, -1, mb + 0.01))
        t = t.union(box(ax0 + 2.2, ax1, ay0, ay0 + p.latch_t, 0, zl))
        n, hx, zu = p.latch_nub, ax1 - p.latch_w, zt + p.latch_over
        t = t.union(prism([(hx, ay0 + 0.01, 0), (hx, yp, 0), (hx, yp, zu), (hx, yp - n, zu),
                           (hx, yp - n, zu + 0.2), (hx, ay0 + 0.01, zl)], (p.latch_w, 0, 0)))
    return t.clean()


# ------------------------------------------------------------------------------------- lid
def led_xy(p: P):
    return (p.mod_x0 + p.mod_w - 3.05, p.mod_y0 + 8.26)


def module_lid_pad(p: P):
    """Bare board near the far end, clear of its antenna, pad rows and wires."""
    return (p.mod_x1 - 4.4, p.mod_x1 - 2.4, p.mod_y1 - 3.0, p.mod_y1 - 0.5)


def bay(p: P, z0, z1):
    """Thumb bay of the switch, cut from the tray and from the lid."""
    return rbox(p.sw_xc - p.sw_bay_w / 2, p.sw_xc + p.sw_bay_w / 2, p.sw_yf + p.sw_wall, p.Y + 4, z0, z1, 1.5)


def grille(p: P):
    """Centres of the sound holes in the lid: one, a ring of 6 and a ring of 12."""
    pts = [(p.mic_cx, p.mic_cy)]
    for k, n in ((1, 6), (2, 12)):
        a = 2 * math.pi / n
        pts += [(p.mic_cx + k * p.mic_port_pitch * math.cos(a * i), p.mic_cy + k * p.mic_port_pitch * math.sin(a * i)) for i in range(n)]
    return pts


def build_lid_tab(p, centre, wall, sign, width, axis="y", bend=0.0):
    c, be, z0 = 0.15, p.tab_engage, p.lid_z0
    profile = [(c, z0 + 0.2), (c + p.tab_root, z0 + 0.2), (c + p.tab_tip, p.tab_tip_z),
               (c, p.tab_tip_z), (-be, p.tab_bead_z - 0.1), (-be, p.tab_bead_z + 0.1), (c, p.tab_bead_z + 0.45)]
    def shift(z):
        length = z0 - p.tab_bead_z
        s = max(0.0, (z0 - z) / length)
        return bend * (s * s * (3 - s) / 2 if s <= 1 else 1 + 1.5 * (s - 1))
    if bend:
        # Resolve the curved spring between endpoints, as for the PCB and cover clips.
        samples = []
        for (na, za), (nb, zb) in zip(profile, profile[1:] + profile[:1]):
            count = max(1, math.ceil(abs(zb - za) / 0.2))
            samples += [(na + (nb - na) * i / count, za + (zb - za) * i / count) for i in range(count)]
        profile = samples
    if axis == "y":
        return prism([(centre - width / 2, wall + sign * (n + shift(z)), z) for n, z in profile], (width, 0, 0))
    return prism([(wall + sign * (n + shift(z)), centre - width / 2, z) for n, z in profile], (0, width, 0))


def build_lid(p: P):
    X, Y, Z = p.X, p.Y, p.Z
    e = p.lip + p.lid_gap
    z0 = p.lid_z0
    lid = rbox(e, X - e, e, Y - e, z0, Z, p.corner_r - e).faces(">Z").chamfer(0.2)
    if p.mod_retention == "lid":
        x0, x1, y0, y1 = module_lid_pad(p)
        lid = lid.union(box(x0, x1, y0, y1, p.mod_zt + p.mod_lid_gap, z0 + 0.2))
    # collar around the capsule: it stops the microphone board 0.15 below
    r = p.mic_bore_d / 2
    if p.layout != "ring":
        lid = lid.union(cyl(p.mic_cx, p.mic_cy, r + p.mic_collar, p.mic_zt + 0.15, z0 + 0.2))
    # tooth that closes the knob slot of the tray above the knob
    k = p.sw_slot - 0.15
    lid = lid.union(box(p.sw_xc - k, p.sw_xc + k, p.sw_yf + 0.2, p.sw_yf + p.sw_wall, p.sw_zc + p.sw_knob / 2 + 0.5, z0 + 0.2))
    # North and left catches close clear of the battery, PCB ledges and wire lanes.
    for xc, yw, sg, wd in p.tabs:
        lid = lid.union(build_lid_tab(p, xc, yw, sg, wd))
    for yc, xw, sg, wd in p.side_tabs:
        lid = lid.union(build_lid_tab(p, yc, xw, sg, wd, axis="x"))
    # toe at the far end
    xe = X - e
    lid = lid.union(prism([(xe - 0.1, 12.4, z0), (xe + 0.4, 12.4, z0), (xe + 0.4, 12.4, z0 + 0.15),
                           (xe - 0.1, 12.4, z0 + 0.65)], (0, Y - 24.8, 0)))
    if p.mic_port_mode == "open":
        lid = lid.cut(cyl(p.mic_cx, p.mic_cy, r, p.mic_zt, Z + 1))
    else:
        lid = lid.cut(cyl(p.mic_cx, p.mic_cy, r, p.mic_zt, Z - p.mic_skin))
        for x, y in grille(p):
            lid = lid.cut(cyl(x, y, p.mic_port_d / 2, z0, Z + 1))
    lid = lid.cut(bay(p, z0 - 1, Z + 1))
    lx, ly = led_xy(p)
    lid = lid.cut(cyl(lx, ly, p.led_d / 2, z0 - 1, Z - p.led_skin))
    h = p.sw_body_l / 2
    if p.sw_lid_z > z0:                         # pocket over a switch body that reaches above lid_z0
        lid = lid.cut(box(p.sw_xc - h - 0.3, p.sw_xc + h + 0.3, p.sw_yf - p.sw_body_d - 0.3, p.sw_yf + 0.1, z0 - 1, p.sw_lid_z))
    elif p.sw_lid_z < z0:                       # pad that holds down a switch body that ends below lid_z0
        lid = lid.union(box(p.sw_xc - h + 0.6, p.sw_xc + h - 0.6, p.sw_yf - p.sw_body_d + 1.0, p.sw_yf - 0.8, p.sw_lid_z, z0 + 0.2))
    return lid.clean()


# --------------------------------------------------------------------------- bought parts
def switch_pins(p: P):
    return [p.sw_xc + k * p.sw_pin_pitch for k in (-1, 0, 1)]


def mic_pads(p: P):
    """Header pads of the microphone board, from high y to low y."""
    if p.mic_turn == 180:
        return [(p.mic_x1 - 1.5, p.mic_cy - k * 2.54) for k in (1, 0, -1)]
    return [(p.mic_x0 + 1.5, p.mic_cy + k * 2.54) for k in (1, 0, -1)]


def wire_paths(p: P):
    """Centre line of each wire, name -> points. Every wire is `wire_d` thick over its insulation."""
    w, d = p.wall, p.wire_d
    r = d / 2
    zt, sz = p.mod_zt, p.sw_zc
    zp = zt + 0.55                                       # on a module pad
    # the channel between the wall x = 0 and the module's guide posts: two lanes, two levels
    xa = w + r + 0.05
    xb = xa + d + 0.1
    z1 = p.floor_lo + r + 0.05
    z2 = z1 + d + 0.05
    zx = z2 + d + 0.1                                    # a wire that leaves the channel crosses it at this height
    zr = zx + d + 0.05                                   # the wire to B+ runs above the other three

    def to_pad(x, pad, z):
        """Rise in the lane x from the level z, cross to the module, end on the pad."""
        return [(x, pad[1], z), (x, pad[1], zx), (pad[0], pad[1], zp)]

    b_plus, b_minus, gnd, vcc, ain = (p.pad(*k) for k in WIRED_PADS)
    xl, xm, _ = switch_pins(p)
    y_pin = p.sw_yf - p.sw_body_d - p.sw_pin_len
    cx0 = p.cell_x0
    tx, ty = cx0 + p.cell_bay_w / 2 - 6.0, p.Y - w - 1.6     # cell tab end
    zc = p.floor_hi + p.cell_tape + p.cell_t / 2 + 0.7   # on a tab of the cell
    yn = p.Y - 4.8                                       # in the notch of the cell bay rib, one wire above the other
    zh = p.floor_hi + r + 0.05                           # lying on the high floor
    zh2 = zh + d + 0.05
    ya = p.latch_y0 + p.latch_t / 2 + 0.1                # over the latch arm
    gx = p.mod_x1 + p.mod_fit_w + 1.0 + 0.15 + r         # beside the guide posts of the side x1
    (_, y_out), (_, y_gnd), (_, y_vcc) = mic_pads(p)
    px = p.mic_x0 + 1.5
    zm = p.mic_zt + r + 0.05                             # lying on the microphone board
    zm2 = zm + d + 0.1
    xg = px + d + 0.15
    # the wires take their lanes on the board, where they lie side by side or one above the other,
    # then go down into the channel: the two low ones together, the upper one after them
    y1, y2, y3 = p.mic_y0 - 0.2, p.mic_y0 - 1.2, p.mic_y0 - 3.8
    # from the notch of the rib to the switch: past the block in front of the switch flange when there is
    # room for a wire between that block and the rib, else down inside the notch first
    blk = p.sw_xc + p.sw_flange_l / 2 + 0.7
    if cx0 - 2.5 - r >= blk + 0.2:
        red_mid = [(cx0 - 2.5, yn, zh2), (43.0, 47.5, zh2)]
        black_mid = [(cx0 - 2.5, yn, zh), (min(45.2, cx0 - 2.5), 47.0, zh), (41.0, 42.0, zh)]
    else:
        xn = cx0 - 0.4
        red_mid = [(xn, yn, zh2), (xn, y_pin + 3.1, zh2)]
        black_mid = [(xn, yn, zh), (xn, p.rib_notch_y0 + 1.5, zh)]
    return {
        "red_cell": [(tx, ty, zc), (cx0 + 0.3, yn, zh2), *red_mid, (36.5, y_pin - 0.5, 3.7 + p.part_lift),
                     (xm, y_pin - 1.0, sz), (xm, y_pin + 0.5, sz)],
        "red_switch": [(xl, y_pin + 0.5, sz), (xl, y_pin - 1.4, 4.7 + p.part_lift), (25.0, 38.0, 4.7 + p.part_lift),
                       (22.5, ya + 0.6, 5.6 + p.part_lift), (21.0, ya, zr),
                       (xb + 1.5, ya, zr), (xb, ya - 1.5, zr), (xb, 4.5, zr), (xb + 0.5, 2.9, zr - 0.7),
                       (b_plus[0], b_plus[1], zp)],
        "black_cell": [(tx + 3.0, ty - 1.4, zc), (cx0 + 9.0, yn, zh), *black_mid,
                       (33.0, 39.5, zh), (gx, 37.0, zh), (gx, 6.5, zh), (p.mod_x1 + 0.4, 4.2, zt + 0.7),
                       (b_minus[0], b_minus[1], zp)],
        "black_mic": [(px, y_gnd, zm - 0.2), (xg, y_gnd - 1.3, zm), (xg, y_vcc - 3.0, zm), (xb, y1, zm), (xb, y2, zm),
                      (xb, y3, z1)] + to_pad(xb, gnd, z1),
        "yellow": [(px, y_vcc, zm - 0.2), (xa, y_vcc - 1.3, zm), (xa, y2, zm), (xa, y3, z1)] + to_pad(xa, vcc, z1),
        "white": [(px, y_out, zm - 0.2), (px + 0.7, y_out - 1.3, zm2), (px + 0.7, y_vcc - 1.6, zm2), (xa, y_vcc - 3.4, zm2),
                  (xa, y3, zm2), (xa, y3 - 4.0, z2)] + to_pad(xa, ain, z2),
    }


# Module pads that take a wire: B+, B-, GND, VCC, P0.02.
WIRED_PADS = (("R", 1), ("L", 1), ("R", 3), ("R", 5), ("R", 8))

# Bodies a wire passes without ending on them.
WIRE_CLEAR = ("module_usb", "module_parts", "module_antenna", "mic_capsule", "switch_body", "switch_base", "switch_knob", "cell")


def build_parts(p: P, include_wires=True):
    """Stand-ins of the bought parts in their assembled position. name -> workplane."""
    lo, hi = p.floor_lo, p.floor_hi
    out = {}
    # module
    zb, zt = p.mod_zb, p.mod_zt
    pcb = box(p.mod_x0, p.mod_x1, p.mod_y0, p.mod_y1, zb, zt)
    for row in "LR":
        for i in range(1, 14):
            x, y = p.pad(row, i)
            pcb = pcb.cut(cyl(x, y, 0.5, zb - 1, zt + 1))
    usb = stadium_y(p.usb_x, (p.usb_z0 + p.usb_z1) / 2, p.usb_w, p.usb_h, p.mod_y0 - p.usb_overhang,
                    p.mod_y0 - p.usb_overhang + p.usb_len)
    usb = usb.cut(stadium_y(p.usb_x, (p.usb_z0 + p.usb_z1) / 2, p.usb_w - 0.6, p.usb_h - 0.6,
                            p.mod_y0 - p.usb_overhang - 1, p.mod_y0 + 5.0))
    usb = usb.union(box(p.usb_x - 3.35, p.usb_x + 3.35, p.mod_y0 + 0.3, p.mod_y0 + 5.1,
                        (p.usb_z0 + p.usb_z1) / 2 - 0.35, (p.usb_z0 + p.usb_z1) / 2 + 0.35))
    out["module_pcb"] = pcb.cut(box(p.usb_x - p.usb_w / 2, p.usb_x + p.usb_w / 2, p.mod_y0 - 1, p.mod_y0 + 6.75, zb - 1, zt + 1))
    out["module_usb"] = usb
    cx, y0 = p.usb_x, p.mod_y0
    lx, ly = led_xy(p)

    def on_top(d0, d1, s0, s1, h):
        """A part on the module top, d from the edge of the B- row and s from the USB end (from a photo of the board)."""
        return box(p.mod_x1 - d1, p.mod_x1 - d0, y0 + s0, y0 + s1, zt, zt + h)

    soc = box(-3.5, 3.5, -3.5, 3.5, zt, zt + 0.9).rotate((0, 0, 0), (0, 0, 1), 45).translate((cx, y0 + 21.6, 0))
    out["module_parts"] = (soc                                                    # SoC, turned by 45 degrees
                           .union(on_top(11.9, 15.2, 15.6, 17.9, 0.7))            # 32 MHz crystal
                           .union(on_top(4.1, 6.4, 11.5, 15.6, 0.9))              # 32.768 kHz crystal
                           .union(on_top(4.4, 7.6, 8.3, 10.2, p.mod_part_h))      # regulator
                           .union(on_top(10.2, 13.3, 8.3, 10.2, p.mod_part_h))    # charger
                           .union(box(lx - 0.8, lx + 0.8, ly - 0.4, ly + 0.4, zt, zt + 0.5)))
    out["module_antenna"] = on_top(6.1, 11.6, p.mod_l - 2.05, p.mod_l - 0.05, 1.0)   # chip antenna 5.5 x 2.0
    # cell: pouch, and the taped end with the protection circuit at high y
    cxc, cy1, ch = p.cell_xc, p.cell_y1, p.cell_w / 2 - 0.1
    cz = hi + p.cell_tape
    out["cell"] = rbox(cxc - ch, cxc + ch, cy1 - p.cell_l, cy1 - 4.0, cz, cz + p.cell_t, 1.5)
    out["cell_tape"] = box(cxc - ch, cxc + ch, cy1 - 5.5, cy1, cz - 0.05, cz + p.cell_t + 0.05)
    # switch, on its side: flange to +y, pins to -y
    sx, yf, sz = p.sw_xc, p.sw_yf, p.sw_zc
    hb, hw, ft = p.sw_body_l / 2, p.sw_body_w / 2, p.sw_flange_t
    frame = box(sx - hb, sx + hb, yf - p.sw_body_d + 0.8, yf, sz - hw, sz + hw)
    frame = frame.union(box(sx - p.sw_flange_l / 2, sx + p.sw_flange_l / 2, yf - ft, yf, sz - p.sw_ear_w / 2, sz + p.sw_ear_w / 2))
    for sg in (-1, 1):
        frame = frame.cut(cyl_y(sx + sg * p.sw_hole_pitch / 2, sz, p.sw_hole_d / 2, yf - 1, yf + 1))
    frame = frame.cut(box(sx - 3.25, sx + 3.25, yf - 1.2, yf + 1, sz - 1.7, sz + 1.7))
    out["switch_body"] = frame
    out["switch_base"] = box(sx - hb + 0.2, sx + hb - 0.2, yf - p.sw_body_d, yf - p.sw_body_d + 0.8, sz - hw + 0.2, sz + hw - 0.2)
    y_pin = yf - p.sw_body_d - p.sw_pin_len
    pins = cq.Workplane("XY")
    for x in switch_pins(p):
        pins = pins.add(box(x - 0.75, x + 0.75, y_pin, yf - p.sw_body_d, sz - 0.25, sz + 0.25)
                        .cut(cyl(x, y_pin + 1.0, 0.4, sz - 1, sz + 1)).vals())
    out["switch_pins"] = pins
    kx = sx - p.sw_travel / 2
    hk = p.sw_knob / 2
    out["switch_knob"] = box(kx - hk, kx + hk, yf - 1.0, yf + p.sw_knob_len, sz - hk, sz + hk)
    # microphone board: capsule up, every other part on the face toward the phone
    mx0, mx1, my0, my1, mb, mt = p.mic_x0, p.mic_x1, p.mic_y0, p.mic_y1, p.mic_zb, p.mic_zt
    mpcb = rbox(mx0, mx1, my0, my1, mb, mt, 1.2)
    for x, y in mic_pads(p):
        mpcb = mpcb.cut(cyl(x, y, 0.5, mb - 1, mt + 1))
    for y in (my0 + 2.2, my1 - 2.2):
        mpcb = mpcb.cut(cyl(mx1 - 2.3, y, 1.25, mb - 1, mt + 1))
    out["mic_pcb"] = mpcb
    rc, top = p.mic_cap_d / 2, p.mic_top
    out["mic_capsule"] = cyl(p.mic_cx, p.mic_cy, rc, mt, top).cut(cyl(p.mic_cx, p.mic_cy, rc - 0.7, top - 0.25, top + 1))
    out["mic_felt"] = cyl(p.mic_cx, p.mic_cy, rc - 0.7, top - 0.3, top - 0.12)
    my = p.mic_cy
    out["mic_parts"] = (box(mx0 + 4.0, mx0 + 7.6, my + 0.4, my + 3.6, mb - p.mic_smd_h, mb)          # gain trimmer
                        .cut(box(mx0 + 5.5, mx0 + 6.1, my + 0.9, my + 3.1, mb - p.mic_smd_h - 1, mb - p.mic_smd_h + 0.4))
                        .union(box(mx0 + 8.0, mx0 + 10.2, my - 0.7, my + 0.6, mb - 1.0, mb))         # MAX4466
                        .union(box(mx0 + 4.2, mx0 + 6.2, my - 4.6, my - 3.3, mb - 0.6, mb))
                        .union(box(mx0 + 4.2, mx0 + 6.2, my - 2.6, my - 1.3, mb - 0.6, mb))
                        .union(box(mx0 + 9.6, mx0 + 10.9, my - 5.3, my - 3.3, mb - 0.6, mb))
                        .union(box(mx0 + 10.0, mx0 + 12.0, my + 3.6, my + 4.9, mb - 0.9, mb))
                        .union(box(mx0 + 12.6, mx0 + 13.9, my - 4.0, my - 2.0, mb - 0.6, mb))
                        .union(box(mx0 + 13.4, mx0 + 15.4, my + 0.4, my + 1.7, mb - 0.6, mb)))
    # Ring rests on the internal skin in the square; historical versions glue it into the external groove.
    out["ring"] = tube(p.ring_cx, p.ring_cy, p.ring_od / 2, p.ring_id / 2, p.ring_z0, p.ring_z0 + p.ring_t)
    # wires
    paths = wire_paths(p) if include_wires else {}
    for colour in ("red", "black", "yellow", "white"):
        body = cq.Workplane("XY")
        for name, pts in paths.items():
            if name.startswith(colour):
                body = body.add(wire(pts, p.wire_d))
        out[f"wires_{colour}"] = body
    return out


def envelopes(p: P, parts):
    """Largest size of each part, for the collision checks."""
    hi = p.floor_hi
    cxc = p.cell_xc
    sx, yf, sz = p.sw_xc, p.sw_yf, p.sw_zc
    hb, hw, hk = p.sw_body_l / 2, p.sw_body_w / 2, p.sw_knob / 2
    sweep = (p.sw_knob + p.sw_travel) / 2
    switch = (box(sx - hb, sx + hb, yf - p.sw_body_d, yf, sz - hw, sz + hw)
              .union(box(sx - p.sw_flange_l / 2, sx + p.sw_flange_l / 2, yf - p.sw_flange_t, yf, sz - p.sw_ear_w / 2, sz + p.sw_ear_w / 2))
              .union(box(sx - sweep, sx + sweep, yf - 0.01, yf + p.sw_knob_len, sz - hk, sz + hk)))
    for body in parts["switch_pins"].solids().vals():
        switch = switch.union(cq.Workplane("XY").add(body))
    mic = (box(p.mic_x0, p.mic_x1, p.mic_y0, p.mic_y1, p.mic_zb, p.mic_zt)
           .union(cyl(p.mic_cx, p.mic_cy, p.mic_cap_d / 2, p.mic_zt - 0.01, p.mic_top))
           .union(box(p.mic_x0 + p.mic_smd_a, p.mic_x0 + p.mic_smd_b, p.mic_y0 + 0.9, p.mic_y1 - 0.9,
                      p.mic_zb - p.mic_smd_h, p.mic_zb + 0.01)))
    return {
        "module": parts["module_pcb"].union(parts["module_usb"]).union(parts["module_parts"]).union(parts["module_antenna"]),
        "cell": box(cxc - p.cell_w / 2, cxc + p.cell_w / 2, p.cell_y1 - p.cell_l, p.cell_y1,
                    hi, hi + p.cell_tape + p.cell_t + p.cell_swell),
        "switch": switch,
        "microphone": mic,
        "ring": parts["ring"],
    }


# ---------------------------------------------------------------------------------- checks
def vol(wp):
    return sum(s.Volume() for s in wp.solids().vals())


def groove_gap(p: P, rect):
    """Smallest distance from a floor opening (x0, x1, y0, y1) to the ring groove; negative inside it."""
    x0, x1, y0, y1 = rect
    px = min(max(p.ring_cx, x0), x1)
    py = min(max(p.ring_cy, y0), y1)
    near = math.hypot(px - p.ring_cx, py - p.ring_cy)
    far = max(math.hypot(x - p.ring_cx, y - p.ring_cy) for x in (x0, x1) for y in (y0, y1))
    if far <= p.groove_id / 2:
        return p.groove_id / 2 - far
    return near - p.groove_od / 2


def run_checks(p: P, tray, lid, parts):
    rows = []

    def add(name, value, limit, ok):
        rows.append((name, value, limit, bool(ok)))

    r = p.groove_od / 2
    rims = {"x = 0": p.ring_cx - r, f"x = {p.X}": p.X - p.ring_cx - r, "y = 0": p.ring_cy - r, f"y = {p.Y}": p.Y - p.ring_cy - r}
    add("Ring groove rim to the nearest card edge", f"{min(rims.values()):.2f} ({min(rims, key=rims.get)})", ">= 1.0",
        min(rims.values()) >= 1.0 - 1e-9)
    if p.ring_skin > 0:
        add("Square outline", f"{p.X:.2f} / {p.Y:.2f}", "equal", abs(p.X - p.Y) < 1e-9)
        skin = tube(p.ring_cx, p.ring_cy, r, p.groove_id / 2, 0, p.ring_skin)
        missing = vol(skin) - vol(skin.intersect(tray))
        add("Closed phone-side skin below the ring: thickness / volume missing", f"{p.ring_skin:.2f} / {missing:.3f} mm3",
            ">= 0.6 (3 layers) / 0", p.ring_skin >= 0.6 - 1e-9 and missing < 0.01)
        play = p.groove_depth - p.ring_z0 - p.ring_t
        add("Ring axial play inside the sealed cavity", f"{play:.2f}", "0.1 .. 0.3", 0.1 - 1e-9 <= play <= 0.3 + 1e-9)
        # At the pause, the ring must drop straight into the pocket without crossing printed material.
        entry = tube(p.ring_cx, p.ring_cy, p.ring_od / 2, p.ring_id / 2, p.ring_z0, p.groove_depth - 1e-5)
        add("Ring insertion before the roof: volume obstructed", f"{vol(entry.intersect(tray)):.3f} mm3", "0",
            vol(entry.intersect(tray)) < 0.01)
        shells = len(tray.val().Shells())
        add("Tray boundary shells: outside plus one sealed magnet cavity", str(shells), "2", shells == 2)
    else:
        add("Ring face below the phone face", f"{p.ring_z0:.2f}", "0.05 .. 0.3", 0.05 - 1e-9 <= p.ring_z0 <= 0.3)
    add("Radial play of the ring in the groove", f"{(p.groove_od - p.ring_od) / 2:.2f} / {(p.ring_id - p.groove_id) / 2:.2f}",
        ">= 0.2", min(p.groove_od - p.ring_od, p.ring_id - p.groove_id) / 2 >= 0.2 - 1e-9)
    add("Floor left over the groove", f"{p.floor_hi - p.groove_depth:.2f}", ">= 0.6 (3 layers)", p.floor_hi - p.groove_depth >= 0.6 - 1e-9)
    clear = max(p.step_groove, p.ring_cx - r - p.step_x)
    add("Low floor to the ring groove", f"{clear:.2f}", ">= 1.0", clear >= 1.0 - 1e-9)
    g, over = groove_gap(p, p.sw_recess), p.sw_floor - p.groove_depth
    add("Switch floor recess clear of the ring groove, or its floor over the groove", f"{g:.2f}" if g >= 0.8 else f"floor {over:.2f} over it",
        ">= 0.8 / >= 0.6 (3 layers)", g >= 0.8 or over >= 0.6 - 1e-9)
    g = groove_gap(p, p.mic_pocket)
    add("Microphone floor pocket clear of the ring groove", f"{g:.2f}", ">= 0.8", g >= 0.8)
    gd = p.groove_depth                         # every cut of the floor, measured on the tray solid
    band = tube(p.ring_cx, p.ring_cy, p.groove_od / 2 + 0.8, p.groove_id / 2 - 0.8, gd, gd + 0.6)
    miss = vol(band) - vol(band.intersect(tray))
    add("Floor over the groove, 0.6 thick and 0.8 past each edge: volume missing", f"{miss:.3f} mm3", "0", miss < 0.01)
    add("Card end above the ring centre", f"{p.X - p.ring_cx:.2f}", f"< {p.camera_gap} (iPhone 16 Pro), 30.10 (iPhone 16)",
        p.X - p.ring_cx < p.camera_gap)
    press = p.latch_w * p.latch_pre * p.mod_t if p.mod_retention == "clip" else 0
    envs = envelopes(p, parts)
    for name, env in envs.items():
        vt, vl = vol(tray.intersect(env)), vol(lid.intersect(env))
        if name == "module" and p.mod_retention == "clip":
            add(f"module: volume shared with tray (the latch pad alone, which a board of {p.mod_l} bends back {p.latch_pre}) / lid",
                f"{vt:.3f} / {vl:.3f} mm3", f"{press:.3f} / 0", abs(vt - press) < 0.01 and vl < 0.01)
        else:
            add(f"{name}: volume shared with tray / lid", f"{vt:.3f} / {vl:.3f} mm3", "0", vt < 0.01 and vl < 0.01)
    names = list(envs)
    collisions = {f"{a} / {b}": vol(envs[a].intersect(envs[b]))
                  for i, a in enumerate(names) for b in names[i + 1:]}
    worst = max(collisions, key=collisions.get)
    add("Bought parts: largest volume shared by any two envelopes", f"{collisions[worst]:.3f} mm3 ({worst})", "0",
        collisions[worst] < 0.01)
    add("tray and lid share no volume", f"{vol(tray.intersect(lid)):.3f} mm3", "0", vol(tray.intersect(lid)) < 0.01)
    cell_top = p.floor_hi + p.cell_tape + p.cell_t + p.cell_swell
    add("Lid above the swollen cell", f"{p.lid_z0 - cell_top:.2f}", ">= 0.3", p.lid_z0 - cell_top >= 0.3)
    add("Cell bay play, length / width", f"{p.cell_bay_l - p.cell_l:.2f} / {p.cell_bay_w - p.cell_w:.2f}", ">= 0.5",
        min(p.cell_bay_l - p.cell_l, p.cell_bay_w - p.cell_w) >= 0.5)
    lo_s, hi_s = p.usb_below + p.usb_gap_bot, p.usb_below - p.usb_gap_top
    add("USB window: lowest / highest shell underside it takes, below the board top", f"{lo_s:.2f} / {hi_s:.2f}",
        f">= {p.mod_t} (flush with the board underside) / <= 0.8", lo_s >= p.mod_t - 1e-9 and hi_s <= 0.8 + 1e-9)
    add("Lid above the USB shell", f"{p.lid_z0 - p.usb_z1:.2f}", ">= 0.5", p.lid_z0 - p.usb_z1 >= 0.5)
    over = p.lid_z0 - p.usb_z1 - p.usb_gap_top
    add("Wall over the USB window", f"{over:.2f}", ">= 0.6 (3 layers)", over >= 0.6 - 1e-9)
    add("Lid above the tallest module part", f"{p.lid_z0 - p.mod_zt - p.mod_part_h:.2f}", ">= 0.5", p.lid_z0 - p.mod_zt - p.mod_part_h >= 0.5)
    add("USB shell front behind the card edge", f"{p.mod_y0 - p.usb_overhang:.2f}", "0 .. 0.3", 0 <= p.mod_y0 - p.usb_overhang <= 0.3)
    tip = p.Y - p.sw_yf - p.sw_knob_len
    add("Switch knob tip inside the card edge", f"{tip:.2f}", "0 .. 1.0", -1e-9 <= tip <= 1.0)
    below, above = p.sw_zc - p.sw_body_w / 2 - p.sw_floor, p.sw_lid_z - p.sw_zc - p.sw_body_w / 2
    add("Switch body to its floor / to the lid", f"{below:.2f} / {above:.2f}", ">= 0.1", min(below, above) >= 0.1 - 1e-9)
    add("Lid over the switch body", f"{p.Z - p.sw_lid_z:.2f}", ">= 0.8 (4 layers)", p.Z - p.sw_lid_z >= 0.8 - 1e-9)
    add("Floor under the switch body", f"{p.sw_floor:.2f}", ">= 0.6 (3 layers)", p.sw_floor >= 0.6 - 1e-9)
    side = (p.sw_bay_w - p.sw_knob - p.sw_travel) / 2
    add("Thumb bay beside the knob's sweep, each side", f"{side:.2f}", ">= 4.0", side >= 4.0)
    gap = p.Z - p.mic_skin - p.mic_top
    add("Capsule face to the grille skin", f"{gap:.2f}", "0.1 .. 0.5", 0.1 - 1e-9 <= gap <= 0.5 + 1e-9)
    add("Grille skin over the capsule", f"{p.mic_skin:.2f}", ">= 0.4 (2 layers)", p.mic_skin >= 0.4 - 1e-9)
    pts = grille(p)
    web = min(math.dist(a, b) for i, a in enumerate(pts) for b in pts[i + 1:]) - p.mic_port_d
    add(f"Grille: web between its {len(pts)} holes", f"{web:.2f}", ">= 0.8 (2 lines)", web >= 0.8 - 1e-9)
    edge = p.mic_cap_d / 2 - 2 * p.mic_port_pitch - p.mic_port_d / 2
    add("Grille inside the capsule face", f"{edge:.2f}", ">= 0", edge >= -1e-9)
    add("Capsule in the lid recess, radial play", f"{(p.mic_bore_d - p.mic_cap_d) / 2:.2f}", ">= 0.3", (p.mic_bore_d - p.mic_cap_d) / 2 >= 0.3)
    add("Floor under the microphone parts", f"{p.mic_floor:.2f}", ">= 0.6 (3 layers)", p.mic_floor >= 0.6 - 1e-9)
    below = p.mic_zb - p.mic_smd_h - p.mic_floor
    add("Microphone parts above their floor", f"{below:.2f}", ">= 0.1", below >= 0.1 - 1e-9)
    L = p.lid_z0 - p.tab_bead_z
    e_tab = 1.5 * p.tab_root * p.tab_engage / L ** 2
    add("Snap tab strain (uniform beam, root thickness)", f"{100 * e_tab:.2f} %", f"<= {100 * p.strain_limit:.1f} %", e_tab <= p.strain_limit)
    if p.mod_retention == "clip":
        Ll = p.latch_len - p.latch_w / 2
        e_l = 1.5 * p.latch_t * p.latch_room / Ll ** 2
        add("Module latch strain at full bend", f"{100 * e_l:.2f} %", f"<= {100 * p.strain_limit:.1f} %", e_l <= p.strain_limit)

    # the module in its pocket, measured on the tray solid from points inside the board
    shell = tray.val()

    def reach(x, y, z):
        return cq.Vertex.makeVertex(x, y, z).distance(shell)

    zc = (p.mod_zb + p.mod_zt) / 2
    hook_x = p.mod_x0 + 0.3 + 2.4 + p.latch_len - p.latch_w / 2
    front = reach(p.mod_x0 + 2.0, p.mod_y0 + 0.5, zc) - 0.5
    if p.mod_retention == "clip":
        pre = 0.6 - reach(hook_x, p.mod_y1 - 0.6, zc)
        add("Module ends: play at the wall slot / latch pad in front of the far edge", f"{front:.2f} / {pre:.2f}", "0 .. 0.05 / 0.1 .. 0.3",
            -1e-6 <= front <= 0.05 and 0.1 - 1e-6 <= pre <= 0.3 + 1e-6)
    else:
        add("Module front edge play in the wall slot", f"{front:.2f}", "0 .. 0.05", -1e-6 <= front <= 0.05)
        x0, x1, y0, y1 = module_lid_pad(p)
        above = cq.Vertex.makeVertex((x0 + x1) / 2, (y0 + y1) / 2, p.mod_zt).distance(lid.val())
        add("Internal lid pad above the bare module board", f"{above:.2f}", "0.3 .. 0.5", 0.3 - 1e-6 <= above <= 0.5 + 1e-6)
        thick = box(p.mod_x0, p.mod_x1, p.mod_y0, p.mod_y1, p.mod_zb, p.mod_zt + 0.3)
        taken = vol(thick.intersect(lid))
        add("Module board 0.3 thicker than nominal: volume shared with the lid", f"{taken:.3f} mm3", "0", taken < 0.01)
        # The former flexure slit must now contain the full, uninterrupted low floor.
        floor = box(p.mod_x0 + 2.7, p.mod_x0 + 3.3 + p.latch_len, p.latch_pad_y - 0.3,
                    p.latch_y0 + p.latch_t + p.latch_room, 0, p.floor_lo)
        missing = vol(floor) - vol(floor.intersect(tray))
        add("Closed floor under the former module clip: volume missing", f"{missing:.3f} mm3", "0", missing < 0.01)
    plus = p.mod_l_plus
    stop_x = (hook_x + p.latch_w / 2 + 0.7 + p.mic_x1 - 0.1) / 2
    stops = [reach(x, p.mod_y1 - 0.1, zc) - 0.1 for x in (p.mod_x0 + 1.5, stop_x)]
    add("Stops behind the far edge, at the corner x0 / x1", f"{stops[0]:.2f} / {stops[1]:.2f}",
        f"{plus:.1f} .. {plus + 0.2:.1f} (the longest board, {p.mod_l + plus:.1f})", all(plus - 1e-6 <= s <= plus + 0.2 + 1e-6 for s in stops))
    if p.mod_retention == "clip":
        room = 2 * reach(hook_x, p.latch_y0 + p.latch_t + p.latch_room / 2, p.floor_lo + 0.4)
        add("Latch arm: room to bend back", f"{room:.2f}", f">= {p.latch_room:.2f} (pad, longest board and hook reach)", room >= p.latch_room - 1e-6)
        mic_gap = p.mic_y0 - (p.latch_y0 + p.latch_t + p.latch_room)
        add("Latch arm at full bend to the microphone board", f"{mic_gap:.2f}", ">= 0", mic_gap >= -1e-9)
    side = min(reach(p.mod_x0 + 0.5, 10.0, zc), reach(p.mod_x1 - 0.5, 10.0, zc)) - 0.5
    add("Module to its guide posts, each side", f"{side:.2f}", "0.25 .. 0.35", 0.25 - 1e-6 <= side <= 0.35 + 1e-6)
    if p.mod_retention == "clip":
        over = reach(hook_x, p.latch_pad_y - p.latch_nub / 2, p.mod_zt)
        add(f"Latch hook: reach over a board on the pad / play above a board of {p.mod_t}", f"{p.latch_nub:.2f} / {over:.2f}", ">= 0.5 / 0.25 .. 0.35",
            p.latch_nub >= 0.5 - 1e-9 and 0.25 - 1e-6 <= over <= 0.35 + 1e-6)
    taken = sum(vol(tray.intersect(cyl(*p.pad(*k), 1.0, p.mod_zb - 0.7, p.mod_zb))) for k in WIRED_PADS)
    add("Room for a solder joint under each of the five wired pads, 2.0 across and 0.7 deep: volume the tray takes",
        f"{taken:.3f} mm3", "0", taken < 0.01)

    # the wires: every centre line keeps half a wire from each solid and a whole wire from each other line
    d = p.wire_d
    lines = {name: cq.Wire.makePolygon([cq.Vector(*q) for q in pts]) for name, pts in wire_paths(p).items()}

    def gap(body):
        return min(ln.distance(body) for ln in lines.values()) - d / 2

    g_tray, g_lid = gap(shell), gap(lid.val())
    add(f"Wires of {d} mm: smallest gap to the tray / to the lid", f"{g_tray:.2f} / {g_lid:.2f}", ">= 0",
        min(g_tray, g_lid) >= -1e-6)
    g_part = {name: gap(parts[name].val()) for name in WIRE_CLEAR}
    near = min(g_part, key=g_part.get)
    add("Wires: smallest gap to a part they pass", f"{g_part[near]:.2f} ({near})", ">= 0", g_part[near] >= -1e-6)
    names = list(lines)
    g_pair = {(a, b): lines[a].distance(lines[b]) - d for i, a in enumerate(names) for b in names[i + 1:]}
    near = min(g_pair, key=g_pair.get)
    add("Wires: smallest gap between two of them", f"{g_pair[near]:.2f} ({near[0]}, {near[1]})", ">= 0", g_pair[near] >= -1e-6)
    chan = p.mod_x0 - p.mod_fit_w - 0.8 - p.wall
    add("Wire channel between the wall x = 0 and the module's posts", f"{chan:.2f}", f">= {2 * d + 0.2:.1f} (two wires side by side)",
        chan >= 2 * d + 0.2 - 1e-9)
    joint = p.pad("R", 1)[1] - d / 2 - p.wall
    add("Wire on the B+ or B- pad to the wall y = 0", f"{joint:.2f}", ">= 0.2", joint >= 0.2 - 1e-9)
    for name, body in (("tray", tray), ("lid", lid)):
        n = len(body.solids().vals())
        add(f"{name} is one solid", str(n), "1", n == 1)
    return rows


# ----------------------------------------------------------------------------------- export
EXPLODE = {"lid": 66, "mic_pcb": 33, "mic_capsule": 33, "mic_felt": 33, "mic_parts": 33, "module_pcb": 26, "module_usb": 26,
           "module_parts": 26, "module_antenna": 26, "switch_body": 27, "switch_base": 27, "switch_pins": 27, "switch_knob": 27,
           "cell": 20, "cell_tape": 20, "tray": 0, "ring": -16, "wires_red": 0, "wires_black": 0, "wires_yellow": 0,
           "wires_white": 0}


def stl(wp, path):
    cq.exporters.export(wp, str(path), tolerance=0.02, angularTolerance=0.2)
    m = trimesh.load_mesh(path)
    return m


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--variant", choices=sorted(VARIANTS), help="version of the enclosure (default: square); explicit variants write out/<variant>")
    ap.add_argument("--set", action="append", default=[], metavar="NAME=VALUE", help="override a field of P")
    ap.add_argument("--out", type=Path)
    a = ap.parse_args()
    variant = a.variant or "square"
    p = P(**VARIANTS[variant])
    kinds = {f.name: f.type for f in fields(P)}
    for kv in a.set:
        k, v = kv.split("=", 1)
        if k not in kinds:
            ap.error(f"unknown field {k}")
        setattr(p, k, v if kinds[k] == "str" else float(v))
    out = a.out or HERE / "out" / (a.variant or "")
    (out / "render").mkdir(parents=True, exist_ok=True)

    extra = {}
    if p.layout == "ring":
        from ring_square import build
        tray, lid, extra, parts, rows = build(p)
    else:
        tray, lid = build_tray(p), build_lid(p)
        parts = build_parts(p)
        rows = run_checks(p, tray, lid, parts)
    printed = {"tray": tray, "lid": lid, **extra}
    if p.layout == "ring":
        stl(tray.intersect(box(-1, p.X + 1, -1, p.Y + 1, -1, p.groove_depth - 0.001)), out / "render" / "magnet_stage.stl")

    asm = cq.Assembly()
    for name, body in printed.items():
        cq.exporters.export(body, str(out / f"{name}.step"))
        asm.add(body, name=name, color=cq.Color(0.86, 0.84, 0.78))
    for name, body in parts.items():
        if not name.startswith("wires"):
            asm.add(body, name=name)
    asm.save(str(out / "assembly.step"))

    meshes = {name: stl(body, out / f"{name}.stl") for name, body in printed.items()}
    # print plate: tray as modelled, lid turned over beside it (the turn puts it at y < 0); both stand on z = 0
    lid_print = lid.rotate((0, 0, p.Z / 2), (1, 0, p.Z / 2), 180).translate((0, -6, 0))
    print_bodies = cq.Workplane("XY").add(tray.vals()).add(lid_print.vals())
    layout = {"tray": tray, "lid": lid_print}
    extra_y = 0.0
    for name, body in extra.items():
        # The retainers print with their flat outer face down, keeping the spring arms in the layer plane.
        flat = body if name == "magnet_cover" else body.rotate((0, 0, 0), (1, 0, 0), 180)
        b = flat.val().BoundingBox()
        placed = flat.translate((p.X + 6 - b.xmin, extra_y - b.ymin, -b.zmin))
        print_bodies = print_bodies.add(placed.vals())
        layout[name] = placed
        extra_y += b.ylen + 4
    plate = stl(print_bodies, out / "print_plate.stl")
    (out / "print_layout.json").write_text(json.dumps({name: [[b.xmin, b.ymin, b.zmin], [b.xmax, b.ymax, b.zmax]]
        for name, body in layout.items() for b in [body.val().BoundingBox()]}, indent=1))
    for name, m in meshes.items():
        rows.append((f"{name}.stl is watertight", f"{len(m.faces)} triangles, {m.volume / 1000:.2f} cm3", "watertight", m.is_watertight))
    rows.append(("print_plate.stl stands on z = 0", f"{plate.bounds[0][2]:.3f}", "0", abs(plate.bounds[0][2]) < 1e-3))

    bodies = []
    for name, body in {**printed, **parts}.items():
        m = stl(body, out / "render" / f"{name}.stl")
        bodies.append({"body": name, "file": f"{name}.stl", "explode_offset": [0, 0, EXPLODE.get(name, 15)],
                       "bbox_min": [round(float(v), 3) for v in m.bounds[0]], "bbox_max": [round(float(v), 3) for v in m.bounds[1]]})
    (out / "render" / "manifest.json").write_text(json.dumps({
        "units": "mm", "frame": "card frame of cad/shell.py, assembled position",
        "card": [p.X, p.Y, p.Z], "ring_centre": [p.ring_cx, p.ring_cy], "switch": p.sw_name,
        "microphone": "GY-MAX4466", "printed_parts": list(printed), "bodies": bodies}, indent=1))
    (out / "params.json").write_text(json.dumps({
        "variant": variant, **asdict(p), "groove_depth": p.groove_depth, "ring_z0": p.ring_z0,
        "sw_yf": p.sw_yf, "sw_zc": p.sw_zc, "mic_cx": p.mic_cx, "mic_cy": p.mic_cy,
        "mic_top": p.mic_top, "mic_pocket": None if p.layout == "ring" else p.mic_pocket,
        "grille": grille(p), "sw_recess": p.sw_recess}, indent=1))

    ok = all(r[3] for r in rows)
    name = f"TESSERA {variant}"
    lines = ["# Shell checks", "", f"Written by `cad/shell.py`. {name}: switch {p.sw_name}, microphone board GY-MAX4466. Card {p.X} x {p.Y} x {p.Z} mm.",
             "One dimension is measured on a real part: the 8.86 mm overall microphone assembly, including underside components. "
             "Every other value is a design value.", "",
             "| Check | Value | Limit | Result |", "|---|---|---|---|"]
    lines += [f"| {n} | {v} | {lim} | {'pass' if k else '**FAIL**'} |" for n, v, lim, k in rows]
    lines += ["", f"{sum(r[3] for r in rows)} of {len(rows)} pass."]
    (out / "checks.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines[5:]))
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
