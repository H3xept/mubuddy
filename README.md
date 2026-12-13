<p align="center">
  <img src="cad/deck/src/img/cover.jpg" alt="TESSERA, the printed card that holds the HIDPhone board: a clear shell that shows the nRF52840 module, the microphone capsule under the lid's grille, and the cell" width="100%">
</p>

<h1 align="center">HIDPhone</h1>

<p align="center">
  <b>An agent that uses a real iPhone with a Bluetooth mouse and keyboard, the way a person would.</b><br>
  No jailbreak, no developer APIs on the target app: only taps, swipes and keys, sent from a tiny board on the back of the phone.
</p>

---

## How it works

A Pro Micro nRF52840 board pairs with the iPhone as a Bluetooth mouse and keyboard through AssistiveTouch.
The board takes short text commands, such as `7 tap 16384 16384`, and turns them into HID reports.
An iOS app captures the phone's screen with a broadcast upload extension and runs the agent loop.
Each step, a model reads the latest screenshot, chooses one action, and the board carries it out on the phone.

```mermaid
flowchart LR
  subgraph iPhone
    ext["Broadcast extension<br/>frame API (JPEG over HTTP)"]
    app["HIDPhone app<br/>agent loop"]
    ios["iOS + AssistiveTouch"]
  end
  model["Model endpoint<br/>(chat model, Jev)"]
  board["Pro Micro nRF52840<br/>firmware"]

  ext -- screenshot --> app
  app -- "screenshot + goal + history" --> model
  model -- "one JSON action" --> app
  app -- "board commands (BLE)" --> board
  board -- "HID mouse + keyboard reports" --> ios
  ios -- "new screen" --> ext
```

The app offers three control methods:

| Method | Who chooses the action | Who finds where to tap |
| --- | --- | --- |
| Model alone | The chat model | The chat model, as `x`, `y` from 0 to 1000 |
| Model + Jev | The chat model | Jev, from a short description such as `the Wi-Fi row` |
| Jev with a plan (experimental) | The chat model writes a plan once, Jev follows it | Jev |

The model answers with one of `tap`, `longpress`, `drag`, `swipe`, `find`, `type`, `key`, `home`, `open_app`, `wait`, `done`, `ask_user` and `give_up`.
[docs/protocol.md](docs/protocol.md) section 3 defines each action and the board commands it becomes.

## The hardware: TESSERA

TESSERA is a printed card of 85.6 × 56.6 × 11.8 mm that holds the board on the back of the iPhone with a magnet ring.
Two printed parts, a tray and a lid, hold four bought parts: the nRF52840 module, a 503040 cell, a slide switch and a MAX4466 microphone board.
No custom circuit board is needed: ten solder joints connect the parts.

<p align="center">
  <img src="cad/deck/src/img/phone.jpg" alt="The card held on the back of an iPhone, below the cameras" width="49%">
  <img src="cad/deck/src/img/inside.jpg" alt="Exploded view: lid, microphone board, switch, module, cell, tray, magnet ring" width="49%">
</p>

The card is a parametric CadQuery model with its own checks, a Blender scene and a print project for Bambu Studio.
[cad/README.md](cad/README.md) gives every dimension, the wiring, the print settings and the assembly steps.
Only one tray is printed so far, and the current model is not printed yet.

## Repository

| Path | Content |
| --- | --- |
| [`firmware/`](firmware/) | The board firmware: a Zephyr application on nRF Connect SDK v3.4.3. |
| [`firmware/tests/host/`](firmware/tests/host/) | Tests of the parser, the key tables and the gestures that run on the Mac, without the SDK. |
| [`ios/App/`](ios/App/) | The iOS app: the Agent tab, the past runs, the Settings tab and the Status tab. |
| [`ios/BroadcastExtension/`](ios/BroadcastExtension/) | Captures the screen and serves it as JPEG frames over HTTP. |
| [`ios/Packages/AgentKit/`](ios/Packages/AgentKit/) | The agent loop and its seams: `Decider`, `Locator` and `Phone`. |
| [`ios/Packages/BoardKit/`](ios/Packages/BoardKit/) | The app's Bluetooth link to the board. |
| [`ios/Packages/FrameKit/`](ios/Packages/FrameKit/) | The frame server, its client and the capture decisions. |
| [`ios/Sim/`](ios/Sim/) | `simphone`: makes an iOS simulator look like the phone and the board, and runs the agent loop on it. |
| [`tools/bench/`](tools/bench/) | The bench test: drives a real iPhone and measures where each touch lands. |
| [`cad/`](cad/) | TESSERA: the CadQuery model, the Blender scene and the presentation deck. |
| [`docs/`](docs/) | The protocols, the firmware design, the bench test, the simulator rig and the spike reports. |

