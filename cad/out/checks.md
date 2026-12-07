# Shell checks

Written by `cad/shell.py`. Switch: SS-12D00G3. Card 85.6 x 56.6 x 7.0 mm.
Every value is a design value: no part has been printed or measured.

| Check | Value | Limit | Result |
|---|---|---|---|
| Ring groove rim to the nearest card edge | 1.00 (x = 85.6) | >= 1.0 | pass |
| Ring face below the phone face | 0.10 | 0.05 .. 0.3 | pass |
| Radial play of the ring in the groove | 0.25 / 0.30 | >= 0.2 | pass |
| Floor left over the groove | 0.60 | >= 0.6 (3 layers) | pass |
| Groove clear of the low floor | 7.40 | >= 1.0 | pass |
| Card end above the ring centre | 28.30 | < 28.51 (iPhone 16 Pro), 30.10 (iPhone 16) | pass |
| module: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| cell: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| switch: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| piezo: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| ring: volume shared with tray / lid | 0.000 / 0.000 mm3 | 0 | pass |
| tray and lid share no volume | 0.000 mm3 | 0 | pass |
| Lid above the swollen cell | 0.70 | >= 0.3 | pass |
| Cell bay play, length / width | 0.90 / 0.60 | >= 0.5 | pass |
| Lid above the USB shell | 1.04 | >= 0.5 | pass |
| Lid above the tallest module part | 1.10 | >= 0.5 | pass |
| USB shell front behind the card edge | 0.10 | 0 .. 0.3 | pass |
| Switch knob tip below the card edge | 0.20 | >= 0 | pass |
| Lid clamp ring to the piezo disc | 0.05 | 0 .. 0.15 | pass |
| Piezo ledge under the disc rim | 1.50 | >= 1.0 | pass |
| Snap tab strain (uniform beam, root thickness) | 1.92 % | <= 2.5 % | pass |
| Module latch strain | 0.74 % | <= 2.5 % | pass |
| tray is one solid | 1 | 1 | pass |
| lid is one solid | 1 | 1 | pass |
| tray.stl is watertight | 2952 triangles, 9.77 cm3 | watertight | pass |
| lid.stl is watertight | 6168 triangles, 4.70 cm3 | watertight | pass |
| print_plate.stl stands on z = 0 | -0.000 | 0 | pass |

27 of 27 pass.
