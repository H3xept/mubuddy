# The simulator rig

`simphone` makes a booted iOS simulator look like the phone hardware: its screen arrives at the frame API, as the
broadcast extension delivers the phone's screen, and an emulated board takes the commands of `docs/protocol.md` and turns
them into touches and key presses on that simulator. The app, built for the simulator, runs the agent loop against it
with no phone and no board.

The code is the Swift package `ios/Sim`: the library `SimRig` and the executable `simphone`.

## Why it emulates the hardware

An app in the background is suspended in the simulator, and the agent's first action leaves the app. So the app runs on
one simulator and stays in front, and `simphone` drives a second one. The app cannot tell the difference: it reads frames
from `127.0.0.1:8765` with the real `FrameClient` and sends board lines through the real `FramePhone`, `ActionRunner`
and `BoardSession`. A simulator build of the app differs in two places only: the board transport is TCP instead of
Bluetooth, and the frame token is the fixed string `simulator`. Both values, and the board's port, are in FrameKit's
`SimulatorRig`, which the app and the rig share. Simulators share the Mac's loopback interface.

## The two simulators

| Simulator | Role | Default |
| --- | --- | --- |
| A, the app host | Runs HIDPhone in front (`make ios-sim-install`) | `IOS_SIM ?= iPhone 17e` |
| B, the driven phone | The screen the agent sees and acts on (`make sim-serve`) | None: set `SIM_PHONE=<UDID>` |

Boot both before you start: `xcrun simctl boot <UDID>`, and `open -a Simulator` to see them. `xcrun simctl list
devices booted` lists the booted ones with their UDIDs. `make sim-serve` and `make sim-run` stop with this hint when
`SIM_PHONE` is not set.

## Install AXe

