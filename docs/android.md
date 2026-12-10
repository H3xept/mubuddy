# The Android app

`android/` is the Android counterpart of `ios/`: the same app for a phone that runs Android. The app captures the
phone's own screen and serves it on the frame API, holds the Bluetooth link to the board, and runs the agent loop. The
board is the same board with the same firmware: a Bluetooth mouse and keyboard, bonded to the Android phone.

The iOS code is the specification. Each Kotlin type keeps the name of its Swift counterpart, so the package READMEs in
`ios/Packages/*/README.md` read true for both. The contracts in `docs/protocol.md` hold for both apps;
section 3, "On Android", lists the actions that differ.

## The project

`android/` is one Gradle project. Java 17 or later and the Android SDK build it; `android/local.properties` (ignored
by git) names the SDK: `sdk.dir=/opt/homebrew/share/android-commandlinetools`.

| Module | Port of | Content |
| --- | --- | --- |
| `:boardkit` | `ios/Packages/BoardKit` | The client side of the board command protocol: `BoardSession`, `BoardError`, `TcpBoardTransport`. Plain Kotlin. |
| `:framekit` | `ios/Packages/FrameKit` | The frame server, its client, and the capture decisions that need no device. Plain Kotlin. |
| `:agentkit` | `ios/Packages/AgentKit` | The agent loop and its seams: actions, parser, planner, prompts, deciders, model clients, run log. Plain Kotlin. |
| `:app` | `ios/App`, `ios/BroadcastExtension` | The app: Jetpack Compose screens, the screen capture, the Bluetooth link, the platform pieces. |
| `:rig` | `ios/Sim` | The emulated board for an Android emulator, and `rig run`, which drives a run of the app on the emulator. |

The three libraries have no Android dependency, so their tests run on the Mac in seconds.

| App package | Content |
| --- | --- |
| `capture` | `CaptureService`: a foreground service that captures the screen with MediaProjection and hosts the frame server. |
| `board` | `BleBoardLink`: the GATT client of the board's command service on the bonded board. |
| `model` | The state that the screens show: `AgentSettings`, `CaptureModel`, `BoardModel`, `StatusSummary`, `Hint`. |
| `run` | `RunModel` (one run at a time), `ActionRunner` (the executor of `FramePhone`), `RunNotifier`. |
| `platform` | `KeyStore` (model keys), `InstalledApps` (`open_app` and `home`), `MlKitScreenReader` (`find`), `BitmapCodec`. |
| `ui` | The Agent, Status and Settings tabs, Past Runs, Snapshot, Aim test. |

## Build and check

```sh
make android-test      # the tests of the libraries, the rig, and the app's unit tests (seconds)
make android-build     # the debug app: android/app/build/outputs/apk/debug/app-debug.apk
make android-install   # installs the debug app on ANDROID_SERIAL (default emulator-5554) and starts it
```

## How it differs from the iOS app

- **Screen capture.** MediaProjection takes the place of the broadcast extension. `CaptureService` runs the frame server
  in the app's own process on `127.0.0.1:8765` (and on the LAN address with "Serve on LAN"), with the frame API of
  `docs/protocol.md` section 2. The rest of the app reads frames through `FrameClient` over loopback, as on iOS. The
  token is a random string in the app's private storage. The consent dialog offers the entire screen only. The
  capture throttles to `fpsCap`, publishes a frame only when the screen changed, and keeps one bitmap and one JPEG.
