# Shell checks

Written by `cad/shell.py`. TESSERA square: switch SS12F15G5, microphone board GY-MAX4466. Card 56.6 x 56.6 x 10.8 mm.
One dimension is measured on a real part: the 8.86 mm overall microphone assembly, including underside components. Every other value is a design value.

| Check | Value | Limit | Result |
|---|---|---|---|
| Ring-sized square | 56.6 × 56.6 | groove OD + 2 mm | pass |
| Ring centred on both axes | 28.3 / 28.3 | half the case width | pass |
| Overall thickness | 10.8 | <= 10.8 mm | pass |
| Measured mic total, including underside components | 8.86 | 8.86 mm | pass |
| Phone-side magnet skin: thickness / missing volume | 0.40 / 0.000 | >= 0.4 mm / 0 mm3 | pass |
| Internal magnet cover: thickness / missing volume | 0.40 / 0.000 | >= 0.4 mm / 0 mm3 | pass |
| Ring drops in from the open inside after printing | 0.000 | 0 mm3 in vertical insertion path | pass |
| Cover overlaps magnet radially | 0.05 | >= 0.05 mm | pass |
| Internal cover snap strain | 1.63% | <= 2.5% | pass |
| Internal cover catches engage | 0.340 | > 0 mm3 on upward probe | pass |
| Cover insertion with tabs flexed, before electronics | 0.000 | 0 mm3 along insertion path | pass |
| No mid-print magnet insertion | inside | inside | pass |
| Ring radial fit, outer / inner | 0.25 / 0.30 | >= 0.2 mm | pass |
| No protrusion toward the phone | -0.000 | >= 0 | pass |
| Logo relief inside the central recess | 22.0 / 0.4 | 22 mm / 0.4 mm; full mark clear of magnet band | pass |
| Camera-end distance above ring centre | 28.3 | < 28.51 | pass |
| Actual complete assembly envelope | 56.60 × 56.60 × 10.80 | 56.6 × 56.6 × 10.8 mm | pass |
| module: largest overlap with a printed part | 0.000 (tray) | 0 mm3 | pass |
| microphone: largest overlap with a printed part | 0.000 (tray) | 0 mm3 | pass |
| cell: largest overlap with a printed part | 0.000 (tray) | 0 mm3 | pass |
| switch: largest overlap with a printed part | 0.000 (tray) | 0 mm3 | pass |
| switch legs: largest overlap with a printed part | 0.000 (tray) | 0 mm3 | pass |
| ring: largest overlap with a printed part | 0.000 (tray) | 0 mm3 | pass |
| module / microphone: overlap | 0.000 | 0 mm3 | pass |
| module / cell: overlap | 0.000 | 0 mm3 | pass |
| module / switch: overlap | 0.000 | 0 mm3 | pass |
| module / switch legs: overlap | 0.000 | 0 mm3 | pass |
| module / ring: overlap | 0.000 | 0 mm3 | pass |
| microphone / cell: overlap | 0.000 | 0 mm3 | pass |
| microphone / switch: overlap | 0.000 | 0 mm3 | pass |
| microphone / switch legs: overlap | 0.000 | 0 mm3 | pass |
| microphone / ring: overlap | 0.000 | 0 mm3 | pass |
| cell / switch: overlap | 0.000 | 0 mm3 | pass |
| cell / switch legs: overlap | 0.000 | 0 mm3 | pass |
| cell / ring: overlap | 0.000 | 0 mm3 | pass |
| switch / ring: overlap | 0.000 | 0 mm3 | pass |
| switch legs / ring: overlap | 0.000 | 0 mm3 | pass |
| tray / lid: overlap | 0.000 | 0 mm3 | pass |
| tray / module_clip_1: overlap | 0.000 | 0 mm3 | pass |
| tray / module_clip_2: overlap | 0.000 | 0 mm3 | pass |
| tray / mic_clip: overlap | 0.000 | 0 mm3 | pass |
| tray / magnet_cover: overlap | 0.000 | 0 mm3 | pass |
| lid / module_clip_1: overlap | 0.000 | 0 mm3 | pass |
| lid / module_clip_2: overlap | 0.000 | 0 mm3 | pass |
| lid / mic_clip: overlap | 0.000 | 0 mm3 | pass |
| lid / magnet_cover: overlap | 0.000 | 0 mm3 | pass |
| module_clip_1 / module_clip_2: overlap | 0.000 | 0 mm3 | pass |
| module_clip_1 / mic_clip: overlap | 0.000 | 0 mm3 | pass |
| module_clip_1 / magnet_cover: overlap | 0.000 | 0 mm3 | pass |
| module_clip_2 / mic_clip: overlap | 0.000 | 0 mm3 | pass |
| module_clip_2 / magnet_cover: overlap | 0.000 | 0 mm3 | pass |
| mic_clip / magnet_cover: overlap | 0.000 | 0 mm3 | pass |
| tray is one solid | 1 | 1 | pass |
| lid is one solid | 1 | 1 | pass |
| module_clip_1 is one solid | 1 | 1 | pass |
| module_clip_2 is one solid | 1 | 1 | pass |
| mic_clip is one solid | 1 | 1 | pass |
| magnet_cover is one solid | 1 | 1 | pass |
| module_clip_1: bearing area on bare PCB | 3.50 | >= 3 mm2 | pass |
| module_clip_2: bearing area on bare PCB | 3.91 | >= 3 mm2 | pass |
| mic_clip: bearing area on bare PCB | 46.35 | >= 3 mm2 | pass |
| Capsule face below grille | 0.24 | 0.1 .. 0.5 mm | pass |
| Lid snap strain | 1.92% | <= 2.5% | pass |
| Lid catch 1 retained after ring entry relief | 0.428 | > 0 mm3 on upward probe | pass |
| Lid catch 2 retained after ring entry relief | 0.464 | > 0 mm3 on upward probe | pass |
| Lid catch 3 retained after ring entry relief | 0.464 | > 0 mm3 on upward probe | pass |
| Lid catch 4 retained after ring entry relief | 0.464 | > 0 mm3 on upward probe | pass |
| Required screw hardware | 0 | 0 | pass |
| module_clip_1: insertion strain | 1.39% | <= 2.5% | pass |
| module_clip_1: catch engaged under internal ledge | 0.040 | > 0 mm3 on upward probe | pass |
| module_clip_1: fully deflected insertion clearance | 0.000 | 0 mm3 | pass |
| module_clip_2: insertion strain | 1.39% | <= 2.5% | pass |
| module_clip_2: catch engaged under internal ledge | 0.040 | > 0 mm3 on upward probe | pass |
| module_clip_2: fully deflected insertion clearance | 0.000 | 0 mm3 | pass |
| mic_clip: insertion strain | 1.28% | <= 2.5% | pass |
| mic_clip: catch engaged under internal ledge | 0.040 | > 0 mm3 on upward probe | pass |
| mic_clip: fully deflected insertion clearance | 0.000 | 0 mm3 | pass |
| red_cell: smallest wire clearance | 0.050 (cell) | >= 0 mm | pass |
| black_cell: smallest wire clearance | 0.050 (cell) | >= 0 mm | pass |
| red_switch: smallest wire clearance | 0.071 (switch) | >= 0 mm | pass |
| white: smallest wire clearance | 0.406 (magnet_cover) | >= 0 mm | pass |
| black_mic: smallest wire clearance | 0.400 (mic_capsule) | >= 0 mm | pass |
| yellow: smallest wire clearance | 0.206 (module_antenna) | >= 0 mm | pass |
| red_cell / black_cell: wire clearance | 0.100 | >= 0 mm | pass |
| red_cell / red_switch: wire clearance | 1.447 | >= 0 mm | pass |
| red_cell / white: wire clearance | 17.725 | >= 0 mm | pass |
| red_cell / black_mic: wire clearance | 17.141 | >= 0 mm | pass |
| red_cell / yellow: wire clearance | 15.409 | >= 0 mm | pass |
| black_cell / red_switch: wire clearance | 0.300 | >= 0 mm | pass |
| black_cell / white: wire clearance | 2.278 | >= 0 mm | pass |
| black_cell / black_mic: wire clearance | 1.108 | >= 0 mm | pass |
| black_cell / yellow: wire clearance | 1.900 | >= 0 mm | pass |
| red_switch / white: wire clearance | 0.230 | >= 0 mm | pass |
| red_switch / black_mic: wire clearance | 0.100 | >= 0 mm | pass |
| red_switch / yellow: wire clearance | 0.100 | >= 0 mm | pass |
| white / black_mic: wire clearance | 0.100 | >= 0 mm | pass |
| white / yellow: wire clearance | 0.100 | >= 0 mm | pass |
| black_mic / yellow: wire clearance | 0.230 | >= 0 mm | pass |
| tray.stl is watertight | 4540 triangles, 6.86 cm3 | watertight | pass |
| lid.stl is watertight | 6080 triangles, 4.42 cm3 | watertight | pass |
| module_clip_1.stl is watertight | 46 triangles, 0.02 cm3 | watertight | pass |
| module_clip_2.stl is watertight | 46 triangles, 0.02 cm3 | watertight | pass |
| mic_clip.stl is watertight | 78 triangles, 0.12 cm3 | watertight | pass |
| magnet_cover.stl is watertight | 1156 triangles, 1.58 cm3 | watertight | pass |
| print_plate.stl stands on z = 0 | -0.000 | 0 | pass |

105 of 105 pass.
