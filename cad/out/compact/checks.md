# Shell checks

Written by `cad/shell.py`. TESSERA compact: switch SS12F15G5, microphone board GY-MAX4466. Card 78.2 x 56.6 x 11.8 mm.
One dimension is measured on a real part: the 8.86 mm of the microphone board with its capsule. Every other value is a design value.

| Check | Value | Limit | Result |
|---|---|---|---|
| Ring groove rim to the nearest card edge | 1.00 (y = 0) | >= 1.0 | pass |
| Ring face below the phone face | 0.10 | 0.05 .. 0.3 | pass |
| Radial play of the ring in the groove | 0.25 / 0.30 | >= 0.2 | pass |
| Floor left over the groove | 1.10 | >= 0.6 (3 layers) | pass |
| Low floor to the ring groove | 1.00 | >= 1.0 | pass |
| Switch floor recess clear of the ring groove, or its floor over the groove | floor 0.60 over it | >= 0.8 / >= 0.6 (3 layers) | pass |
| Microphone floor pocket clear of the ring groove | 4.72 | >= 0.8 | pass |
| Floor over the groove, 0.6 thick and 0.8 past each edge: volume missing | 0.000 mm3 | 0 | pass |
| Card end above the ring centre | 28.30 | < 28.51 (iPhone 16 Pro), 30.10 (iPhone 16) | pass |
| module: volume shared with tray (the latch pad alone, which a board of 33.0 bends back 0.2) / lid | 0.640 / 0.000 mm3 | 0.640 / 0 | pass |
| cell: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| switch: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| microphone: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| ring: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| tray and lid share no volume | 0.000 mm3 | 0 | pass |
| Lid above the swollen cell | 2.40 | >= 0.3 | pass |
| Cell bay play, length / width | 0.90 / 0.60 | >= 0.5 | pass |
| USB window: lowest / highest shell underside it takes, below the board top | 1.85 / 0.60 | >= 1.6 (flush with the board underside) / <= 0.8 | pass |
| Lid above the USB shell | 4.44 | >= 0.5 | pass |
| Wall over the USB window | 3.84 | >= 0.6 (3 layers) | pass |
| Lid above the tallest module part | 4.90 | >= 0.5 | pass |
| USB shell front behind the card edge | 0.20 | 0 .. 0.3 | pass |
| Switch knob tip inside the card edge | 0.20 | 0 .. 1.0 | pass |
| Switch body to its floor / to the lid | 0.20 / 0.20 | >= 0.1 | pass |
| Lid over the switch body | 3.80 | >= 0.8 (4 layers) | pass |
| Floor under the switch body | 1.80 | >= 0.6 (3 layers) | pass |
| Thumb bay beside the knob's sweep, each side | 4.90 | >= 4.0 | pass |
| Capsule face to the grille skin | 0.24 | 0.1 .. 0.5 | pass |
| Grille skin over the capsule | 0.40 | >= 0.4 (2 layers) | pass |
| Grille: web between its 19 holes | 0.80 | >= 0.8 (2 lines) | pass |
| Grille inside the capsule face | 0.25 | >= 0 | pass |
| Capsule in the lid recess, radial play | 0.45 | >= 0.3 | pass |
| Floor under the microphone parts | 0.60 | >= 0.6 (3 layers) | pass |
| Microphone parts above their floor | 0.20 | >= 0.1 | pass |
| Snap tab strain (uniform beam, root thickness) | 1.92 % | <= 2.5 % | pass |
| Module latch strain at full bend | 1.19 % | <= 2.5 % | pass |
| Module ends: play at the wall slot / latch pad in front of the far edge | 0.00 / 0.20 | 0 .. 0.05 / 0.1 .. 0.3 | pass |
| Stops behind the far edge, at the corner x0 / x1 | 0.50 / 0.50 | 0.4 .. 0.6 (the longest board, 33.4) | pass |
| Latch arm: room to bend back | 1.20 | >= 1.20 (pad, longest board and hook reach) | pass |
| Latch arm at full bend to the microphone board | 0.10 | >= 0 | pass |
| Module to its guide posts, each side | 0.30 | 0.25 .. 0.35 | pass |
| Latch hook: reach over a board on the pad / play above a board of 1.6 | 0.60 / 0.30 | >= 0.5 / 0.25 .. 0.35 | pass |
| Room for a solder joint under each of the five wired pads, 2.0 across and 0.7 deep: volume the tray takes | 0.000 mm3 | 0 | pass |
| Wires of 1.3 mm: smallest gap to the tray / to the lid | 0.05 / 1.52 | >= 0 | pass |
| Wires: smallest gap to a part they pass | 0.60 (cell) | >= 0 | pass |
| Wires: smallest gap between two of them | 0.04 (red_cell, black_cell) | >= 0 | pass |
| Wire channel between the wall x = 0 and the module's posts | 2.90 | >= 2.8 (two wires side by side) | pass |
| Wire on the B+ or B- pad to the wall y = 0 | 0.22 | >= 0.2 | pass |
| tray is one solid | 1 | 1 | pass |
| lid is one solid | 1 | 1 | pass |
| tray.stl is watertight | 2572 triangles, 12.23 cm3 | watertight | pass |
| lid.stl is watertight | 6332 triangles, 6.42 cm3 | watertight | pass |
| print_plate.stl stands on z = 0 | -0.000 | 0 | pass |

53 of 53 pass.
