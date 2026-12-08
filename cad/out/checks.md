# Shell checks

Written by `cad/shell.py`. Switch SS12F15G5, microphone board GY-MAX4466. Card 85.6 x 56.6 x 9.0 mm.
Every value is a design value: no part has been printed or measured.

| Check | Value | Limit | Result |
|---|---|---|---|
| Ring groove rim to the nearest card edge | 1.00 (x = 85.6) | >= 1.0 | pass |
| Ring face below the phone face | 0.10 | 0.05 .. 0.3 | pass |
| Radial play of the ring in the groove | 0.25 / 0.30 | >= 0.2 | pass |
| Floor left over the groove | 1.10 | >= 0.6 (3 layers) | pass |
| Groove clear of the low floor | 6.00 | >= 1.0 | pass |
| Switch floor recess clear of the ring groove | 0.93 | >= 0.8 | pass |
| Microphone floor pocket clear of the ring groove | 11.87 | >= 0.8 | pass |
| Card end above the ring centre | 28.30 | < 28.51 (iPhone 16 Pro), 30.10 (iPhone 16) | pass |
| module: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| cell: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| switch: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| microphone: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| ring: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| tray and lid share no volume | 0.000 mm3 | 0 | pass |
| Lid above the swollen cell | 1.70 | >= 0.3 | pass |
| Cell bay play, length / width | 0.90 / 0.60 | >= 0.5 | pass |
| Lid above the USB shell | 2.04 | >= 0.5 | pass |
| Lid above the tallest module part | 2.10 | >= 0.5 | pass |
| USB shell front behind the card edge | 0.20 | 0 .. 0.3 | pass |
| Switch knob tip inside the card edge | 0.20 | 0 .. 1.0 | pass |
| Switch body to its floor / to the lid | 0.20 / 0.20 | >= 0.1 | pass |
| Floor under the switch body | 1.30 | >= 0.6 (3 layers) | pass |
| Thumb bay beside the knob's sweep, each side | 4.90 | >= 4.0 | pass |
| Capsule face to the grille skin | 0.20 | 0.1 .. 0.5 | pass |
| Grille skin over the capsule | 0.40 | >= 0.4 (2 layers) | pass |
| Grille: web between its 19 holes | 0.80 | >= 0.8 (2 lines) | pass |
| Grille inside the capsule face | 0.25 | >= 0 | pass |
| Capsule in the lid recess, radial play | 0.45 | >= 0.3 | pass |
| Floor under the microphone parts | 0.60 | >= 0.6 (3 layers) | pass |
| Microphone parts above their floor | 0.20 | >= 0.1 | pass |
| Snap tab strain (uniform beam, root thickness) | 1.92 % | <= 2.5 % | pass |
| Module latch strain | 0.74 % | <= 2.5 % | pass |
| Module end play: at the wall slot / at the latch | 0.00 / 0.00 | 0 .. 0.05 (the latch is the spring) | pass |
| Module to its guide posts, each side | 0.10 | 0.05 .. 0.15 | pass |
| Latch hook: reach over the module / play above it | 0.60 / 0.10 | >= 0.5 / 0.05 .. 0.2 | pass |
| Wires of 1.3 mm: smallest gap to the tray / to the lid | 0.05 / 0.55 | >= 0 | pass |
| Wires: smallest gap to a part they pass | 0.60 (cell) | >= 0 | pass |
| Wires: smallest gap between two of them | 0.05 (red_switch, black_mic) | >= 0 | pass |
| Wire channel between the wall x = 0 and the module's posts | 2.90 | >= 2.8 (two wires side by side) | pass |
| Wire on the B+ or B- pad to the wall y = 0 | 0.22 | >= 0.2 | pass |
| tray is one solid | 1 | 1 | pass |
| lid is one solid | 1 | 1 | pass |
| tray.stl is watertight | 2486 triangles, 12.05 cm3 | watertight | pass |
| lid.stl is watertight | 6316 triangles, 6.86 cm3 | watertight | pass |
| print_plate.stl stands on z = 0 | -0.000 | 0 | pass |

45 of 45 pass.
