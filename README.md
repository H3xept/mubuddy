<p align="center">
  <img src="docs/assets/banner.jpg" alt="μbuddy: TESSERA compact, the clear printed card that holds the nRF52840 board, the microphone and the cell on the back of the iPhone" width="100%">
</p>

<p align="center">
  <b>An AI agent that uses a real iPhone the way a person does: with a Bluetooth mouse and keyboard.</b><br>
  No jailbreak, no developer APIs in the target app. Only taps, swipes and keys, sent from a tiny board on the back of the phone.
</p>

<p align="center">
  <a href="https://github.com/H3xept/mubuddy/actions/workflows/ci.yml"><img src="https://github.com/H3xept/mubuddy/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/iOS-18%2B-black?logo=apple" alt="iOS 18 or later">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/nRF%20Connect%20SDK-v3.4.3-00A9CE" alt="nRF Connect SDK v3.4.3">
  <img src="https://img.shields.io/badge/board-nRF52840-6E40C9" alt="nRF52840 board">
</p>

<p align="center">
  <a href="#how-it-works">How it works</a> ·
  <a href="#the-hardware-tessera">Hardware</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="CONTRIBUTING.md">Contributing</a>
</p>

---

## Highlights

- **Works on a stock iPhone.** The board pairs as a Bluetooth mouse and keyboard through AssistiveTouch. The phone needs no jailbreak, and the target apps need no changes.
- **Sees what a person sees.** A broadcast upload extension captures the screen and serves it as JPEG frames. The agent reads only pixels.
- **Three control methods.** A vision model can choose and aim each action alone, or hand the aim to a locator model.
- **Testable without a phone.** The simulator rig `simphone` emulates the board and the frame API on an iOS simulator, so the agent loop runs on a Mac.
- **Hardware that you can print.** TESSERA is a parametric CadQuery card with its own geometry checks. Ten solder joints connect four bought parts, with no custom circuit board.

## How it works

A Pro Micro nRF52840 board pairs with the iPhone as a Bluetooth mouse and keyboard.
The board takes short text commands, such as `7 tap 16384 16384`, and turns them into HID reports.
The iOS app, which appears as HIDPhone on the phone, captures the phone's screen and runs the agent loop.
In each step, a model reads the latest screenshot and chooses an action. The board then carries out the action on the phone.

```mermaid
flowchart LR
  subgraph iPhone
    ext["Broadcast extension<br/>frame API (JPEG over HTTP)"]
    app["HIDPhone app<br/>agent loop"]
    ios["iOS + AssistiveTouch"]
  end
  model["Model endpoints<br/>(vision model, Jev)"]
  board["Pro Micro nRF52840<br/>firmware"]

  ext -- screenshot --> app
  app -- "screenshot + goal + history" --> model
  model -- "JSON action" --> app
  app -- "board commands (BLE)" --> board
  board -- "HID mouse + keyboard reports" --> ios
  ios -- "new screen" --> ext
```

The app offers three control methods:

| Method | Who chooses the action | Who finds where to tap |
| --- | --- | --- |
| Model alone | The vision model | The vision model, as `x`, `y` from 0 to 1000 |
| Model + Jev | The vision model | Jev, from a short description such as `the Wi-Fi row` |
| Jev with a plan (experimental) | The vision model writes a plan once, and Jev follows it | Jev |

Jev is TypeSafe's hosted choice model. Any OpenAI-compatible chat endpoint with image input can be the vision model.
The model answers with one of `tap`, `longpress`, `drag`, `swipe`, `find`, `type`, `key`, `home`, `open_app`, `wait`, `done`, `ask_user` and `give_up`.
[docs/protocol.md](docs/protocol.md) section 3 defines each action and the board commands that it becomes.

## The hardware: TESSERA

TESSERA is a printed card that holds the board on the back of the iPhone with a magnet ring.
The latest square v5 uses three printed parts: a tray, lid and internal magnet cover. They hold the nRF52840 module, a 503040 cell, a slide switch and a MAX4466 microphone board.

**Latest print: [56.6 × 56.6 × 9.8 mm square v5](cad/README.md).** Print [tray.stl](cad/out/tray.stl), [lid.stl](cad/out/lid.stl) and [magnet_cover.stl](cad/out/magnet_cover.stl). The [complete v5 ZIP](cad/out/TESSERA-56.6-open-mic-v5.zip) includes the STLs, STEP files, Bambu project, assembly instructions and previews. The [combined STL plate](cad/out/print_plate.stl) is also available.

V5 has an open microphone port, the outward-facing logo, case-integrated board clips and magnets installed from inside after printing. No screws, glue or print pause are needed. The Bambu project carries a PETG profile; select the filament you actually use before printing. Geometry and slice checks pass; physical v5 fit and durability still need a print test. The photos below show the earlier compact design.

<p align="center">
  <img src="docs/assets/tessera-compact-phone.jpg" alt="TESSERA compact on the back of an iPhone, below the cameras" width="49%">
  <img src="docs/assets/tessera-compact-exploded.jpg" alt="TESSERA compact, exploded: the lid, the microphone board, the switch, the module, the cell, the tray and the magnet ring" width="49%">
</p>

