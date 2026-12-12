# TESSERA: the printed enclosure for the HIDPhone board

The latest model is **56.6 × 56.6 × 10.8 mm**, centred on the **54.1 mm magnet ring**. Board retention is **screw-free**, using three printed compliant snap retainers. The 54.6 mm ring pocket has a 1.0 mm rim on each side of the square. The phone-facing skin and the removable internal magnet cover are each 0.4 mm thick over the ring. **Load the ring from inside after printing, then snap in the cover. No print pause, glue or screws.**

**Status: CAD and sliced toolpaths are checked; this version has not been physically printed.** The owner confirmed that **8.86 mm is the microphone assembly's total height, including the components under the PCB**. The previous model counted those components twice. This model uses that corrected total; the individual board and component dimensions remain design assumptions.

The 78.2 mm square is superseded. The new footprint is about 48% smaller and the body is 1.6 mm thinner. The battery, module, microphone and switch have been repositioned without scaling their geometry.

## Files and rebuild

| Path | Content |
|---|---|
| `shell.py` | Parameters, bought-part geometry, rectangular variants and export pipeline. Defaults to the latest square. |
| `ring_square.py` | Ring-sized layout, individual mic component pockets, compliant snap retainers, routing and geometry checks. |
| `logo.png`, `logo.json` | The supplied logo and its traced white shapes. The black image background is excluded from the emboss. |
| `fdm_plate.py` | Resolves the installed Bambu presets, creates the 3MF, slices and checks the actual G-code, including the absence of a magnet insertion pause. |
| `preview.py`, `mesh_render.py` | Preview from the exported meshes, including the phone-facing logo and a magnet cutaway. |
| `out/TESSERA-56.6x56.6x10.8-inside-ring-logo-v2.3mf` | Latest print project: all six printed pieces, PETG, P2S 0.4 nozzle, 0.2 mm layers, Textured PEI Plate. |
| `out/TESSERA-56.6-inside-ring.zip` | Post-print magnet-loading handoff with print project, individual meshes, STEP, source, instructions and check reports. |
| `out/print_plate.3mf` | Rebuild output, identical to the named latest project when packaged. |
| `out/` | Individual STL and STEP files, assembly STEP, combined plate STL, parameters, preview and check reports. |
| `out/render/` | Assembly meshes and previews; generated and ignored by git. |
| `out/compact/`, `deck/` | Earlier rectangular files and presentation. These do not describe the latest square. |

```
uv run cad/shell.py
uv run cad/fdm_plate.py
uv run cad/preview.py
```

The first two commands return status 1 when their checks fail. `fdm_plate.py` finds Bambu Studio in `/Applications`; `BAMBU_STUDIO` can select another installed binary. Its inherited presets and G-code includes are fully resolved before slicing.

`--set NAME=VALUE` overrides a parameter. `--out DIR` keeps `cad/out` untouched. `--variant wide-square` rebuilds the superseded 78.2 mm square, while `card` and `compact` rebuild the earlier rectangular models. The ring-sized layout checks its specific component arrangement; changing a part can require rerouting wires or moving a retainer.

## Size, magnets and logo

x and y run from 0 to 56.6 mm. z = 0 is the phone contact plane and z = 10.8 is the lid face. The x = 56.6 edge points toward the cameras. The outer corners have a 3.2 mm radius.

| Feature | Dimension / position |
|---|---|
| Magnet ring | OD 54.1 / ID 46.0 × 1.0 mm; centre (28.3, 28.3) |
| Internal annular pocket | OD 54.6 / ID 45.4; z = 0.4 to 1.6 |
| Ring position | z = 0.4 to 1.4; 0.2 mm of axial play above it |
| Skin facing the phone | 0.4 mm, two 0.2 mm layers |
| Removable internal cover | 0.4 mm over the ring, z = 1.6 to 2.0; circular deck OD 54.2 |
| Ring loading clearance | OD 54.6, open from the electronics side before the internal cover is fitted |
| Rim beyond the pocket | 1.0 mm to all four edges |
| Logo | Original white mark, 22 mm across, centred at (28.3, 28.3), facing the phone |
| Emboss | Raised 0.4 mm above a recessed central field; the top of the mark is flush with z = 0 |

The ring drops into the case from the open electronics side **after the print is finished**. The phone-facing floor remains continuous. A separate thin internal cover snaps over the ring to retain it and isolate it from the electronics. This cover also carries the central board seats and several board-retainer sockets. Its four spring tabs catch in blind internal wall recesses. The 0.35 mm insertion bend gives a calculated peak strain of 1.63%; actual snap force and durability still need a print test.

