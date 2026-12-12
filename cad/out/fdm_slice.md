# FDM slice checks

Written by `cad/fdm_plate.py` from a slice of `print_plate.3mf` by the Bambu Studio command line: Bambu Lab P2S 0.4 nozzle, 0.20mm Standard @BBL P2S, Bambu PETG Basic @BBL P2S 0.4 nozzle.
No print pause or supports; ring and internal cover install after printing. Estimated print time: 36m 43s.

| Check | Value | Limit | Result |
|---|---|---|---|
| Mid-print magnet insertion pauses | 0 | 0 | pass |
| Support moves | 0 | 0 | pass |
| Tray toolpaths blocking the ring loading path | 0 | 0 | pass |
| Printed phone-facing skin under the ring | 452 | > 0 moves | pass |
| Custom magnet-pause metadata | False | False | pass |
| Centre logo connected at z = 0.2 mm | 1 | 1 connected deposition | pass |
| Centre logo connected at z = 0.4 mm | 1 | 1 connected deposition | pass |
| tray: sliced separately on the plate | 28460 | > 0 extrusion moves | pass |
| lid: sliced separately on the plate | 7759 | > 0 extrusion moves | pass |
| module_clip_1: sliced separately on the plate | 136 | > 0 extrusion moves | pass |
| module_clip_2: sliced separately on the plate | 134 | > 0 extrusion moves | pass |
| mic_clip: sliced separately on the plate | 302 | > 0 extrusion moves | pass |
| magnet_cover: sliced separately on the plate | 6074 | > 0 extrusion moves | pass |

13 of 13 pass.
