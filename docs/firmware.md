# Firmware design

The firmware turns one text command, such as `7 tap 16384 16384`, into the HID
reports that make an iPhone do the gesture, or an Android phone with the touch
build. [protocol.md](protocol.md) defines the commands. This document describes
the code behind them: the modules, the threads, and the rules that keep a press
from staying down.

## Modules

All sources are in `firmware/src/`. A command passes down this list, and each
module calls only the modules below it.

| Module | Job | Runs on the host tests |
| --- | --- | --- |
| `main.c` | Starts everything. Owns the command worker thread, advertising, the Bluetooth connection callbacks, and the pairing window check. | no |
| `watchdog.c` | The hardware watchdog: starts it, and feeds it for the command worker. | no |
| `serial_link.c` | The USB serial transport: feeds received bytes into the command queue, and writes every line to the host. | no |
| `ble_link.c` | The Bluetooth LE command service: the `cmd`, `reply`, and `status` characteristics. Feeds written bytes into the command queue, sends replies in notification chunks, and notifies the status every second. | no |
| `cmd.c` | The parser: checks the id, the verb, and the argument ranges against one table, calls the action, and formats the reply. | yes |
| `cmd_queue.c` | The command queue that both transports share, the busy and line-too-long replies, and the last 8 replies for `result`. | no |
| `line.c` | Line framing: bytes into lines, the leading id, the busy reply, and the reply chunks. | yes |
| `reply_ring.c` | The ring of the last 8 replies. | yes |
| `actions.c` | The gestures: the sequence and timing of reports for a tap, a drag, a flick, a key, and text. Every pause of a gesture feeds the watchdog. | yes |
| `keys.c` | The tables from ASCII and key names to HID usages (US layout). | yes |
| `hid.c` | The HID over GATT service: the report map, the report senders, the held-button state, and the safety work. | no |
| `system.c` | Board state and control for `info`, `unpair`, `bootloader`, and the status value. | no |
| `status.c` | The 12-byte status value and the pairing window rule. | yes |

`cmd.c`, `actions.c`, `keys.c`, `line.c`, `reply_ring.c`, and `status.c`
include no Bluetooth or driver header. The host tests in
`firmware/tests/host/` compile these files on the Mac with fakes for the layer
below. `actions.c` gets a fake `hid.h` that records every report and can make
any one report fail, and a fake `watchdog_feed()` that records the longest
time between two feeds.

## Threads

| Context | Code that runs there | What it may do |
| --- | --- | --- |
| UART interrupt | `serial_link.c` receive handler, `cmd_queue_receive()` | Collect bytes, put a `struct cmd_request` into the queue. It cannot write a line: an overflow or a full queue is handed to the system work queue, which writes the `? err` or `<id> err busy` line. |
| Command worker (`main.c`, priority 5) | `watchdog_feed()`, `hid_poll()`, `cmd_execute()`, every action, every report sender, the reply functions | Everything that touches HID state. The only thread that feeds the watchdog. |
| Bluetooth receive thread | `connected`, `disconnected`, `security_changed`, `pairing_accept` in `main.c`; the `cmd` write and `status` read handlers in `ble_link.c` | Set atomic flags in `hid.c`, feed `cmd` bytes into the queue (like the UART interrupt), and write log lines. |
| System work queue | Advertising restart, the busy and line-too-long replies of both transports, the status notification, the delayed restart of `bootloader` | Short jobs only. |

The command worker is the only thread that sends HID reports. Nordic's HIDS
library is not thread safe, and the held-button state in `hid.c` has no lock.
A command blocks the worker for the length of its gesture, so commands run
strictly in arrival order. The queue holds four commands. A line that finds
the queue full is dropped and answered with `<id> err busy`, or `? err busy`
when the line does not start with a valid id. The receive side reads only the
leading digits for that reply: it runs in an interrupt on the serial link.

Each transport follows the same path: it keeps its own partial line
(`struct cmd_receiver`), feeds received bytes to `cmd_queue_receive()`, which
puts a `struct cmd_request` into the queue with the transport's reply
function. The worker runs the command, `cmd_queue_reply()` remembers the reply
for `result`, and the reply function sends it: `serial_link.c` writes a line,
`ble_link.c` notifies `reply` in chunks of ATT MTU − 3 bytes. `log` lines go
to USB only.

## A press must not stay down

A mouse button that stays down on the phone makes the phone unusable until the
link drops. These six mechanisms each cover one way a press can stay down.