The rig sends input and captures the screen through [AXe](https://github.com/cameroncooke/AXe), version 2.2.0. On this
Mac `brew install` fails; the release tarball works:

1. Download the macOS tarball of release 2.2.0 from the AXe releases page and unpack it, for example to `/tmp/sim/axe`.
2. Put the `axe` binary on `PATH`, or set `AXE` to its path: `export AXE=/tmp/sim/axe/axe`.
3. Check it: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer axe list-simulators`.

AXe needs Xcode's developer directory, not the Command Line Tools; the Makefile sets `DEVELOPER_DIR`.

## Start it

```sh
make sim-serve SIM_PHONE=<UDID>    # pasteboard source IOS_SIM
```

`simphone serve --udid <UDID> [--app-sim <UDID or name>]` prints one line when it is ready:

```text
simphone: serving D5D9FC2A-... (402 x 874 pt): frames on http://127.0.0.1:8765 (token "simulator"), board on 127.0.0.1:8766
```

Ctrl+C, a `kill`, or closing the terminal stops it, and with it every `axe` process it started. A second Ctrl+C stops
the `axe` processes at once and exits with status 130, for an `axe` that hangs. Then start the app on simulator A; it
connects by itself.

| Port | What | Details |
| --- | --- | --- |
| 8765 | Frame API | The real `FrameServer`, token `simulator`, loopback only. A frame is published only when its JPEG differs from the previous one, as ReplayKit sends one only when the screen changes. 588 x 1279 px for an iPhone 17. |
| 8766 | Board | `docs/protocol.md` section 1 over TCP, one client at a time; a second client is closed. Replies in arrival order, each once AXe confirmed the input. |

The board answers the verbs that the app can send: `tap`, `longpress`, `drag`, `type`, `key`, `home`, `ping`, `info`,
`reset` and `result`, with the firmware's reply and error texts. `info` answers `fw=sim ptr=abs ready=1 buttons=0 bonds=1
pair=0 up=<ms>`. Positions are the firmware's units 0..32767, mapped to the simulator's screen points. Any other verb,
`press` or `scroll` for example, gets `err unknown command`. `key cmd+v` first copies the pasteboard of the `--app-sim`
simulator to the driven one when the app wrote it since the rig started, as the phone's own pasteboard holds what the
app put there; a copy made inside the driven simulator stays until then.

The emulated board differs from section 1 of `docs/protocol.md` in three ways:

- It has no queue of 4 commands and never answers `busy`: each line waits until the one before it ran.
- It answers `bad argument` to the media keys (`key volup`, `key eject`, ...), where the firmware answers `ok`: AXe
  sends only keys of the keyboard page.
- A `longpress` over 10 s is a separate touch down and up. When the up fails, the rig tries it once more.

Each command line and its reply are logged with the time it took. A command that ran longer than the app waits for its
reply is logged with `SLOW`.

Typical times on an M-series Mac: `info` under 1 ms, `tap` and `home` 85 to 90 ms, `key` and a short `type` 130 to
140 ms, `longpress X Y 800` 0.9 s, a `drag` of 400 ms 0.7 s. AXe captures about 4 frames a second, so a frame shows a
change 0.1 to 0.6 s after the reply.

## Run the agent loop without the app

`simphone run` runs the agent loop of AgentKit on one simulator, with no app and no second simulator. It is the fast
check of a decider, a prompt or a model: no app build, no Settings to fill in, one line per step, and an exit status.

```sh
export HIDPHONE_JEV_KEY=<TypeSafe key>     # OPENROUTER_API_KEY already serves the default chat model
make sim-run SIM_PHONE=<UDID> GOAL="Open Settings and show the About page"
make sim-run SIM_PHONE=<UDID> GOAL="Open Leo's notes" METHOD=model LOG=/tmp/run1
simphone run "<goal>" --udid <UDID> [--method <id>] [--steps N] [--log DIR]
```

```text
simphone: running modelWithJev on DBDD710C-...: chat z-ai/glm-5.4, jev jev-1.14.0
1. Tap "the Settings app icon" (Open the Settings app to access the About page.) -> ok [decide 6.16 s, act 1.77 s]
...
5. Done -> The About page in Settings is now displayed, ... [decide 1.84 s, act 0.00 s]
done: The About page in Settings is now displayed, ...
```

Each line holds the step, the action, the model's reason in parentheses, the result that the model sees next step, and
the seconds the model took to decide and the simulator to act. The last line is `done: <summary>`, exit status 0, or
`stopped: <why>`, exit status 1. `done` is the model's claim: look at the screen to know whether the goal was reached.
A question of the model (`ask_user`) reads its answer from standard input; at the end of the input the run stops.
`--log DIR` writes the run log of `RunRecorder` into DIR: `run.json`, `steps.jsonl` and the screenshot of each step.
At the end it adds `report.html` (`RunReport`): each step with its outcome, the screenshot the model saw with the touch
drawn on it, and the screen after the action. Open it in a browser to find the step where the run went wrong.
Ctrl+C cancels the run and stops the AXe processes; a second Ctrl+C stops them at once.

The models come from the environment. An unset variable keeps the default of the app's Settings.

| Variable | Default |
| --- | --- |
| `HIDPHONE_CHAT_URL`, `HIDPHONE_CHAT_MODEL` | `https://openrouter.ai/api/v1`, `z-ai/glm-5.4` |
| `HIDPHONE_CHAT_KEY` | `OPENROUTER_API_KEY` |
| `HIDPHONE_CHAT_EFFORT`: `none`, `minimal`, `low`, `medium` or `high` | none sent: the server's default thinking |
| `HIDPHONE_CHAT_MAX_TOKENS`: a positive integer, thinking tokens included | none sent |
| `HIDPHONE_CHAT_JSON`: `1` or `0` | `1`: JSON replies |
| `HIDPHONE_JEV_URL`, `HIDPHONE_JEV_MODEL` | `https://api.typesafe.ai/v1`, `jev-1.14.0` |
| `HIDPHONE_JEV_KEY` | none: a method that needs Jev refuses to start without it |

The phone of the run is AgentKit's `FramePhone`, the one the app uses, with the rig's executor in place of the
app's `ActionRunner` (`SimPhone`). Its frames come from a frame server on a free loopback port, so a run can go on
next to `simphone serve` on another simulator. Its steps run on the same `SimulatorBoard` as the TCP board. After an
action it waits until no new frame arrived for 1 s, at most 3 s; no new frame in 3 s gives the result `ok, but the
screen did not change`. A `wait` waits for the screen only when it changed during the wait. A text that
`ActionPlanner` pastes goes straight to the driven simulator's pasteboard.

Use the app instead when the check concerns the app's own code: `ActionRunner`, the board link (`BoardSession` and its
ids, deadlines and retries), the Agent tab, the Settings and the Keychain. A run of `simphone run` passes through none
of them.