`out/magnet_loading.png` shows the actual open tray with the ring installed and the internal cover beside it. No material has been cut away for this view. Remove the electronics before releasing the four tabs and lifting the cover; the ring remains accessible for replacement.

The logo sits entirely inside the ring's central opening. The centre symbol has a 0.15 mm outward stroke offset so its diagonal remains connected in the first two sliced layers; the eight rays keep their original outlines. Its recess does not thin the material under the magnets, and its raised top does not add distance between the phone and the ring. `out/phone_back.png` shows this face in the correct reading orientation.

## Component placement and retention

| Part | Position / retention |
|---|---|
| Module | x = 3.4 to 21.18, y = 1.2 to 34.2. USB through the y = 0 edge, supported pedestal, close guides and two end stops. Two removable printed snap retainers bear on bare PCB near its right edge. |
| Cell 503040 | x = 24.2 to 54.7, y = 2.55 to 45.55. Close bay with a wire exit and stops at its ends. The swelling envelope remains clear of every printed part. |
| Microphone | x = 1.9 to 22.7, y = 35.2 to 49.0, underside of PCB at z = 2.8. Turned 180° from the rectangular layout so its tall underside components sit within the ring's opening. An L-shaped printed snap retainer holds the bare edges. |
| Switch | Centre x = 40, on the y = 56.6 edge. Its body is beyond the cell end; its legs turn upward into the wiring space. The lid closes its pocket. |

The board retainers stay installed while the lid is off. The case floor stays closed beneath every retention feature. The module's clamped areas have support underneath, and the microphone seat has individual pockets around its underside components. The lid still uses four snap tabs and a toe.

The retainers require **no screws or other fasteners**. Each has a fixed toe and a compliant latch that engages an internal ledge by 0.25 mm. The two module fingers are 0.6 mm thick with a 4.4 mm clear flex length; the microphone finger has a 4.6 mm clear flex length. A 0.30 mm insertion bend gives calculated peak strains of 1.39% and 1.28%, below the 2.5% design limit. These calculations do not prove printed-part strength or fatigue life.

Insert the fixed toe into its matching internal socket, then press the free end down until the catch clicks. To remove a retainer, flex its free tab inward toward the relief gap, lift that end, then withdraw the fixed toe. All relief slots are in the separate printed retainers; the case floor remains closed. Keep this retention screw-free in future revisions.

**Switch assembly is part of this layout:** keep about 0.4 mm of each 3.0 mm leg pointing inward from the body and turn the remaining 2.6 mm upward. The two used legs connect to short stripped wire ends above them. This keeps the legs out of the battery. The leg bend and the actual switch batch must be tried before the lid is closed; straight, inward-pointing legs do not fit this layout.

The microphone's height is now 1.5 mm underside parts + 1.6 mm PCB + 5.76 mm capsule = 8.86 mm overall. Its highest point is z = 10.16, with 0.24 mm to the 0.4 mm grille skin. The individual heights are assumptions consistent with the measured total.

## Print and assemble

Use `out/print_plate.3mf`: fixed 0.2 mm layers, PETG, 0.4 mm nozzle, Textured PEI Plate. It includes **six printed pieces**: tray, lid, internal magnet cover, two module retainers and one microphone retainer. The tray prints phone-face down, the lid outer-face down, the internal cover flat-side down with its seats and tabs upward, and the three board retainers flat outer-face down. The supplied project already places them this way. **Print the whole plate normally; there is no magnet insertion pause and no support to remove.**

1. Finish printing and remove the pieces from the bed. Identify which side of the bare 54.1 / 46.0 × 1.0 mm magnet ring attracts the phone.
2. With the case open and empty, drop the ring into its inside pocket, phone-attracting face toward the closed phone-facing floor.
3. Lower the circular internal cover with its seats and four tabs facing upward. Align the four tabs with the wall recesses and press it into place. The cover sits at z = 1.6 to 2.0 and isolates the ring from the electronics. Confirm all four catches engage before adding the boards.
4. Put the module's USB end in the wall slot and lower it onto its seats. Insert each small retainer’s fixed toe into its socket, then press the compliant end down until it snaps under its ledge.
5. Lay the microphone on its seat with its capsule near x = 8.8 and its header pads at x = 21.2. Insert the L-shaped retainer’s left toe into the inner wall pocket and snap its free finger under the opposite ledge. Leave the header area clear for soldered wires.
6. Form the switch legs as described above and fit the switch. Lay the cell in its bay, tab end toward the switch, and route its leads above the cell end. The wiring connections remain those in the table below; the wire positions have changed to the routes in the assembly model.
7. Check the wires sit below the lid, hook the lid's toe under the side wall and close the four tabs.