| Cause | Mechanism | Where |
| --- | --- | --- |
| A report fails in the middle of a gesture | The gesture sends a release before it returns the error. | `TRY_PRESSED` in `actions.c` |
| That release fails too | `hid_poll()` sends the release again on every pass until it succeeds. | `release_pending` in `hid.c` |
| The host sends `press` and then stops | A button held for 5 s with no mouse report is released. | `IDLE_RELEASE_MS` in `hid.c` |
| The phone disconnects during a hold | The board forgets the held state. iOS releases the inputs of a device that disconnects. | `link_dropped` in `hid.c` |
| The firmware faults | The board restarts (`CONFIG_RESET_ON_FATAL_ERROR`). The link drops, and iOS releases the inputs. | `prj.conf` |
| The command worker hangs without a fault | The watchdog restarts the board after 8 s without a feed. The link drops, and iOS releases the inputs. | `watchdog.c` |

`hid_poll()` runs before every command and at least every 100 ms. It runs
before the command, so that a host that sends commands without a pause cannot
delay the safety work.

A press that fails leaves the recorded button state as it was. The board
therefore never believes in a press that the phone did not get.

## The watchdog

The nRF52840 hardware watchdog restarts the board when the command worker
has not fed it for `WATCHDOG_TIMEOUT_MS` (8 s). The worker feeds it on every
pass of its loop, so at least every 100 ms between commands. One command can
block the worker for up to 60 s (`longpress`), so `wait_ms()` in `actions.c`
feeds it too. Every pause of a gesture feeds once, and a pause longer than
`WATCHDOG_FEED_MS` (1 s) sleeps in parts of 1 s with a feed before each part.
Every loop in a gesture has a bound (`MAX_REPORTS`, the text length), so a
gesture cannot feed the watchdog forever.

Outside the pauses, the worker blocks only for a bounded time. A report waits
at most 1 s for a free buffer (`SEND_RETRY_MS`), and so does each chunk of a
Bluetooth reply. These waits add up only while the link delivers nothing, and
the link drops after its 4 s supervision timeout. After the drop, every send
fails at once. The 8 s timeout is twice the supervision timeout.

The watchdog keeps counting while the CPU sleeps (no `WDT_OPT_PAUSE_IN_SLEEP`).
A worker that waits forever on a mutex sleeps, and it is a hang too. The
watchdog pauses only while a debugger halts the CPU.

Once started, the watchdog runs until a power-on reset or a watchdog reset.
The nRF52840 blocks its configuration registers (`CRV`, `RREN`, `CONFIG`)
while it runs. A firmware with another timeout therefore runs with the old
timeout until the next power cycle. A soft reset leaves the watchdog running.
The `bootloader` command restarts with a soft reset, and after a flash the
bootloader jumps to the new firmware without a reset. The Adafruit
bootloader feeds all eight reload registers in its event loop
(`wait_for_events()` in `lib/sdk11/components/libraries/bootloader_dfu/bootloader.c`,
since commit `94e23a9` of November 2018). It therefore stays in UF2 mode for
as long as the drive waits for a file. On the bench, the drive stayed for
23 s after `bootloader` with the watchdog running, and the next flash worked.

### The hang drill

The Kconfig option `APP_HANG_DRILL` builds a firmware that hangs on purpose.
After a command that leaves a button pressed, the worker calls
`k_sleep(K_FOREVER)` and stops feeding the watchdog. Build it into
`build/drill` with `-DCONFIG_APP_HANG_DRILL=y`, flash it, and run
`uv run tools/bench/bench.py --watchdog` (see `docs/bench-test.md`). The script
sends `move` and then `press`, so the worker hangs with the button down. On 0.3.1, the
USB port went away 7.9 s after the press. The page saw one press and one
lift, and the iPhone was ready again 10.1 s after the press. Flash the normal
firmware back after the drill.

## The host link

`serial_link_send()` writes one complete line under a mutex and adds the line
ending. Three kinds of line share the port, and the first token tells them
apart: `<id> ok|err ...` answers the command with that id, `? err ...` reports
a line that the board could not queue or parse, and `log ...` is a status line
that answers no command. `LINK_LOG()` writes the third kind. A write that
bypasses `serial_link_send()` can land inside another thread's line.

On Bluetooth, `ble_link.c` sends the chunks of one reply line under a mutex,
so the chunks of two lines do not mix. A reply goes out only while the central
is connected and subscribed to `reply`; a lost reply stays available to
`result`.

The worker and the serial link start before Bluetooth. When Bluetooth fails to
start, the host can still read the `log` line with the cause and can still
send `bootloader` to flash a fix.

## The three builds

The Kconfig choice `APP_POINTER` selects the pointer report. The keyboard and
the consumer control reports are the same in every build.

