# HIDPhone

A Pro Micro nRF52840 board acts as a Bluetooth mouse and keyboard for an iPhone.
A host sends text commands to the board, and the board sends HID reports to the phone.

## Map

| Path | Content |
| --- | --- |
| `firmware/` | The board firmware: a Zephyr application on nRF Connect SDK v3.4.3. |
| `firmware/tests/host/` | Tests of the firmware logic that run on the Mac, without the SDK. |
| `tools/bench/` | The bench test: drives a real iPhone and measures where each touch lands. |
| `tools/flash.py` | Flashes a firmware file and checks that the board answers. |

## Read before you change

- A command verb, an argument range, or a reply text: `docs/protocol.md` is the contract. Change the document, `firmware/src/cmd.c`, and `firmware/tests/host/test_cmd.c` together.
- A firmware module, a thread, or a release path: `docs/firmware.md`.
- A flash or a run on the iPhone: `docs/bench-test.md`.

## Verify loop

`make help` lists every target. Run the checks in this order, from the fastest to the slowest:

1. `make test`: the host tests. They take seconds and need only a C compiler.
2. `make format` after every change to a C file. CI rejects unformatted C.
3. `make build build-rel`: both firmware variants. The build treats a warning as an error.
4. `make flash`, then `uv run tools/bench/bench.py`: only when rule 1 below permits it.

A change to the firmware is done when steps 1 to 3 pass. State in your report that step 4 did not run, if it did not.

## Rules

1. **The board drives a person's real iPhone.** Every command except `ping` and `info` can touch the phone, and a flash disconnects it. Get the owner's go-ahead before you send such a command, flash, or run the bench.
2. **iOS caches the HID description for each bond.** A change to the report map, the HID service options, or the Device Information options in `prj.conf` has no effect until the phone forgets the board and pairs again. Keep these as they are, unless the task is that change. Then state the re-pair step in your report.
3. **The gesture timing in `firmware/src/actions.c` is tuned on a real iPhone.** A new value needs a bench run (rule 1) as its proof.
4. **Only the command worker thread sends HID reports.** A new transport puts a `struct cmd_request` into the command queue and supplies a reply function. `docs/firmware.md` gives the reason.
5. **`serial_link_send()` and `LINK_LOG()` are the only writers to the host.** A bare `printk()` can split another thread's reply line.
6. **`cmd.c`, `keys.c`, and `actions.c` stay free of Bluetooth and driver headers.** The host tests compile them against `firmware/tests/host/stubs/`. A new Zephyr macro in these files needs a stub.
7. **Every gesture that presses also releases, on every error path.** `test_actions.c` fails each report of each gesture in turn to prove it. Add a new gesture to that list.
8. **`firmware/VERSION` is the firmware version.** `info` reports it as `fw=`. Raise it when the command protocol changes.