## Use it in-process

A program that drives the simulator without the app calls the same executor that the TCP board uses:

```swift
import SimRig

let board = try await SimulatorBoard(axe: AXe.locate(), udid: udid)
try await board.run(BoardCommand(parsing: "tap 16384 16384"))   // throws CommandFailure with the board's reason
AXe.stopAll()                                                     // before the program exits
```

`SimulatorBoard` runs one command at a time; its `screen` gives the point size of the simulator.

## What the rig cannot prove

- **The Bluetooth link.** The board is TCP on loopback: no pairing, no bond, no ATT write chunks, no link loss, no HID
  report timing. `bench-test.md` covers those on the real board.
- **ReplayKit.** Frames come from AXe's screen capture, not from the broadcast extension: its memory limit, its frame
  rate and its stop when the phone locks are not exercised.
- **Background execution.** The app runs on its own simulator, so the agent never sends it to the background. Home
  pressed on that simulator during a run showed this much: the run went on for about 30 s, as long as the app's
  background task lasted, and then iOS suspended the app; a reply to the question notification woke it, and the run
  went on to its end and its notification. Whether the board's `status` notifications keep the app running on the
  phone is not shown.
- **The Dynamic Island and the notification banners during a broadcast.** `simctl io screenshot` leaves the island out,
  so a check of the run's Live Activity on the simulator reads the Lock Screen or Notification Centre (`axe swipe` down
  from the top-left corner) and the `com.apple.activitykit` log, whose `alert` category records each alert. The
  simulator has no broadcast, so it shows the notifications that the phone silences while one runs (Settings ›
  Notifications › Screen Sharing).
- **Paste with a hardware key.** `key cmd+v` reached the simulator, but the Reminders title field did not paste with it
  in our test on iOS 27.2, also when AXe sent the keys alone. A goal that types emoji or other non-ASCII text through
  the clipboard may not complete on the rig.
- **Settle times on the phone.** `FramePhone` waits for a quiet time of 0.5 s (1 s after `open_app`), at most 3 s,
  after an action. The values come from AXe's capture on the simulator (a first frame 0.1 to 0.6 s after the reply,
  bursts 0.8 s apart), not from ReplayKit on a phone.
- **The mouse pointer.** The simulator draws no pointer, so the rig proves neither of the two pointer rules of the
  wait after an action (`docs/protocol.md` section 3).
- **`open_app` by URL, and the agent's own screen.** `simphone run` has no `AppLauncher`: every `open_app` goes
  through Spotlight, and no action is refused because HIDPhone is in front.
- **The first text read on the phone.** `simphone run` waits until Vision has built its model, about 26 s in the
  first run after a build of `simphone`. The app does not wait: it starts the build when it starts. How long the
  build takes on a phone is not measured; a read during it ends after 2 s without an answer.
- **Spotlight's layout on the phone.** `SpotlightAppCheck` decides from the place of each text line, measured on the
  iPhone 17 simulator in English. Another screen size, language or iOS version can move a line out of its range; the
  rule then answers "unsure", and `open_app` presses Return.
- **The firmware's own gestures.** The board's touch paths and timing are AXe's, not the firmware's: a `drag` is AXe's
  swipe, and `reset` has nothing to release.
- **Spotlight from inside an app.** On the simulator `key cmd+space` opens Spotlight only from the home screen, also
  1 s after `home` and not yet 0.6 s after it. So `open_app` sends `home` first, and the check after `home`
  (`docs/protocol.md` section 3) waits for the quiet screen before the key goes out. Without a fixed pause, `open_app`
  opened Settings and Maps from an app in front and Settings from the home screen, one run each. Whether the phone
  needs the `home` or the wait is not measured.