For another printer, select its preset and keep the thin skin and cover aligned to 0.2 mm layers. STL and STEP files need no pause or insert operation during printing. Previous pause-based handoffs are archived in `out/superseded-pause/`; do not use those for this revision.

`out/checks.md` checks the centred footprint, thickness, thin skin and cover, unobstructed ring insertion from above, cover engagement and insertion with the tabs flexed, logo location, component collisions, every board retainer, wire routing and watertight STL files. `out/fdm_slice.md` checks the sliced G-code for zero magnet pauses, zero supports, an open ring loading path, a printed phone-side skin, a connected centre logo on its first two layers and toolpaths for all six pieces.

Still to prove on a physical print: all part fits, snap/release force, retainer strength and fatigue, switch leg forming, ring fit, thin skin and cover, magnetic hold, Bluetooth range and lid fit. The existing iPhone camera-distance check is retained; phone cases and actual camera clearance still need checking.

## Earlier rectangular designs (reference)

The rest of this document records the earlier card and compact layouts, including their **external adhesive ring groove**. These dimensions, print-support instructions and assembly step 1 do not apply to the latest square.

```
uv run cad/shell.py --variant card                     # previous 85.6 × 56.6 × 11.8 mm, out/card/
uv run cad/fdm_plate.py --out cad/out/card              # historical external-groove supports
uv run cad/shell.py --variant compact                  # previous 78.2 × 56.6 × 11.8 mm, out/compact/
```

### Compact version

```
uv run cad/shell.py --variant compact                 # writes cad/out/compact/
/Applications/Blender.app/Contents/MacOS/Blender -b -P cad/render/scene.py -- \
    --cad=cad/out/compact/render --out=/tmp/compact top open phone              # its images
```

TESSERA compact is 78.2 × 56.6 × 11.8 mm. The cell bay moves 7.4 mm toward x = 0, and 4.1 mm stay between its rib and the block in front of the switch flange.
It keeps every bought part, every pocket of the module and the microphone board, and the 11.8 mm.

The empty strip between the module and the cell cannot close completely.
The ring centre must stay 28.3 mm from the camera end, so the ring moves with the cell.
At 7.4 mm the ring groove passes under the switch, its thumb bay and the edge of the module. The changes:

- The floor under the switch body and the floor of the thumb bay rise from 1.3 and 1.5 mm to 1.8 mm, which leaves 0.6 mm over the groove.
- The pad under the lid that closes the switch pocket is 0.5 mm lower, because the switch body stands 0.5 mm higher.
- The low floor stops 1.0 mm before the groove, so a crescent of the high floor lies under the edge of the module from y = 18.4 to its far end. Pads 8 to 13 of the row at that edge lie on the crescent with no room under them. Pads 1 to 7, which include `B-`, keep the 0.8 mm.
- No snap tab fits beside the cell bay on the wall y = 56.6, so both tabs on that wall move to x = 8.6 and 15.8, near the end x = 0.
  The cell end of that edge has only the toe and the rebate to hold it.

The cell does not set this length, the ring does: the ring moves with the card end.
At about 9 to 11 mm the microphone pocket and the latch slit would also meet the groove. No shorter card is drawn.
`out/compact/checks.md` proves the floor over the groove from the tray solid.

## The card frame

Hold the card with the lid toward you. The lid face is the face away from the phone.
x runs from 0 to 85.6 along the long side, y from 0 to 56.6, and the origin is the lower left corner.
z = 0 is the phone face and z = 11.8 is the lid face.
On the phone the card stands upright, and the edge x = 85.6 points to the cameras.

## Design

### Outline and magnet ring

The card is 2.6 mm wider than a bank card (54.0 mm).
A ring of ø 54 mm needs this width: the groove is ø 54.6 mm, and it keeps a rim of 1.0 mm to both long edges and to the edge x = 85.6.
No edge of the card cuts the ring.

