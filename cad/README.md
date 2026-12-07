# TESSERA: the printed card for the HIDPhone board

TESSERA is a card of 85.6 × 56.6 × 7.0 mm that holds the board on the back of the iPhone with a magnet ring.
It has two printed parts, a tray and a lid, and no circuit board of its own.
Four bought parts sit in pockets of the tray: the Pro Micro nRF52840 module, a 303450 cell, a slide switch and a 20 mm piezo disc.

**Status: the design is complete in CAD. No part is printed, and no dimension is measured on a real part.**
`out/checks.md` lists what the model proves; "Open points" below lists what it cannot prove.

## Map

|Path|Content|
|---|---|
|`shell.py`|The parametric CadQuery model: tray, lid, stand-ins of the bought parts, and the checks.|
|`out/`|Written by `shell.py`: `tray.step`, `lid.step`, `assembly.step`, `tray.stl`, `lid.stl`, `print_plate.stl`, `params.json`, `checks.md`.|
|`out/render/`|Written by `shell.py`: one STL for each body and `manifest.json`, the input of the Blender scene. Git ignores it.|
|`render/scene.py`|The Blender scene. It writes the images to `render/out/`, which git ignores.|
|`deck/`|The presentation: `src/showcase.html`, the build scripts, `showcase.html` and `showcase.pdf`.|

## Build

```
uv run cad/shell.py                                   # the model and the checks, 10 s
/Applications/Blender.app/Contents/MacOS/Blender -b -P cad/render/scene.py -- --final \
    hero hero_bone ring_side exploded exploded_dark open macro ports top phone      # the images
uv run cad/deck/build.py                              # the deck, needs Google Chrome
```

`shell.py` exits with status 1 when a check fails.
Without `--final`, `scene.py` renders drafts at half size in a few seconds for each image.
`deck/build.py` needs all ten images.

Change a dimension with `--set`, and the switch with `--switch`:

```
uv run cad/shell.py --set ring_t=0.8          # a 0.8 mm ring: the groove follows
uv run cad/shell.py --switch msk12c02         # the smaller switch
uv run cad/shell.py --out /tmp/variant        # keep cad/out as it is
```

Every field of the class `P` in `shell.py` is a parameter. `out/params.json` records the values of the last build.

## The card frame

Hold the card with the lid toward you. The lid face is the face away from the phone.
x runs from 0 to 85.6 along the long side, y from 0 to 56.6, and the origin is the lower left corner.
z = 0 is the phone face and z = 7 is the lid face.
On the phone the card stands upright, and the edge x = 85.6 points to the cameras.

## Design

### Outline and magnet ring

The card is 2.6 mm wider than a bank card (54.0 mm).
A ring of ø 54 mm needs this width: the groove is ø 54.6 mm, and it keeps a rim of 1.0 mm to both long edges and to the edge x = 85.6.
No edge of the card cuts the ring.

The ring is ø 54 / 46 mm and 1.0 mm thick. It sits in a groove of the phone face that is 1.2 mm deep:
1.0 mm ring, 0.1 mm adhesive, and 0.1 mm so that the ring stays below the face.
The floor over the groove is 0.6 mm thick, which is three print layers of 0.2 mm.
A thinner ring (0.55, 0.7 or 0.8 mm are sold) leaves more floor: set `ring_t`.

The ring centre is at (57.3, 28.3). The card ends 28.3 mm above the ring centre.
The camera plateau starts 30.1 mm above the ring centre on an iPhone 16 and 28.51 mm above it on an iPhone 16 Pro.
The clearance is 1.8 mm on the iPhone 16 and 0.2 mm on the 16 Pro.

### Pockets

|Part|Position|How the tray holds it|
|---|---|---|
|Module, 17.78 × 33.02 mm|x 4.0 to 21.8, y 0.7 to 33.7|The USB-C end sits in a slot of the wall y = 0, and the socket shows through a window in the edge. A pedestal carries the board between its pad rows. Four posts guide the long sides. A printed latch arm behind the far end holds the board down.|
|Switch SS-12D00G3|edge x = 0, centre y = 46|A pocket with two cheeks and a stop behind the body. The knob passes through a window in the wall into a finger scoop, and its tip stays 0.2 mm inside the outline. A pad under the lid holds the body down.|
|Piezo disc, ø 20 mm|centre (36.2, 28.3)|A round tower with a ledge of 1.5 mm under the rim of the disc and a cavity of ø 17 mm behind it. A notch in the tower lets the two leads out. A ring under the lid holds the disc by its rim.|
|Cell 303450|x 49.2 to 84.0|A bay between the end wall and a rib, with 0.6 mm play in width and 0.9 mm in length. The rib has a notch for the wires at the tab end. The lid is 0.7 mm above a cell that has swollen by 0.3 mm.|