| Version | Size | Build |
| --- | --- | --- |
| **Square v5 (latest)** | **56.6 × 56.6 × 9.8 mm** | `uv run cad/shell.py` |
| TESSERA compact (above) | 78.2 × 56.6 × 11.8 mm | `uv run cad/shell.py --variant compact` |
| TESSERA card (earlier) | 85.6 × 56.6 × 11.8 mm, the size of a credit card | `uv run cad/shell.py --variant card` |

The model checks its own geometry: wall thickness, pocket fits, wire routes, and watertight meshes.
[cad/README.md](cad/README.md) gives every dimension, the wiring, the print settings and the assembly steps.

> [!NOTE]
> One tray of an earlier version is printed. The current model of each version is not printed yet.

## Getting started

### Requirements

- A Mac with Xcode (iOS 18 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
- [nRF Connect SDK](https://www.nordicsemi.com/Products/Development-software/nRF-Connect-SDK) v3.4.3: `nrfutil sdk-manager install v3.4.3`.
- [uv](https://docs.astral.sh/uv/) for the Python tools.
- For the hardware: a Pro Micro nRF52840 (nice!nano layout, Adafruit bootloader with S140 6.1.1), a USB-C data cable and an iPhone.

`make help` lists every target.

### 1. Build and flash the firmware

```sh
make test         # host tests: seconds, no SDK
make build        # build/abs/zephyr/zephyr.uf2, absolute pointer
make build-rel    # build/rel/zephyr/zephyr.uf2, relative pointer
make flash        # build, restart the board into its bootloader, copy, check
```

### 2. Pair the board

1. On the iPhone, open **Settings › Accessibility › Touch › AssistiveTouch** and turn it on.
2. Reset the board. Within 2 minutes, pair **HIDPhone Board** from **AssistiveTouch › Devices › Bluetooth Devices**.

Do not pair from Settings › Bluetooth.
[docs/bench-test.md](docs/bench-test.md) gives the full steps and the bench run that measures where each touch lands.

### 3. Install the app

```sh
make ios-test                        # tests of the Swift packages and the simulator rig
make ios-provision IOS_DEVICE=<UDID> # once, and every 7 days on a free team
make ios-install IOS_DEVICE=<UDID>   # build, sign, install and launch
```

To sign with your own Apple team, follow [CONTRIBUTING.md](CONTRIBUTING.md#sign-the-app-with-your-own-team).
In the app, set the model endpoints in the Settings tab, start the broadcast from the Status tab, and type a goal in the Agent tab.
The API keys stay in the Keychain.

### Try it without a phone

The simulator rig runs the agent loop against an iOS simulator, with no phone and no board:

```sh
xcrun simctl list devices booted
make sim-run SIM_PHONE=<UDID> GOAL="Open Settings and show the About page" LOG=/tmp/run
```

[docs/simulator.md](docs/simulator.md) explains the rig, the setup with two simulators for the app, and what the simulator cannot prove.

## Safety

> [!WARNING]
> The board drives a real iPhone. Every board command except `ping` and `info` can touch the phone.
> An agent run can open apps, type text and press buttons on the phone that it drives.
> Watch the first runs, and keep a hand near Stop. The agent sends no action after Stop.

## Repository

| Path | Content |
| --- | --- |
| [`firmware/`](firmware/) | The board firmware: a Zephyr application on nRF Connect SDK v3.4.3, with host tests that run without the SDK. |
| [`ios/App/`](ios/App/) | The iOS app: the Agent tab, the past runs, the Settings tab and the Status tab. |
| [`ios/BroadcastExtension/`](ios/BroadcastExtension/) | Captures the screen and serves it as JPEG frames over HTTP. |
| [`ios/Packages/AgentKit/`](ios/Packages/AgentKit/) | The agent loop and its seams: `Decider`, `Locator` and `Phone`. |
| [`ios/Packages/BoardKit/`](ios/Packages/BoardKit/) | The app's Bluetooth link to the board. |
| [`ios/Packages/FrameKit/`](ios/Packages/FrameKit/) | The frame server, its client and the capture decisions. |
| [`ios/Sim/`](ios/Sim/) | `simphone`: makes an iOS simulator look like the phone and the board. |
| [`tools/`](tools/) | The flash tool, the bench test and the research spikes. |
| [`cad/`](cad/) | TESSERA: the CadQuery model, the Blender scene and the presentation deck. |
| [`docs/`](docs/) | The protocols, the firmware design, the bench test, the simulator rig and the spike reports. |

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
| [AGENTS.md](AGENTS.md) | The rules and the verify loop for people and coding agents who work on this repository. |

## Contributing

Bug reports, bench results from other phones, and pull requests are welcome.
Read [CONTRIBUTING.md](CONTRIBUTING.md) before you open a pull request, and report a security flaw as [SECURITY.md](SECURITY.md) describes.
This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md).

## Credits

Two ideas of the agent loop come from [esp32-iphone-agent](https://github.com/onehumanbeing/esp32-iphone-agent) (MIT): several actions in one model reply, and the place of the mouse pointer in the wait after an action.
No code of that project is in this repository.

## License

μbuddy is released under the [MIT License](LICENSE).