The ring is ø 54 / 46 mm and 1.0 mm thick. It sits in a groove of the phone face that is 1.2 mm deep:
1.0 mm ring, 0.1 mm adhesive, and 0.1 mm so that the ring stays below the face.
The floor over the groove is 1.1 mm thick.
A thinner ring (0.55, 0.7 or 0.8 mm are sold) leaves more floor: set `ring_t`.

The ring centre is at (57.3, 28.3). The card ends 28.3 mm above the ring centre.
The camera plateau starts 30.1 mm above the ring centre on an iPhone 16 and 28.51 mm above it on an iPhone 16 Pro.
The clearance is 1.8 mm on the iPhone 16 and 0.2 mm on the 16 Pro.

### Thickness

The microphone board sets the 11.8 mm. From the phone face to the lid face, at the capsule:
0.6 mm floor, 0.2 mm air, 1.5 mm for the parts under the board, 8.86 mm board and capsule, 0.24 mm air, 0.4 mm of lid with the sound holes.
The 8.86 mm are measured on the board in hand, which carries a capsule taller than the 4.5 mm of the published data.
The switch lies on its side and is lower: 1.3 mm floor, 0.2 mm play, 5.8 mm body, 0.2 mm play. A pad of 2.8 mm under the lid fills the rest.
The cell needs 7.9 mm and has 2.4 mm of air over it.

### Pockets

|Part|Position|How the tray holds it|
|---|---|---|
|Module, 17.78 × 33.0 mm|x 5.6 to 23.4, y 1.2 to 34.2|The USB-C end sits in a slot of the wall y = 0, and the socket shows through a window in the edge. The window leaves 0.25 mm beside the shell, 0.65 mm under it and 0.6 mm over it, so it also takes a shell that is flush with the board underside. The board edge lies against the front face of that slot. A pedestal carries the board between its pad rows, and the board stands 0.8 mm above the floor at the five pads that take a wire. Four posts guide the long sides with 0.3 mm to each. A printed latch arm stands behind the far end. A pad at the free end of the arm stands 0.2 mm in front of the far edge of a board of 33.0 mm, so the arm bends back and presses the board against the wall slot. A hook reaches 0.6 mm over the board and lies 0.3 mm above a board of 1.6 mm. Its face is flat, so a shock on the board cannot push the arm back. The pocket takes a board of 32.8 to 33.4 mm; a shorter board has play at the pad. The anchor of the arm and a stop at the other corner stand 0.5 mm behind the far edge: they hold the board when a USB plug pushes it back.|
|Microphone board GY-MAX4466, 20.8 × 13.8 mm|x 1.9 to 22.7, y 36.8 to 50.6|The board lies on a seat with the capsule up and the header end at the wall x = 0. The amplifier and the gain trimmer hang under the board in a pocket of the floor. The floor under them is closed and 0.6 mm thick, and they end 0.2 mm above it. The wall, three posts and a cheek of the switch pocket fence the board. A collar under the lid surrounds the capsule and holds the board down.|
|Switch SS12F15G5|edge y = 56.6, centre x = 30|The switch lies on its side: the flange faces the edge and the pins point into the card. It drops in from above. A wall of 1.2 mm in front of the flange, two cheeks beside the body and two stops behind it hold it. The knob passes through a slot of that wall into a thumb bay of 16 × 4 mm in the edge. Its tip stays 0.2 mm inside the outline. A pad under the lid, 9.4 × 3.2 mm, closes the pocket 0.2 mm above the body.|
|Cell 503040, 5.0 × 30.5 × 43.0 mm|x 52.9 to 84.0, y 11.1 to 55.0|A bay between the end wall, the wall y = 56.6, a rib and a stop rib, with 0.6 mm play in width and 0.9 mm in length. The tab end of the cell lies at the wall y = 56.6. The rib has a notch for the wires at that end. The lid is 2.4 mm above a cell that has swollen by 0.4 mm. The 8.6 mm between the stop rib and the wall y = 0 stay empty.|

The floor is 2.3 mm thick over the ring groove and 1.5 mm thick under the module and the microphone board (x < 24.0), where no groove is. It is 1.3 mm thick under the switch body and 0.6 mm thick under the parts of the microphone board.
The two holes of the switch flange and the two holes of the microphone board stay empty.

### Lid

The lid is 1.5 mm thick and lies in a rebate of the tray, flush with the wall.
A toe at the end x = 85.6 hooks under the wall. Four snap tabs, two on each long side, click into grooves of the wall.
A notch in the edge x = 0 opens the lid with a fingernail.