The floor is 1.8 mm thick over the ring groove and 1.0 mm thick under the module and the switch (x < 22.6), where no groove is.

### Lid

The lid is 1.0 mm thick and lies in a rebate of the tray, flush with the wall.
A toe at the end x = 85.6 hooks under the wall. Four snap tabs on the long sides click into grooves of the wall.
A notch in the edge x = 0 opens the lid with a fingernail.
The lid has 19 sound ports of ø 1.2 mm over the piezo disc, and a window with a skin of 0.4 mm over the module's LED.

### Wiring

The module is the only circuit board. The wires need six solder joints.

|From|To|Note|
|---|---|---|
|Cell +, red|Switch, centre pin||
|Switch, outer pin|Module `B+`|The switch cuts the cell from the module.|
|Cell −, black|Module `B-`||
|Piezo, ceramic|Module `P0.02` (AIN0)|1 MΩ across the two piezo leads|
|Piezo, brass rim|Module `GND`|Both joints are on the ceramic face, at the notch of the tower.|

The module charges the cell through its USB-C socket. The switch must be on while it charges.

The piezo input is a proposal. Firmware 0.3.0 has no code that reads it.
With one resistor to ground the ADC sees only the positive half of the signal.
Two resistors of 1 MΩ, from `VCC` and from `GND` to `P0.02`, put the input at half the supply and keep both halves.

## Print

- FDM, 0.4 mm nozzle, 0.2 mm layers, PETG. `print_plate.stl` holds both parts in their print position.
- The tray prints with the phone face on the bed. The lid prints with the lid face on the bed.
- The model needs no supports: the groove ceiling, the finger scoop and the USB window are bridges.
- Both parts together are 14.5 cm³, about 18 g of solid PETG.
- A clear or smoke filament shows the LED through the lid window. An opaque filament shows it through the 0.4 mm skin only when the filament is light.

## Assemble

1. Stick the ring into the groove of the phone face, with the side that attracts the phone outward. Test the side on the phone first.
2. Solder the six joints on the bench, with the parts beside the tray. Leave each wire long enough for its route in the `top` image.
3. Hook in the switch: the knob goes first through the window in the wall, then the body goes down in front of the stop.
4. Tilt in the module: the USB-C end goes first into the slot of the wall, then the far end goes down until the latch clicks over it.
5. Lay the piezo disc on its ledge with the brass side up and the leads in the notch. Lay the cell into its bay on a strip of thin double-sided tape.
6. Put the lid's toe under the wall at the cell end, then press the lid down until the four tabs click.
7. Pair the phone: `docs/bench-test.md`, section 3.

## Open points

- **Nothing is printed.** The fit of 0.2 mm for each side of a pocket is an assumption for a tuned FDM printer. Print the tray once, try each part, and adjust `fit`.
- **The snap tabs are computed, not tested.** The strain is 1.92 % against a limit of 2.5 %. A tab that is too stiff or too loose changes with `tab_engage`.
- **The module differs between makers.** The pocket is drawn for a SuperMini nRF52840 with a USB-C shell of 8.94 × 3.16 mm that passes 0.6 mm beyond the board edge. Measure the module and set `usb_overhang`, `usb_below` and `mod_part_h`.
- **The piezo disc is a weak microphone through air.** It answers best to knocks and to loud sound near its resonance. Its level behind the ports is not measured. A MEMS microphone needs a carrier board, which this design has left out.
- **The iPhone 16 Pro leaves 0.2 mm to the camera plateau.** A phone case or a ring that is glued off-centre can use this up.
- **The magnet ring is close to the cell and to the module's antenna.** The antenna is at the far end of the module, 14 mm from the ring. The Bluetooth range inside the card is not measured.
