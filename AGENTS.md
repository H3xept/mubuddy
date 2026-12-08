# HIDPhone

A Pro Micro nRF52840 board acts as a Bluetooth mouse and keyboard for an iPhone.
A host sends text commands to the board, and the board sends HID reports to the phone.
An iOS app captures the phone's screen and serves it as JPEG frames over HTTP.

## Map

| Path | Content |
| --- | --- |
| `firmware/` | The board firmware: a Zephyr application on nRF Connect SDK v3.4.3. |
| `firmware/tests/host/` | Tests of the firmware logic that run on the Mac, without the SDK. |
| `tools/bench/` | The bench test: drives a real iPhone and measures where each touch lands. |
| `tools/flash.py` | Flashes a firmware file and checks that the board answers. |
| `ios/App/` | The iOS app: starts the broadcast and shows its state and the board's, a preview, a snapshot and the settings. `ActionRunner` runs the steps of an agent action on the board, and the Aim test screen proves that a tap on the preview lands on the same point. |
| `ios/BroadcastExtension/` | The broadcast upload extension: captures the screen and runs the frame server. |
| `ios/Packages/FrameKit/` | The frame server, its client, and the capture decisions that need no device, with tests. |
| `ios/Packages/AgentKit/` | The prompt, the action parser and the model client of the agent loop, for a later phase. |
| `ios/Packages/BoardKit/` | The app's Bluetooth link to the board: the client side of the board command protocol and its coordinates, with tests. |
| `ios/Probes/BoardProbe/` | A separate app, with its own Xcode project and bundle ID, that measures BoardKit on the phone. |
| `ios/project.yml` | The source of the Xcode project. `make ios-generate` writes `ios/HIDPhone.xcodeproj`, which git ignores. |
| `cad/` | TESSERA, the printed card that holds the board on the phone: the CadQuery model, the Blender scene and the deck. |

## Read before you change

- A command verb, an argument range, or a reply text: `docs/protocol.md` is the contract. Change the document, `firmware/src/cmd.c`, and `firmware/tests/host/test_cmd.c` together.
- The app's side of the board link (ids, retries, deadlines, error outcomes): the "Client rules" of `docs/protocol.md` section 1 are the contract. Change the document, `ios/Packages/BoardKit`, and its tests together.
- A firmware module, a thread, or a release path: `docs/firmware.md`.
- A flash or a run on the iPhone: `docs/bench-test.md`.
- A frame API route, field, or status code: `docs/protocol.md` section 2 is the contract. Change the document, `ios/Packages/FrameKit`, and its tests together.
- Signing, provisioning, or a way to watch the phone from the Mac: `docs/spikes.md`. It also records each case where the phone did something the plan did not expect.
- A dimension of the card, a pocket, or the wiring between the bought parts: `cad/README.md`. `uv run cad/shell.py` rebuilds `cad/out/` and exits with status 1 when a check in `cad/out/checks.md` fails.

## Verify loop

`make help` lists every target. Run the checks in this order, from the fastest to the slowest:

1. `make test`: the host tests. They take seconds and need only a C compiler.
2. `make format` after every change to a C file. CI rejects unformatted C.
3. `make build build-rel`: both firmware variants. The build treats a warning as an error.
4. `make flash`, then `uv run tools/bench/bench.py`: only when rule 1 below permits it.

A change to the firmware is done when steps 1 to 3 pass. State in your report that step 4 did not run, if it did not.

For a change under `ios/`:

1. `make ios-test`: the tests of the Swift packages. They take seconds and run on the Mac.
2. `make ios-build`: the device build of the app and the extension. It must print no compiler warning; the `appintentsmetadataprocessor` line is not one.
3. `make ios-install`, then the check on the phone. The owner starts the broadcast, because the system picker needs a tap. While "Serve on LAN" is on in the app's Settings tab, the Mac reaches the frame API at the address that tab shows.

A change under `ios/` is done when steps 1 and 2 pass and, for a change to the extension or to a screen, step 3 shows the behaviour. State in your report that step 3 did not run, if it did not.

## Rules

1. **The board drives a person's real iPhone.** Every command except `ping` and `info` can touch the phone, and a flash disconnects it. Get the owner's go-ahead before you send such a command, flash, or run the bench.
2. **iOS caches the HID description for each bond.** A change to the report map, the HID service options, or the Device Information options in `prj.conf` has no effect until the phone forgets the board and pairs again. Keep these as they are, unless the task is that change. Then state the re-pair step in your report.
3. **The gesture timing in `firmware/src/actions.c` is tuned on a real iPhone.** A new value needs a bench run (rule 1) as its proof.
4. **Only the command worker thread sends HID reports.** A new transport puts a `struct cmd_request` into the command queue and supplies a reply function. `docs/firmware.md` gives the reason.
5. **`serial_link_send()` and `LINK_LOG()` are the only writers to the host.** A bare `printk()` can split another thread's reply line.
6. **`cmd.c`, `keys.c`, and `actions.c` stay free of Bluetooth and driver headers.** The host tests compile them against `firmware/tests/host/stubs/`. A new Zephyr macro in these files needs a stub.
7. **Every gesture that presses also releases, on every error path.** `test_actions.c` fails each report of each gesture in turn to prove it. Add a new gesture to that list.
8. **`firmware/VERSION` is the firmware version.** `info` reports it as `fw=`. Raise it when the command protocol changes.
9. **The iOS project has exactly two bundle IDs.** They are `com.leonardocascianelli.hidphone` and `com.leonardocascianelli.hidphone.broadcast`. The free Personal Team allows 10 new App IDs per 7 days, so a new target reuses one of the two.
10. **`xcodebuild` cannot create a provisioning profile.** After a change to an entitlement or a capability in `ios/project.yml`, run `make ios-provision`, which builds once in the Xcode app. A free-team profile expires after 7 days; the same command renews it.
11. **`codesign` can wait for a macOS dialog that only the owner can answer.** When a build stays in its CodeSign step for more than 60 s, tell the owner and wait for the answer.
12. **A phone lock ends the broadcast.** A check that needs frames needs an unlocked phone for its whole length, and an automatic lock counts. `devicectl device process launch` also fails on a locked phone.
13. **The Mac tests cannot prove the capture pipeline.** The throttle and the rotation each passed their tests and failed on the phone. A change to `CaptureThrottle`, `FrameOrientation`, or `ios/BroadcastExtension/` needs a phone run with the Clock stopwatch in front. iOS sends a frame only when the screen changes, so `fpsIn` on a still screen says nothing about `fpsCap`.
14. **The extension has about 50 MB of memory.** It keeps one frame, two pooled buffers and one cached JPEG, and no queue.
15. **The access token of the frame API stays out of the repository.** Documents write `<token>`.