A grille lies over the microphone capsule: 19 holes of ø 1.2 mm, one in the centre, a ring of 6 and a ring of 12, in a skin of 0.4 mm.
Under the skin the lid has a recess of ø 10.6 mm, and the capsule ends 0.24 mm below the skin.
The thumb bay of the switch cuts through the lid, and a tooth of the lid closes the knob's slot above the knob.
A window with a skin of 0.4 mm lies over the module's LED. The LED lies 7.0 mm under that skin.

### Wiring

No part needs a carrier board. The wires need ten solder joints.

|From|To|Note|
|---|---|---|
|Cell +, red|Switch, centre pin||
|Switch, an outer pin|Module `B+`|The switch cuts the cell from the module. The model takes the outer pin toward x = 0. The choice of the pin decides which knob position is on.|
|Cell −, black|Module `B-`||
|Microphone `VCC`, yellow|Module `VCC`|3.3 V from the module's regulator|
|Microphone `GND`, black|Module `GND`||
|Microphone `OUT`, white|Module `P0.02` (AIN0)|The output rests at half of `VCC`.|

The three microphone wires and the wire to `B+` run in the channel between the wall x = 0 and the module.
The channel is 2.9 mm wide and takes two wires side by side, on two levels. The wire to `B+` lies above the other three and passes over the latch arm.
The wire from the cell to `B-` runs on the other side of the module, on the floor over the ring groove.
The model draws every wire 1.3 mm thick, which is a 26 AWG wire with its insulation. `out/checks.md` proves that no wire shares space with the tray, the lid, a part it passes, or another wire. A thinner wire fits; for a thicker one set `wire_d` and read the checks.
The other outer pin of the switch stays free.
The module charges the cell through its USB-C socket. The switch must be on while it charges.

The microphone input is a proposal. Firmware 0.3.0 has no code that reads it.

## Print

- FDM, 0.4 mm nozzle, 0.2 mm layers, PETG. Print `out/print_plate.3mf` in Bambu Studio: it holds both parts in their print position on a P2S with Bambu PETG Basic, and its supports are set. Another printer: change the printer in Bambu Studio; the painted supports stay. `print_plate.stl` holds the same plate without supports.
- The tray prints with the phone face on the bed. The lid prints with the lid face on the bed.
- The ring groove needs supports. It opens toward the bed, and its ceiling is a ring 4.6 mm wide. A slicer bridges that ring in one direction, so where the bridge lines run along the ring they cross the groove as chords: up to 28 mm in a Bambu Studio slice. A sagging ceiling pushes the ring out of the phone face, and the design allows 0.1 mm for that. `print_plate.3mf` paints the groove ceiling as a support enforcer and sets the supports to manual, so the groove is the only place with supports. `out/fdm_slice.md` proves this from the G-code. Pick the supports out of the groove before you fit the ring; the adhesive takes the rough ceiling.
- The USB window needs no supports: it is a short bridge.
- The grille holes lie in the first two layers of the lid. Open a hole that has closed with a 1.2 mm drill.
- Both parts together are 20.4 cm³, about 26 g of solid PETG.
- A clear or smoke filament shows the LED through the lid window. An opaque filament shows it through the 0.4 mm skin only when the filament is light. The LED is 7.0 mm under the skin, so its spot on the lid is wide and weak; no light pipe is drawn.

## Assemble

1. Stick the ring into the groove of the phone face, with the side that attracts the phone outward. Test the side on the phone first.
2. Solder the ten joints on the bench, with the parts beside the tray. Leave each wire long enough for its route in the `top` image. A joint may stand 0.7 mm under the module. Do not fit the pin header of the microphone board: lay each wire on the capsule face of its pad.
3. Drop in the switch: the knob goes into the slot of the wall, and the body goes down between the cheeks.
4. Tilt in the module: push the USB-C end into the slot of the wall until the board edge meets the wall, then press the far end down the ramp of the latch until the hook clicks over it. To take the module out, pull the latch arm back until the hook is clear of the board edge.
5. Lay the microphone board on its seat with the capsule up and the header end at the wall. Lay the cell into its bay on a strip of thin double-sided tape, with its tab end at the wall y = 56.6.
6. Put the lid's toe under the wall at the cell end, then press the lid down until the four tabs click. The capsule enters the recess under the grille.
7. Pair the phone: `docs/bench-test.md`, section 3.