- **Board link.** `BleBoardLink` finds the board among the bonded devices (the stored address first, then the command
  service's UUID, then the name), connects with `autoConnect`, asks for an MTU of 247, and subscribes to `reply` and
  `status`. It needs the `BLUETOOTH_CONNECT` permission, which the Status tab asks for.
- **Run in the background.** Android does not suspend an app that runs a foreground service, so a run goes on after
  the agent leaves the app. An ongoing notification shows the run's state and a Stop action, the Live Activity's job.
  A question and the end of a run post a notification while the app is not in front; the question's notification
  takes the answer, and the end's notification goes once the user opens the app.
- **HIDPhone black in its own capture.** Android 15 hides an app from every screen capture once one of its
  notifications looks like a one-time code to the system, and keeps it hidden until the capture stops. The run's
  notifications show the model's text, so a number such as `4821` or `1160` can set it off; Android then shows "App
  content hidden from screen share for security". The phone's own screen still shows the app, and the other apps
  stay in the capture, so a run outside HIDPhone goes on. The preview and the Aim test show HIDPhone black until
  Stop Capture and Start Capture in the Status tab.
- **Model keys.** Each key is encrypted with AES-GCM under a key of the Android Keystore and kept in the app's private
  preferences.
- **Plain HTTP.** The app allows plain HTTP to every host, because Android cannot name an address range: the frame
  server on loopback and a model server on the user's own network need it. iOS allows it for local addresses only.
- **Actions.** `home` starts the home screen and `open_app` starts the app from the app itself, without the board;
  `back` is an action of its own; paste is `ctrl+v`; `find` reads the screen with ML Kit (`docs/protocol.md`
  section 3, "On Android"). The app reads one word at its start, so the first `find` does not wait for ML Kit to load.
- **Not ported:** the Live Activity widget, `BroadcastSignal` and `SharedToken` (one process holds both sides),
  `SpotlightAppCheck`, the Probes app, and `simphone run` (`rig run` starts a run in the app instead). `rig run` does
  not take an answer to `ask_user` from its input, and Ctrl+C does not stop the run: answer and stop in the app.

## The emulator rig

The app runs on an Android emulator and acts on that same emulator, as it acts on the phone it runs on. The rig gives
the app the one part that the emulator lacks, the board:

```sh
make android-serve                 # the emulated board on 127.0.0.1:8766, for ANDROID_SERIAL
```

`rig serve` first checks that `ANDROID_SERIAL` is an emulator (`ro.kernel.qemu`, `ro.boot.qemu` or `ro.hardware`) and
stops before any change to a phone. Then it runs `adb reverse tcp:8766 tcp:8766`, so the app on the emulator reaches
the rig on the Mac; `--port` moves only the Mac's side. On an emulator
(`Build.HARDWARE` is `ranchu` or `goldfish`) the app uses `TcpBoardTransport` on `127.0.0.1:8766` in place of
Bluetooth. The rig speaks `docs/protocol.md` section 1 to one client at a time, and turns each command into input on
the emulator through one long-lived `adb shell`: `input tap`, `input motionevent` for a drag, `input keycombination` for
a key combo, `input text` for `type`. Board units map to the screen as it is shown, read again before each command
that points.

The emulated board differs from the board in these ways:

- It has no queue and never answers `busy`.
- It also takes `move`, `moveby`, `press`, `release`, `click`, `flick` and `scroll`, and the media keys as Android key
  codes. `home` (the verb) is Android's Home key.
- A `press` stays down until `release` or `reset`; the firmware lets go after 5 s without a report.

Typical times on an M-series Mac: `ping` under 10 ms, `tap` about 25 ms, `key` about 12 ms, a 400 ms `drag` 0.7 s, a
60-character `type` 1.0 s.

### Run the agent on the emulator

```sh
make android-run GOAL="Open the Clock app and show the Timer tab" METHOD=model LOG=/tmp/run1 [STEPS=15]
```

`rig run` serves the board, allows the capture (`appops set ... PROJECT_MEDIA allow`) and the notifications, starts
the app with the debug intent below, taps Start in the consent dialog, and follows the run's log on the emulator. It
prints one line per step, in the format of `simphone run` (`docs/simulator.md`), then `done: <summary>` (exit status
0) or `stopped: <why>` (exit status 1); exit status 2 when the device is not an emulator, the run did not start within
90 s, or a model is not set. When the app logs `run ended:` but its run log has no end, the rig prints that line.
`LOG` receives the run's directory at the end: `run.json`, `steps.jsonl`, the screenshots and `report.html`. Look at
the last screenshot: a run that ends with `done` is not proof that the goal is reached.

The models come from the environment variables of `simphone run` (`docs/simulator.md`). `rig run` sends every field
of each endpoint, so the app's stored settings never leak into a run: an unset effort or max tokens goes out as
`default`, and an unset key deletes the stored key.

The debug build of the app takes these string extras on the intent that starts `MainActivity`, on an emulator only; a
release build and a debug build on a phone ignore them, so another app cannot change the model endpoints:
`hidphone.chat_url`, `hidphone.chat_model`, `hidphone.chat_key`, `hidphone.chat_effort` (`default`
clears it), `hidphone.chat_max_tokens` (`default` clears it), `hidphone.chat_json`, `hidphone.jev_url`,
`hidphone.jev_model`, `hidphone.jev_key` (an empty key deletes it), `hidphone.method`, `hidphone.capture` (`true`
starts the capture), `hidphone.goal` (starts a run once the capture runs and the board is ready, within 60 s) and
`hidphone.step_limit`. The app logs each run with the tag `HIDPhone`: `adb logcat -s HIDPhone`. The runs live in
`files/Runs/` of the app; `adb exec-out run-as com.leonardocascianelli.hidphone ls files/Runs` lists them.

## Use it on a phone

1. Install the app: `make android-install ANDROID_SERIAL=<serial from adb devices>`.
2. Pair the board: Settings › Connected devices › Pair new device, within the board's pairing window
   (`docs/protocol.md` section 1, "Pairing").
3. In the app's Status tab, allow Bluetooth, then tap Start Capture and Start in the dialog that opens.
4. In the Settings tab, set the model keys, then type a goal in the Agent tab and tap Run.

Rule 1 of `AGENTS.md` holds: the board drives a person's real phone.

## What the emulator cannot prove

- **The Bluetooth link and the HID reports.** The board is TCP on loopback, and each command becomes `adb shell input`.
  Neither `BleBoardLink` nor the board's reports on Android ran: whether Android takes the absolute pointer of the
  `abs` firmware build as a pointer whose units span the screen, how its pointer shows, and whether the GATT client
  shares the link that Android's HID host holds. A first check on a phone uses the Aim test of the Status tab.
- **The keys of a Bluetooth keyboard.** `adb shell input` presses keys on a virtual keyboard, the board on a Bluetooth
  one, and the two can have different key character maps. On the API 35 emulator Meta+Escape goes back and
  Alt+Escape goes home (the fallback of `home`); a phone maker can ship its own map or shortcuts.
- **A phone's own MediaProjection rules.** Some makers stop a capture when the screen locks or after a time; the
  emulator does not.
- **ML Kit's read time on a phone.** Each read has a limit of 5 s.
