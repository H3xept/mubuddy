# Shell checks

Written by `cad/shell.py`. TESSERA square: switch SS12F15G5, microphone board GY-MAX4466. Card 56.6 x 56.6 x 13.4 mm.
One dimension is measured on a real part: the 8.86 mm overall microphone assembly, including underside components. Every other value is a design value.

| Check | Value | Limit | Result |
|---|---|---|---|
| Ring-sized square | 56.6 × 56.6 | groove OD + 2 mm | pass |
| Ring centred on both axes | 28.3 / 28.3 | half the case width | pass |
| Overall thickness | 13.4 | 13.4 mm for the reported 1–2 mm mic interference | pass |
| Measured mic total, including underside components | 8.86 | 8.86 mm | pass |
| Phone-side magnet skin: thickness / missing volume | 0.20 / 0.000 | >= 0.2 mm / 0 mm3 | pass |
| Internal magnet cover: thickness / missing volume | 0.40 / 0.000 | >= 0.4 mm / 0 mm3 | pass |
| Ring drops in from the open inside after printing | 0.000 | 0 mm3 in vertical insertion path | pass |
| Cover overlaps magnet radially | 0.05 | >= 0.05 mm | pass |
| Internal cover snap strain | 1.63% | <= 2.5% | pass |
| Internal cover catches engage | 0.340 | > 0 mm3 on upward probe | pass |
| Cover insertion with tabs flexed, before electronics | 0.000 | 0 mm3 along insertion path | pass |
| No mid-print magnet insertion | inside | inside | pass |
| Ring radial fit, outer / inner | 0.25 / 0.30 | >= 0.2 mm | pass |
| No protrusion toward the phone | -0.000 | >= 0 | pass |
| Logo relief on the outward lid | 22.0 / 0.4 | 22 mm / 0.4 mm; clear of microphone grille | pass |
| Logo visibly raised on outward face | 0.0031 / 0.0000 | mark > 0 / recessed field = 0 mm3 | pass |
| Camera-end distance above ring centre | 28.3 | < 28.51 | pass |
| Actual complete assembly envelope | 56.60 × 56.60 × 13.40 | 56.6 × 56.6 × 13.4 mm | pass |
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
| tray / magnet_cover: overlap | 0.000 | 0 mm3 | pass |
| lid / magnet_cover: overlap | 0.000 | 0 mm3 | pass |
| tray is one solid | 1 | 1 | pass |
| lid is one solid | 1 | 1 | pass |
| magnet_cover is one solid | 1 | 1 | pass |
| Only three printed pieces | 3 | tray, lid, internal magnet cover | pass |
| Plain continuous phone-contact face | 0.000 | 0 mm3 missing; no logo or clip slots | pass |
| All 19 microphone ports open outward | 0.000 | 0 mm3 blocking the outward skin | pass |
| Capsule face below outward grille | 2.84 | >= 2.8 mm nominal | pass |
| Added microphone closure clearance | 2.60 | >= 2.6 mm versus previous case | pass |
| module_front: integral clip thickness / width | 1.1 / 3.6 | >= 1.1 / 3.6 mm | pass |
| module_front: insertion strain | 2.41% | <= 2.5% | pass |
| module_front: direct PCB retention | 0.046 | > 0 mm3 on upward PCB probe | pass |
| module_front: fully deflected insertion clearance | 0.000 | 0 mm3 | pass |
| module_rear: integral clip thickness / width | 1.1 / 3.6 | >= 1.1 / 3.6 mm | pass |
| module_rear: insertion strain | 2.41% | <= 2.5% | pass |
| module_rear: direct PCB retention | 0.046 | > 0 mm3 on upward PCB probe | pass |
| module_rear: fully deflected insertion clearance | 0.000 | 0 mm3 | pass |
| microphone: integral clip thickness / width | 1.1 / 3.6 | >= 1.1 / 3.6 mm | pass |
| microphone: insertion strain | 2.19% | <= 2.5% | pass |
| microphone: direct PCB retention | 0.032 | > 0 mm3 on upward PCB probe | pass |
| microphone: fully deflected insertion clearance | 0.000 | 0 mm3 | pass |
| Lid snap strain | 0.70% | <= 2.5% | pass |
| Lid catch 1 retained after ring entry relief | 0.428 | > 0 mm3 on upward probe | pass |
| Lid catch 2 retained after ring entry relief | 0.464 | > 0 mm3 on upward probe | pass |
| Lid catch 3 retained after ring entry relief | 0.464 | > 0 mm3 on upward probe | pass |
| Lid catch 4 retained after ring entry relief | 0.464 | > 0 mm3 on upward probe | pass |
| Required screw hardware | 0 | 0 | pass |
| red_cell: smallest wire clearance | 0.050 (cell) | >= 0 mm | pass |
| black_cell: smallest wire clearance | 0.050 (cell) | >= 0 mm | pass |
| red_switch: smallest wire clearance | 0.071 (switch) | >= 0 mm | pass |
| white: smallest wire clearance | 0.406 (magnet_cover) | >= 0 mm | pass |
| black_mic: smallest wire clearance | 0.170 (tray) | >= 0 mm | pass |
| yellow: smallest wire clearance | 0.170 (tray) | >= 0 mm | pass |
| red_cell / black_cell: wire clearance | 0.100 | >= 0 mm | pass |
| red_cell / red_switch: wire clearance | 1.447 | >= 0 mm | pass |
| red_cell / white: wire clearance | 17.725 | >= 0 mm | pass |
| red_cell / black_mic: wire clearance | 17.194 | >= 0 mm | pass |
| red_cell / yellow: wire clearance | 17.004 | >= 0 mm | pass |
| black_cell / red_switch: wire clearance | 0.300 | >= 0 mm | pass |
| black_cell / white: wire clearance | 2.278 | >= 0 mm | pass |
| black_cell / black_mic: wire clearance | 1.308 | >= 0 mm | pass |
| black_cell / yellow: wire clearance | 0.762 | >= 0 mm | pass |
| red_switch / white: wire clearance | 0.230 | >= 0 mm | pass |
| red_switch / black_mic: wire clearance | 0.100 | >= 0 mm | pass |
| red_switch / yellow: wire clearance | 0.230 | >= 0 mm | pass |
| white / black_mic: wire clearance | 0.100 | >= 0 mm | pass |
| white / yellow: wire clearance | 0.902 | >= 0 mm | pass |
| black_mic / yellow: wire clearance | 0.200 | >= 0 mm | pass |
| tray.stl is watertight | 2870 triangles, 7.83 cm3 | watertight | pass |
| lid.stl is watertight | 11972 triangles, 4.35 cm3 | watertight | pass |
| magnet_cover.stl is watertight | 1000 triangles, 1.56 cm3 | watertight | pass |
| print_plate.stl stands on z = 0 | -0.000 | 0 | pass |

92 of 92 pass.
