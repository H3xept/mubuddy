# Firmware design

The firmware turns one text command, such as `7 tap 16384 16384`, into the HID
reports that make an iPhone do the gesture. [protocol.md](protocol.md) defines
the commands. This document describes the code behind them: the modules, the
threads, and the rules that keep a press from staying down.

## Modules

All sources are in `firmware/src/`. A command passes down this list, and each
module calls only the modules below it.

| Module | Job | Runs on the host tests |
| --- | --- | --- |
| `main.c` | Starts everything. Owns the command queue, the command worker thread, advertising, and the Bluetooth connection callbacks. | no |
| `serial_link.c` | The USB serial transport: collects bytes into lines, queues each line as a command, and writes every line to the host. | no |
| `cmd.c` | The parser: checks the id, the verb, and the argument ranges against one table, calls the action, and formats the reply. | yes |
| `actions.c` | The gestures: the sequence and timing of reports for a tap, a drag, a flick, a key, and text. | yes |
| `keys.c` | The tables from ASCII and key names to HID usages (US layout). | yes |
| `hid.c` | The HID over GATT service: the report map, the report senders, the held-button state, and the safety work. | no |
| `system.c` | Board state and control for `info`, `unpair`, and `bootloader`. | no |

`cmd.c`, `actions.c`, and `keys.c` include no Bluetooth or driver header.
The host tests in `firmware/tests/host/` compile these files on the Mac with
fakes for the layer below. `actions.c` gets a fake `hid.h` that records every
report and can make any one report fail.

## Threads

| Context | Code that runs there | What it may do |
| --- | --- | --- |
| UART interrupt | `serial_link.c` receive handler | Collect bytes, put a `struct cmd_request` into the queue. It cannot write a line: an overflow or a full queue is handed to the system work queue, which writes the `? err` line. |
| Command worker (`main.c`, priority 5) | `hid_poll()`, `cmd_execute()`, every action, every report sender | Everything that touches HID state. |
| Bluetooth callbacks | `connected`, `disconnected`, `security_changed` in `main.c` | Set atomic flags in `hid.c` and write log lines. |
| System work queue | Advertising restart, the serial error lines, the delayed restart of `bootloader` | Short jobs only. |

The command worker is the only thread that sends HID reports. Nordic's HIDS
library is not thread safe, and the held-button state in `hid.c` has no lock.
A command blocks the worker for the length of its gesture, so commands run
strictly in arrival order. The queue holds four commands. A line that finds
the queue full is dropped and answered with `? err`.

A second transport (for example a Bluetooth command service) follows the same
path as the serial link: put a `struct cmd_request` into the queue with a
reply function for that transport. The worker calls the reply function with
the reply line.

## A press must not stay down

A mouse button that stays down on the phone makes the phone unusable until the
link drops. These five mechanisms each cover one way a press can stay down.

| Cause | Mechanism | Where |
| --- | --- | --- |
| A report fails in the middle of a gesture | The gesture sends a release before it returns the error. | `TRY_PRESSED` in `actions.c` |
| That release fails too | `hid_poll()` sends the release again on every pass until it succeeds. | `release_pending` in `hid.c` |
| The host sends `press` and then stops | A button held for 5 s with no mouse report is released. | `IDLE_RELEASE_MS` in `hid.c` |
| The phone disconnects during a hold | The board forgets the held state. iOS releases the inputs of a device that disconnects. | `link_dropped` in `hid.c` |
| The firmware faults | The board restarts (`CONFIG_RESET_ON_FATAL_ERROR`). The link drops, and iOS releases the inputs. | `prj.conf` |

`hid_poll()` runs before every command and at least every 100 ms. It runs
before the command, so that a host that sends commands without a pause cannot
delay the safety work.

A press that fails leaves the recorded button state as it was. The board
therefore never believes in a press that the phone did not get.

## The host link

`serial_link_send()` writes one complete line under a mutex and adds the line
ending. Three kinds of line share the port, and the first token tells them
apart: `<id> ok|err ...` answers the command with that id, `? err ...` reports
a line that the board could not queue or parse, and `log ...` is a status line
that answers no command. `LINK_LOG()` writes the third kind. A write that
bypasses `serial_link_send()` can land inside another thread's line.

The worker and the serial link start before Bluetooth. When Bluetooth fails to
start, the host can still read the `log` line with the cause and can still
send `bootloader` to flash a fix.

## What iOS remembers

iOS reads the report map and the GATT layout once, when it bonds, and uses its
copy on every later connection. Firmware with a different report map therefore
behaves as the old one did until the phone forgets the board (AssistiveTouch >
Devices, and Settings > Bluetooth) and pairs again. The two pointer variants
differ in the report map, so a switch between `make build` and `make build-rel`
needs the same step.

The absolute pointer is the default: X and Y are screen fractions from 0 to
32767, so a tap aims without knowledge of where the pointer is. iOS ignores
the position in a report that also changes a button. Each gesture therefore
moves first, waits (`SETTLE_MS`), and presses in a later report.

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

- No watchdog. A worker that hangs without a fault keeps the link up, and no mechanism releases a held button.
- The board advertises and accepts a new bond at any time.
- The USB vendor and product IDs are Zephyr's sample values, and the Device Information PnP IDs are Nordic's sample values.
