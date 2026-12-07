# Bench test: does the Pro Micro nRF52840 drive the iPhone?

This test answers one question before any app work: can the board pair with
the iPhone as a Bluetooth mouse and keyboard, tap where it aims, drag, lift
every press, and type? The Mac drives the board over USB. The iPhone shows
a page from the Mac in Safari and reports every touch back.

## You need

- The Pro Micro nRF52840 board and a USB-C data cable.
- The iPhone on the same Wi-Fi network as the Mac.
- The firmware file `build/abs/zephyr/zephyr.uf2` (see "Build").

## 1. Check the bootloader

1. Connect the board to the Mac.
2. Short RST to GND twice within half a second. A drive appears (often `NICENANO`).
3. Open `INFO_UF2.TXT` on the drive. Note the `Bootloader` and `SoftDevice` lines.

The firmware starts at flash address 0x26000. That address is correct for the
Adafruit nRF52 bootloader with "SoftDevice: S140 version 6.1.1" (the nice!nano layout).
If the file shows another SoftDevice version, stop and report the file text.

## 2. Flash

1. Copy `build/abs/zephyr/zephyr.uf2` to the drive. The drive ejects itself, and the board restarts.
2. Check for the serial port: `ls /dev/cu.usbmodem*`. One new port must appear.

A board that runs firmware 0.2.0 or later needs no RST short for the next flash.
`make flash` builds the firmware, sends the `bootloader` command, checks
`INFO_UF2.TXT`, copies the file, and waits for the new firmware to answer `info`.

## 3. Pair

1. On the iPhone, open Settings > Accessibility > Touch > AssistiveTouch, and turn it on.
2. In AssistiveTouch, open Devices > Bluetooth Devices. Select "HIDPhone Board" and pair.
3. Keep AssistiveTouch on. iOS shows the pointer only while AssistiveTouch is on.

Do not pair from Settings > Bluetooth: iOS lists a mouse there, but
AssistiveTouch must own the pointer.

## 4. Run the bench

```sh
uv run tools/bench/bench.py
```

1. The script prints a URL such as `http://192.168.1.20:8765/`. Open it in Safari on the iPhone.
2. If macOS asks to allow incoming connections for Python, allow it.
3. Keep the page in front and do not touch the iPhone. The script runs eight checks.

For a full-screen page, use Share > Add to Home Screen, and open the page from the Home Screen icon.

| Check | Pass when |
| --- | --- |
| board | The board answers `info`. |
| pairing | The iPhone is connected, encrypted, and subscribed to the mouse report. |
| calibration | The 0-32767 range spans the full screen, within 5 %. |
| accuracy | All nine grid taps land within 8 px of the aim point. |
| rapid taps | 20 taps give 20 presses and 20 lifts, and no cancels. |
| drag | One press and five or more moves. The press and the lift land within 8 px of their targets. |
| idle release | A press with no report for 5 s is released by the board. |
| keyboard | `Hello, iPhone 42!` arrives in the text field. |

The script prints a summary and exits with 0 when all checks pass.

## Manual commands

```sh
uv run tools/bench/bench.py --repl
```

Coordinates are screen fractions from 0 to 32767. Examples:

| Command | Effect |
| --- | --- |
| `tap 16384 16384` | Taps the screen center. |
| `drag 16384 26000 16384 8000 400` | Drags up over 400 ms. |
| `flick 16384 26000 16384 8000` | Flicks up. |
| `longpress 16384 16384 800` | Holds for 800 ms. |
| `home` | Swipes up from the home bar. |
| `type hello` | Types text. |
| `key cmd+space` | Opens Spotlight. |
| `info` | Shows pointer mode, ready state, held buttons, and bonds. |
| `reset` | Releases every button and key. |
| `unpair` | Deletes the bonds on the board. |
| `bootloader` | Restarts the board into the UF2 bootloader. |

## When it fails

- No `/dev/cu.usbmodem*` port: the cable is charge-only, or the board has no power.
- The port exists, but no command gets a reply: the board runs the bootloader, which has a serial port of its own. The UF2 drive is mounted in that state. Flash the firmware.
- `pairing` waits forever: remove "HIDPhone Board" from the iPhone (AssistiveTouch > Devices and Settings > Bluetooth), run `unpair` in the REPL, and pair again.
- A calibration tap misses the page: AssistiveTouch is off, or the page is not in front.
- `calibration` fails with a span far from the screen size: report the output. The absolute pointer may not map to the full screen on this iOS version. Build the relative pointer (below) to compare.
- `accuracy` fails, and all nine taps are off by the same distance: Safari resized its toolbars after the calibration, which moved the page. Run the bench again without a page reload, or open the page from the Home Screen icon.

## Build

```sh
make build
```

The build needs nRF Connect SDK v3.4.3 and its toolchain
(`nrfutil sdk-manager install v3.4.3`). The output is `build/abs/zephyr/zephyr.uf2`.

For the relative pointer, run `make build-rel`. The output is
`build/rel/zephyr/zephyr.uf2`. iOS caches the report map per bond: forget the
board on the iPhone and pair again after a switch.
