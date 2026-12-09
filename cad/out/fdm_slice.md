# FDM slice checks

Written by `cad/fdm_plate.py` from a slice of `print_plate.3mf` by the Bambu Studio command line: Bambu Lab P2S 0.4 nozzle, 0.20mm Standard @BBL P2S, Bambu PETG Basic @BBL P2S 0.4 nozzle.
Supports: enable_support = 1, support_type = normal(manual), support_on_build_plate_only = 1, raft_first_layer_expansion = 0. Estimated print time: 40m 46s.

| Check | Value | Limit | Result |
|---|---|---|---|
| Groove ceiling triangles painted as support enforcers | 126 | > 0 | pass |
| Support moves in the groove / elsewhere on the tray | 1109 / 0 | > 0 / 0 | pass |
| Support moves on the bed beside the tray, first layer only | 4 | first layer | pass |
| Top layer of the support (groove ceiling at 1.20) | 1.00 | 0.95 .. 1.05 | pass |
| Groove centre line without support within 1.5 mm, top support layer | 0 deg of 360 | 0 | pass |

5 of 5 pass.