| Build | Make target | Pointer report | `info` |
| --- | --- | --- | --- |
| Absolute mouse, the default, for the iPhone | `make build` | buttons, X and Y from 0 to 32767, wheel | `ptr=abs` |
| Relative mouse | `make build-rel` | buttons, dX, dY, wheel | `ptr=rel` |
| Touch screen, for Android | `make build-touch` | tip, X and Y from 0 to 32767, contact id | `ptr=touch` |

## What the phone remembers

iOS reads the report map and the GATT layout once, when it bonds, and uses its
copy on every later connection. Firmware with a different report map therefore
behaves as the old one did until the phone forgets the board (AssistiveTouch >
Devices, and Settings > Bluetooth) and pairs again. The three builds differ in
the report map, so a switch between `make build`, `make build-rel` and
`make build-touch` needs the same step. Android's Bluetooth stack also stores
the report map of a bond (`btif_hh`), and Zephyr's GATT database hash does not
cover the report map's bytes: after a switch, forget the board on the Android
phone too, and pair again.

The absolute pointer is the default: X and Y are screen fractions from 0 to
32767, so a tap aims without knowledge of where the pointer is. iOS ignores
the position in a report that also changes a button. Each gesture therefore
moves first, waits (`SETTLE_MS`), and presses in a later report.

The command service is a static GATT service (`BT_GATT_SERVICE_DEFINE`), and
Nordic's HIDS library registers the HID service at run time. Zephyr gives the
static services the first handles, sorted by name, and the registered ones the
handles after them. The link map (`build/abs/zephyr/zephyr.map`, section
`bt_gatt_service_static_area`) shows the order: GATT (handles 1 to 8), GAP (9
to 15), the command service (16 to 24), Device Information (25 to 31); the HID
service follows from 32. A change to the HID service therefore leaves the
command service's handles alone. Service Changed (`CONFIG_BT_GATT_SERVICE_CHANGED`)
and the GATT database hash tell a bonded central when the table changed, but
iOS keeps the HID report map of the bond: forget the board and pair again.

## The touch build

Android gives an absolute mouse no pointer: its input reader makes a pointer
of relative axes, or of a touch with absolute axes. So the Android build
reports a touch screen with one finger in place of the mouse. Its report has
the absolute mouse's 6-byte layout: the tip (bit 0), X and Y from 0 to 32767,
and a contact id, always 0, in the place of the wheel. Each part of the report
map has a reason, read in the Linux sources (`hid-core.c`, `hid-input.c`,
`hid-multitouch.c`) and Android's `EventHub.cpp` and `TouchInputMapper.cpp`:

- The Contact Identifier puts the device into Linux's multitouch group, so the
  hid-multitouch driver takes it. That driver marks a Touch Screen
  application as a direct device (`INPUT_PROP_DIRECT`), and Android makes a
  touch screen of a direct device. Without the contact id, the generic
  hid-input driver sets no such property, and Android makes a touchpad with a
  pointer.
- The report has no Button usage: hid-multitouch makes a touchpad of a Touch
  Screen application with a button.
- The report has no Contact Count. With one contact field, hid-multitouch
  treats each report as a complete frame.
- The report has no wheel. hid-multitouch takes only a few applications (touch
  screen, touchpad, pen, keyboard, system and consumer control), so a mouse
  collection for a wheel would get lost. `scroll` therefore fails with `err not
  in this pointer build`; a `drag` scrolls.

The units follow the phone's natural orientation, not the screen as shown.
Android maps a touch screen to the default display and turns the touch with
the display. In landscape the Android app turns each point into natural units
(`protocol.md`, "Coordinates").

The gestures are those of the absolute mouse, with the same timing. The moves
without a press draw nothing, since a touch screen has no hover. `home` swipes
up from the bottom edge of the natural orientation; in landscape that is a
side edge. The Android app does not send `home`.

Checked on the API 35 emulator: the AOSP `hid` shell tool created a Bluetooth
uhid device with this report map, taken from `hid.c`, and the reports of
`actions.c`. The real hid-multitouch driver and input reader took it as a
touch screen (`dumpsys input`: `TOUCH | TOUCH_MT | EXTERNAL`, device type
`TOUCH_SCREEN`). A tap opened a Settings row, a 900 ms longpress opened an app
icon's menu, a 1000 px drag moved a list by 931 px and stopped, a flick flung
it, `key cmd+escape` went back, and `type` filled the search field. Not checked
there: the Bluetooth link (HID over GATT, encryption, the subscription) and a
phone maker's kernel. hid-multitouch takes the keyboard and the consumer
control collections from Linux 4.10; on an older kernel the touch works and the
keys are lost. The Android GKI kernels have `CONFIG_HID_MULTITOUCH=y`.