## Getting started

### You need

- A Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
- [nRF Connect SDK](https://www.nordicsemi.com/Products/Development-software/nRF-Connect-SDK) v3.4.3, installed with `nrfutil sdk-manager install v3.4.3`.
- [uv](https://docs.astral.sh/uv/) for the Python tools.
- For the hardware: a Pro Micro nRF52840 (nice!nano layout, Adafruit bootloader with S140 6.1.1), a USB-C data cable and an iPhone.

`make help` lists every target.

### Firmware

```sh
make test         # host tests, seconds, no SDK
make build        # build/abs/zephyr/zephyr.uf2, absolute pointer
make build-rel    # build/rel/zephyr/zephyr.uf2, relative pointer
make flash        # build, restart the board into its bootloader, copy, check
```

To pair the board, open Settings > Accessibility > Touch > AssistiveTouch on the iPhone and turn it on.
Then, within 2 minutes of a board reset, pair "HIDPhone Board" from AssistiveTouch > Devices > Bluetooth Devices.
Do not pair from Settings > Bluetooth.
[docs/bench-test.md](docs/bench-test.md) gives the full steps and the bench run that checks the touches.

### iOS app

```sh
make ios-test        # tests of the Swift packages and the simulator rig
make ios-provision   # once, and every 7 days on a free team: creates the provisioning profiles
make ios-install     # build, sign, install on IOS_DEVICE and launch
```

In the app, set the model endpoints in the Settings tab, start the broadcast from the Status tab, and type a goal in the Agent tab.
The API keys stay in the Keychain.

### Without a phone

The simulator rig runs the agent loop against an iOS simulator, with no phone and no board:

```sh
xcrun simctl list devices booted
make sim-run SIM_PHONE=<UDID> GOAL="Open Settings and show the About page" LOG=/tmp/run
```

[docs/simulator.md](docs/simulator.md) explains the rig, the two-simulator setup for the app, and what the simulator cannot prove.

## Safety

The board drives a real iPhone. Every board command except `ping` and `info` can touch the phone.
An agent run can open apps, type text and press buttons on the phone it drives.
Watch the first runs, and keep a hand near Stop: the agent sends no action after Stop.

## Documentation

| Document | Content |
| --- | --- |
| [docs/protocol.md](docs/protocol.md) | The contracts: the board command protocol, the frame API and the agent action schema. |
| [docs/firmware.md](docs/firmware.md) | The firmware modules, threads, watchdog and pairing window. |
| [docs/bench-test.md](docs/bench-test.md) | Flash, pair, and measure the board on a real iPhone. |
| [docs/simulator.md](docs/simulator.md) | The simulator rig `simphone`. |
| [docs/spikes.md](docs/spikes.md) | Signing, provisioning, and each case where the phone did something unexpected. |
| [ios/Packages/AgentKit/README.md](ios/Packages/AgentKit/README.md) | The agent loop, its stop rules, and how to add a control method. |
| [cad/README.md](cad/README.md) | TESSERA: dimensions, wiring, print and assembly. |
| [AGENTS.md](AGENTS.md) | The rules and the verify loop for coding agents that work on this repository. |

## Credit

Two ideas of the agent loop come from [esp32-iphone-agent](https://github.com/onehumanbeing/esp32-iphone-agent) (MIT): several actions in one model reply, and the place of the mouse pointer in the wait after an action.
No code of that project is in this repository.
