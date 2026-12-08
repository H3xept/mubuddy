# TESSERA: the printed card for the HIDPhone board

TESSERA is a card of 85.6 × 56.6 × 8.0 mm that holds the board on the back of the iPhone with a magnet ring.
It has two printed parts, a tray and a lid, and no circuit board of its own.
Four bought parts sit in pockets of the tray: the Pro Micro nRF52840 module, a 303450 cell, an SS12F15G5 slide switch and a GY-MAX4466 microphone board.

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
    hero hero_bone ring_side exploded exploded_dark open macro mic top phone        # the images
uv run cad/deck/build.py                              # the deck, needs Google Chrome
```

`shell.py` exits with status 1 when a check fails.
Without `--final`, `scene.py` renders drafts at half size in a few seconds for each image.
`deck/build.py` needs all ten images.

Change a dimension with `--set`:

```
uv run cad/shell.py --set ring_t=0.8          # a 0.8 mm ring: the groove follows
uv run cad/shell.py --set mic_cap_off=13.5    # the capsule sits 13.5 mm from the header end
uv run cad/shell.py --out /tmp/variant        # keep cad/out as it is
```

Every field of the class `P` in `shell.py` is a parameter. `out/params.json` records the values of the last build.

## The card frame

Hold the card with the lid toward you. The lid face is the face away from the phone.
x runs from 0 to 85.6 along the long side, y from 0 to 56.6, and the origin is the lower left corner.
z = 0 is the phone face and z = 8 is the lid face.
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

### Thickness

The microphone board and the switch set the 8.0 mm. From the phone face to the lid face, at the capsule:
0.3 mm air, 1.5 mm for the parts under the board, 1.6 mm board, 4.5 mm capsule, 0.1 mm to the lid face.
The switch lies on its side and fills the same 8.0 mm: 0.8 mm floor, 0.2 mm play, 5.8 mm body, 0.2 mm play, 1.0 mm lid.
The cell needs 5.3 mm and has 1.7 mm of air over it.

### Pockets

|Part|Position|How the tray holds it|
|---|---|---|
|Module, 17.78 × 33.02 mm|x 4.0 to 21.8, y 0.7 to 33.7|The USB-C end sits in a slot of the wall y = 0, and the socket shows through a window in the edge. A pedestal carries the board between its pad rows. Four posts guide the long sides. A printed latch arm behind the far end holds the board down.|
|Microphone board GY-MAX4466, 20.8 × 13.8 mm|x 1.9 to 22.7, y 36.8 to 50.6|The board lies on a seat with the capsule up and the header end at the wall x = 0. The amplifier and the gain trimmer hang under the board in a window through the floor, 0.3 mm above the phone face. The wall, three posts and a cheek of the switch pocket fence the board. A collar under the lid surrounds the capsule and holds the board down.|
|Switch SS12F15G5|edge y = 56.6, centre x = 30|The switch lies on its side: the flange faces the edge and the pins point into the card. It drops in from above. A wall of 1.2 mm in front of the flange, two cheeks beside the body and two stops behind it hold it. The knob passes through a slot of that wall into a thumb bay of 16 × 4 mm in the edge. Its tip stays 0.2 mm inside the outline. The lid closes the pocket 0.2 mm above the body.|
|Cell 303450|x 49.2 to 84.0|A bay between the end wall and a rib, with 0.6 mm play in width and 0.9 mm in length. The rib has a notch for the wires at the tab end. The lid is 1.7 mm above a cell that has swollen by 0.3 mm.|

The floor is 1.8 mm thick over the ring groove, 1.0 mm thick under the module and the microphone board (x < 22.6), where no groove is, and 0.8 mm thick under the switch body.
The two holes of the switch flange and the two holes of the microphone board stay empty.

### Lid

The lid is 1.0 mm thick and lies in a rebate of the tray, flush with the wall.
A toe at the end x = 85.6 hooks under the wall. Four snap tabs, two on each long side, click into grooves of the wall.
A notch in the edge x = 0 opens the lid with a fingernail.

The lid has a hole of ø 10.6 mm for the microphone capsule, which ends 0.1 mm below the lid face.
The thumb bay of the switch cuts through the lid, and a tooth of the lid closes the knob's slot above the knob.
A window with a skin of 0.4 mm lies over the module's LED.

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
The other outer pin of the switch stays free.
The module charges the cell through its USB-C socket. The switch must be on while it charges.

The microphone input is a proposal. Firmware 0.3.0 has no code that reads it.

## Print

- FDM, 0.4 mm nozzle, 0.2 mm layers, PETG. `print_plate.stl` holds both parts in their print position.
- The tray prints with the phone face on the bed. The lid prints with the lid face on the bed.
- The model needs no supports: the groove ceiling and the USB window are bridges.
- Both parts together are 14.1 cm³, about 18 g of solid PETG.
- A clear or smoke filament shows the LED through the lid window. An opaque filament shows it through the 0.4 mm skin only when the filament is light.

## Assemble

1. Stick the ring into the groove of the phone face, with the side that attracts the phone outward. Test the side on the phone first.
2. Solder the ten joints on the bench, with the parts beside the tray. Leave each wire long enough for its route in the `top` image. Do not fit the pin header of the microphone board: lay each wire on the capsule face of its pad.
3. Drop in the switch: the knob goes into the slot of the wall, and the body goes down between the cheeks.
4. Tilt in the module: the USB-C end goes first into the slot of the wall, then the far end goes down until the latch clicks over it.
5. Lay the microphone board on its seat with the capsule up and the header end at the wall. Lay the cell into its bay on a strip of thin double-sided tape.
6. Put the lid's toe under the wall at the cell end, then press the lid down until the four tabs click. The capsule enters its hole.
7. Pair the phone: `docs/bench-test.md`, section 3.

A screwdriver reaches the gain trimmer through the window in the phone face, with the lid on.

## Open points

- **Nothing is printed.** The fit of 0.2 mm for each side of a pocket is an assumption for a tuned FDM printer. Print the tray once, try each part, and adjust `fit`.
- **The snap tabs are computed, not tested.** The strain is 1.92 % against a limit of 2.5 %. A tab that is too stiff or too loose changes with `tab_engage`.
- **The module differs between makers.** The pocket is drawn for a SuperMini nRF52840 with a USB-C shell of 8.94 × 3.16 mm that passes 0.6 mm beyond the board edge. Measure the module and set `usb_overhang`, `usb_below` and `mod_part_h`.
- **The microphone board is drawn from published data, not from a part in hand.** The model takes the layout of the Adafruit 1063 board: the capsule of ø 9.7 × 4.5 mm with its centre 13.9 mm from the header end, and every other part on the opposite face, at most 1.5 mm high, between 3.5 and 16.3 mm from the header end. Measure one board and set the `mic_` fields. A capsule higher than 4.6 mm stands out of the lid face.
- **The switch is drawn from the maker's drawing HX SS12F15G5.** The body has 0.2 mm play to the floor and to the lid. Measure one switch and set the `sw_` fields.
- **The `VCC` pad may be switched.** On modules of this layout the pin P0.13 can cut the `VCC` pad. Measure the pad with firmware 0.3.0 running before the lid goes on.
- **The window under the microphone board is open.** The phone covers it while the card is on the phone. Off the phone, dust reaches the amplifier and the trimmer.
- **The iPhone 16 Pro leaves 0.2 mm to the camera plateau.** A phone case or a ring that is glued off-centre can use this up.
- **The magnet ring is close to the cell and to the module's antenna.** The antenna is at the far end of the module, 14 mm from the ring, and the microphone board lies 3 mm behind it. The Bluetooth range inside the card is not measured.
