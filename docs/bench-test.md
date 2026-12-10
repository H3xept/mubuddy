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

The board accepts a new bond only in its pairing window: for 2 minutes after
it starts, or while it has no bond. `info` shows `pair=1` while the window is open.

1. On the iPhone, open Settings > Accessibility > Touch > AssistiveTouch, and turn it on.
2. Reset the board: short RST to GND once. A flash also restarts the board.
3. Within 2 minutes, in AssistiveTouch, open Devices > Bluetooth Devices. Select "HIDPhone Board" and pair.
4. Keep AssistiveTouch on. iOS shows the pointer only while AssistiveTouch is on.

Do not pair from Settings > Bluetooth: iOS lists a mouse there, but
AssistiveTouch must own the pointer.

Firmware 0.3.0 adds the command service to the GATT table. A phone that
bonded with older firmware keeps its old copy of the table: after the first
flash of 0.3.0, forget the board on the iPhone (AssistiveTouch > Devices, and
Settings > Bluetooth), reset the board, and pair again within 2 minutes.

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

### Repeated drags

```sh
uv run tools/bench/bench.py --drags 200
```

The script runs the bench drag of the `drag` check 200 times and
recalibrates before every 25th run. A run passes with one press and one lift.
The script prints one line per run, and every page event of a failed run. It
writes every page event of every run to a JSON Lines file in `build/bench/`
(`--log` selects another file). The summary gives the failed runs and how far
along the path the press landed in the passing runs.

200 runs take about 14 minutes. Before the run, turn on Portrait Orientation
Lock in Control Center. A turn to landscape and back moves the page away from
the calibration, and the next runs press at the wrong place and fail.

### Watchdog checks

```sh
ZEPHYR_BASE=/opt/nordic/ncs/v3.4.3/zephyr nrfutil sdk-manager toolchain launch --ncs-version v3.4.3 -- \
  west build -b promicro_nrf52840/nrf52840/uf2 --no-sysbuild -d build/drill firmware -- -DCONFIG_APP_HANG_DRILL=y
uv run tools/flash.py build/drill/zephyr/zephyr.uf2
uv run tools/bench/bench.py --watchdog
make flash
```

The hang drill build (`CONFIG_APP_HANG_DRILL`) stops the command worker after
any command that leaves the button held. The script checks two things:

| Check | Pass when |
| --- | --- |
| longpress 60 s | `longpress` of 60 s gets its `ok`, and the page sees one press and one lift. |
| hang restart | After `press`, the board restarts within 9 s, and the page sees the lift. |

The last line flashes the normal firmware again. On the normal firmware, the
first check passes and the second check fails, because the board does not hang.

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
| `info` | Shows pointer mode, ready state, held buttons, bonds, and the pairing window. |
| `result 12` | Shows the reply to command 12 again, from the last 8 replies. |
| `reset` | Releases every button and key. |
| `unpair` | Deletes the bonds on the board. |
| `bootloader` | Restarts the board into the UF2 bootloader. |

### Over Bluetooth

```sh
uv run tools/bench/ble.py info
uv run tools/bench/ble.py
```

`ble.py` sends the same commands over the Bluetooth LE command service, prints
each reply, and decodes the status notifications. The board takes one
connection: turn the iPhone's Bluetooth off (or forget the board on it) while
the Mac connects. macOS pairs when the script first subscribes to `reply`, so
the pairing window must be open: reset the board and run the script within 2
minutes. The Mac takes one of the board's three bonds (two before firmware 0.4.0).

## When it fails

- No `/dev/cu.usbmodem*` port: the cable is charge-only, or the board has no power.
- The port exists, but no command gets a reply: the board runs the bootloader, which has a serial port of its own. The UF2 drive is mounted in that state. Flash the firmware.
- `pairing` waits forever: remove "HIDPhone Board" from the iPhone (AssistiveTouch > Devices and Settings > Bluetooth), reset the board, and pair again within 2 minutes. If `info` shows `bonds=2`, run `unpair` in the REPL first.
- The iPhone shows "pairing not allowed" or fails to pair: the pairing window is closed. Reset the board and pair within 2 minutes.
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