## The pairing window

`pairing_accept()` in `main.c` refuses every pairing while the window is closed
(`CONFIG_BT_SMP_APP_PAIRING_ACCEPT`). The window is open for
`PAIR_WINDOW_MS` (120 s) after the start, or while the board has no bond
(`pair_window_open()` in `status.c`). A bonded phone does not pair again when it
reconnects: it encrypts with its stored keys, and the window does not apply.

The board keeps up to 3 bonds (`CONFIG_BT_MAX_PAIRED`), so an iPhone and an
Android phone fit without `unpair`. Firmware before 0.4.0 keeps 2: after a
flash back to it, the third stored bond can be lost, and that phone must
forget the board and pair again.

## Flash layout and the bootloader

The board has the Adafruit nRF52 UF2 bootloader with SoftDevice S140 6.1.1.
The board target `promicro_nrf52840/nrf52840/uf2` links the application at
0x26000, after the SoftDevice region. Zephyr's own Bluetooth controller runs
instead of the SoftDevice, which only occupies its flash region.

The `bootloader` command writes 0x57 to the `GPREGRET` register and restarts.
The bootloader reads that value and stays in UF2 mode. `tools/flash.py` uses
the command, checks the SoftDevice version in `INFO_UF2.TXT`, copies the file,
and waits for the new firmware to answer `info`.

## Known gaps

- The touch build has not run on an Android phone. Its report map and gestures ran only through uhid on the API 35 emulator ("The touch build"), so the Bluetooth link to Android (HID over GATT, the bond, the reconnection, the release after a disconnect) is not checked.
- A `home` swipe stayed held once on 0.3.1, and its cause is not established. On 9 December 2026, after 1 of 7 `home` commands, the card of the app in front stopped at 15 % of the screen height, where the stroke ends, and stayed there. `info` showed `buttons=0`, and `reset` changed nothing; the card went away when the board was unplugged. `act_home` and `act_flick` sent the press and the first step 0 ms apart, and the lift 8 ms after the last step. So each could travel in one connection event with a move, as in run 1 of the drags below. Since 0.3.2, both wait `PRESS_MS` (30 ms) after the press and `LIFT_MS` (20 ms) more before the lift. On 0.3.2, 10 of 10 `home` commands left Safari, and no swipe stayed held. At a rate of 1 in 7, 10 good swipes in a row have a chance of about 21 %, so these runs do not prove the fix. `docs/spikes.md` has both runs. The app does not rely on the swipe: it checks the screen after each `home` (`docs/protocol.md` section 3).
- The board advertises at any time, also when the pairing window is closed.
- The USB vendor and product IDs are Zephyr's sample values, and the Device Information PnP IDs are Nordic's sample values.
- A drag failed rarely on 0.3.0, and the cause of two of its three bad runs is not established. The bench mode `--drags` measured 98 of 100 drags with one press and one lift on 0.3.0. The press is not late: in 99 runs it landed within 0.3 px of its target. The bad runs had these page events:
  - Run 1: a press of pointer type `mouse` at (83, 214), the first glide position, then 5 ms later the touch press at the target (79, 209). The touch then moved with its y stuck near 229 px and lifted 246 px from its target. The firmware sent the press and the first glide report 0 ms apart, so both travelled in one connection event (11.25 to 15 ms). Since 0.3.1, `act_drag` waits `PRESS_MS` (30 ms) after the press, so the press travels alone.
  - Run 5: one touch drew the whole path. At 298 ms a second touch pressed at (241, 347) and lifted 82 ms later. The first touch lifted at its target.
  - Run 10 (one press and one lift, a wrong lift): at 178 ms the pointer jumped from (173, 311) to (315, 385), then drifted back, and lifted 149 px from its target.

  On 0.3.1, three tries of `--drags 200` gave 96, 92 and 22 drags in a row with one press and one lift, and every press was of type `touch`. Each try ended on a phone event: a touch from the top edge with a link timeout, a turn to landscape and back, and the page leaving the screen. In the second try, the phone was in landscape from drag 8 to 92. Drags 8 to 25 ran before the next calibration, so they lifted 523 px from their portrait targets. The other 192 drags lifted within 8 px of their targets. At the 0.3.0 rate of 2 %, a streak of 210 drags with one press and one lift has a chance of about 1.4 %. In one more try, after the board was unplugged and plugged in again, every drag moved with its y stuck near 231 px, as in run 1 above, and lifted 246 px from its target. The page was 651 px tall instead of 695 px. A restart of the bench cleared it, and the cause is not established.