The gain trimmer faces the closed floor. To turn it, take the lid off and lift the microphone board.

## Open points

- **Only one tray is printed.** The fit of 0.2 mm for each side of a pocket is an assumption for a tuned FDM printer. That print held the module too tightly in its length. The module pocket no longer uses that fit: it takes a board of 32.8 to 33.4 mm in length, up to 18.38 mm in width and up to 1.9 mm in thickness (`latch_pre`, `mod_l_plus`, `mod_fit_w`, `latch_over`). Print the tray again, try each part, and adjust `fit`.
- **The latch arm stays bent.** A board of 33.0 mm bends it by 0.2 mm, and a board of 33.4 mm by 0.6 mm, which is a strain of 0.6 %. PETG holds this. A material that creeps loses the push; then the board has up to 0.3 mm of play under the hook, and the hook still holds it. This spring is not printed or tested.
- **The snap tabs are computed, not tested.** The strain is 1.92 % against a limit of 2.5 %. A tab that is too stiff or too loose changes with `tab_engage`.
- **The module is drawn from the maker's data, not from a part in hand.** The pocket is drawn for a SuperMini nRF52840 with the board mark V1940. The maker's drawing gives a board of 33.0 × 17.78 mm. No drawing gives the reach of the USB-C shell beyond the board edge: it is 0.7 mm in the maker's 3D view and 0.8 to 1.05 mm on photos of the board, and the model takes 1.0 mm, so the shell front lies 0.2 mm inside the card edge. Measure the module and set `mod_l`, `usb_overhang`, `usb_below` and `mod_part_h`.
- **The height of the USB-C shell on the board is an estimate.** The first print drew a shell that is flush with the board underside (`usb_below` = 1.6). With that shell in the window, the far end of the board stood up from the pedestal, so the shell sits higher. The model now takes `usb_below` = 1.2, which is the connector for a 1.2 mm board that some batches of this module carry. To measure it, lay the board on a table with the parts up and measure the gap under the front lip of the shell: `usb_below` is the board thickness minus that gap. The window takes every shell from one that is flush with the board underside to one with a gap of 1.0 mm, less the sag of its ceiling.
- **The microphone board is measured in one dimension only.** The board in hand has the mark V440 MAX4466 and is 8.86 mm high with its capsule. The model takes the 8.86 mm from the underside of the bare board to the top of the capsule (`mic_t` + `mic_cap_h`). If the 8.86 mm include the parts under the board, the card is 1.5 mm thicker than it must be: build with `--set mic_cap_h=5.76 --set Z=10.3 --set tab_tip_z=4.2 --set tab_bead_z=4.85`. Every other dimension is the layout of the Adafruit 1063 board: the capsule of ø 9.7 mm with its centre 13.9 mm from the header end, and every other part on the opposite face, at most 1.5 mm high, between 3.5 and 16.3 mm from the header end. Measure them and set the `mic_` fields. A board and capsule higher than 9.1 mm touch the grille, and a part under the board higher than 1.7 mm touches the floor.
- **The cell is drawn from data sheets of the 503040 format, not from the KXW part in hand.** The model takes a pouch of at most 5.0 × 30.5 × 40.5 mm, 2.5 mm more in length for the protection board at the tab end, and 0.4 mm of swelling. Measure the cell and set `cell_l`, `cell_w` and `cell_t`; the bay follows with `cell_bay_l` and `cell_bay_w`.
- **The switch is drawn from the maker's drawing HX SS12F15G5.** The body has 0.2 mm play to the floor and to the pad of the lid. Measure one switch and set the `sw_` fields.
- **The `VCC` pad may be switched.** On modules of this layout the pin P0.13 can cut the `VCC` pad. Measure the pad with firmware 0.3.0 running before the lid goes on.
- **The grille is not tested.** Holes of ø 1.2 mm in a first layer can print smaller or close. `mic_port_d` sets the diameter and `mic_port_pitch` the spacing. The effect of the grille on the sound is not measured.
- **The iPhone 16 Pro leaves 0.2 mm to the camera plateau.** A phone case or a ring that is glued off-centre can use this up.
- **The magnet ring is close to the cell and to the module's antenna.** The antenna is at the far end of the module, 14 mm from the ring, and the microphone board lies 3 mm behind it. The wire to `B+` passes 1 mm from the antenna on its way over the latch arm. The Bluetooth range inside the card is not measured.
