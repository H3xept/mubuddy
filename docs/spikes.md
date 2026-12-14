# Spikes S1 to S4

Four questions that the design in `docs/plan.html` left open, answered on the real app skeleton and the real `FrameServer`
on 7 and 8 December 2026. Each section gives the question, the test, what was observed, and the decision.
Values marked "inference" were reasoned out, not observed.

## Environment

- Xcode 27.2 at `/Applications/Xcode.app`. Swift 6 language mode; Swift warnings are errors.
- iPhone 16 (`iPhone17,3`), iOS 27.2.1, Developer Mode on, connected to the Mac through CoreDevice (`xcrun devicectl`).
- Team `A25CNQ56VR`: a free Personal Team with automatic signing. Two bundle IDs:
  `com.leonardocascianelli.hidphone` (app) and `com.leonardocascianelli.hidphone.broadcast` (broadcast upload extension).
- Network: the phone hosts a Personal Hotspot, and the Mac joins it. The Mac has `172.20.10.4` on `en0`, gateway
  `172.20.10.1`, and reaches the internet through the phone. The phone's IPv4 interfaces, read with `getifaddrs` in the
  app while the broadcast ran:

  | Interface | Address | What it is |
  | --- | --- | --- |
  | `lo0` | `127.0.0.1` | loopback |
  | `pdp_ip0` | `10.34.4.64` | cellular |
  | `bridge100` | `172.20.10.1` | the Personal Hotspot bridge |

  `en0` (Wi-Fi) has no IPv4 address: the phone does not join a Wi-Fi network while it hosts the hotspot.
- Reading the phone's output: `idevicesyslog` did not work. `idevice_id -l` and `idevice_id -n` list no device, so
  `idevicesyslog` only prints `Waiting for device ... to become available`: the phone is reachable through CoreDevice
  only, not through usbmuxd. What worked: `xcrun devicectl device process launch --console` bridges the app's stdout to
  the Mac. A temporary `print` in the app's poll loop wrote the phase and the interface list once a second; it is removed.

## Signing from the command line

`xcodebuild` in an agent shell sees no Apple Account (`error: No Accounts`). It can sign only with provisioning profiles
that the Xcode app already created; it cannot create a profile or add a capability to an App ID. The Xcode app holds the
signed-in account. So after every change to entitlements or capabilities in `ios/project.yml`:

1. `make ios-provision`: regenerates the project and builds it once inside the Xcode app through AppleScript
   (`tools/xcode_gui_build.applescript`). Xcode then registers the capabilities and writes new profiles. The target
   prints Xcode's build errors when it fails.
2. `make ios-build` or `make ios-install`: `xcodebuild` reuses the new profiles.

Observed: with both new capabilities, `make ios-provision` took 95 s and printed `Xcode build succeeded`; after
removing the App Group it took 12 s. The `No Accounts` error itself was observed before this session, not in it.

Free-team profiles expire after 7 days. The profiles made here expire on 2026-12-14; after that, run
`make ios-provision` again.

## S4: does the Personal Team provision App Groups and Keychain Sharing?

**Test.** Both targets got both capabilities through XcodeGen `entitlements:`: the keychain group
`$(AppIdentifierPrefix)com.leonardocascianelli.hidphone` as the first entry of `keychain-access-groups`, and the App
Group `group.com.leonardocascianelli.hidphone`. Then `make ios-provision`, `make ios-build`, and
`codesign -d --entitlements - --xml` on the built app and on `PlugIns/HIDPhoneBroadcast.appex`.

**Observed.** Xcode built and provisioned without an error. The signed entitlements:

| Key | `HIDPhone.app` | `HIDPhoneBroadcast.appex` |
| --- | --- | --- |
| `application-identifier` | `A25CNQ56VR.com.leonardocascianelli.hidphone` | `A25CNQ56VR.com.leonardocascianelli.hidphone.broadcast` |
| `keychain-access-groups` | `A25CNQ56VR.com.leonardocascianelli.hidphone` | `A25CNQ56VR.com.leonardocascianelli.hidphone` |
| `com.apple.security.application-groups` | `group.com.leonardocascianelli.hidphone` | `group.com.leonardocascianelli.hidphone` |
| `get-task-allow` | true | true |

The embedded profiles are `iOS Team Provisioning Profile: <bundle ID>`. Each allows `keychain-access-groups`
`A25CNQ56VR.*` and lists the App Group `group.com.leonardocascianelli.hidphone`.

At runtime, the build without any claim code showed a live status in the app, and the Mac's `curl` with the app's token
got `200` (S2, S3). The app and the extension therefore read the same keychain item.

**Decision.**

- The Personal Team provisions both capabilities.
- The design needs no App Group, so the App Group entitlement is removed again, and `make ios-provision` ran after the
  removal. Only `keychain-access-groups` remains.
- The token travels through the keychain: `SharedToken.loadOrCreate()` in FrameKit reads one generic-password item
  (`kSecAttrAccessibleAfterFirstUnlock`, no explicit access group, so the item lands in the first group of the
  entitlement) and creates it with a fresh random token when it does not exist. The extension starts the server with
  `.token(...)`; if the keychain refuses, it ends the broadcast with `finishBroadcastWithError` and the keychain's reason.
  The app gives the same token to its `FrameClient` and no longer claims. `FrameAuth.claim` and `FrameClient.claim()`
  stay in FrameKit as the documented fallback.

## S1: can the Personal Team sign and run an app with a broadcast upload extension?

**Test.** Leo tapped the broadcast picker in the app and "Start Broadcast". The Mac listed the phone's processes with
`xcrun devicectl device info processes` and read `/status` (through the app's console, and later through the LAN
listener from S3).

**Observed.**

- Leo's report: step 1 ("started" or the alert text) has no reported value. Step 2, the status line:
  `Live 0.5 fps 886x1918 seq 268 (and counting) x ms old` (he wrote `x` for the changing age).
- The process list at 23:58:09 held both processes:
  `13770 .../HIDPhone.app/HIDPhone` and `13781 .../HIDPhone.app/PlugIns/HIDPhoneBroadcast.appex/HIDPhoneBroadcast`.
- `/status` reported `width` 886, `height` 1918, `orientation` `up`, and `seq` grew from 138 (first sample) to 2033
  (last sample before LAN was turned off).
- The raw frame size is **886 × 1918** pixels. That is about 0.75 of the iPhone 16's native 1179 × 2556 panel
  (the panel size is a published spec, not observed here).
- `fpsIn` counts the frames the store keeps, and the skeleton keeps every frame, so it equals ReplayKit's delivery
  rate. The rate follows the screen content (inference: ReplayKit sends a new frame only when the screen changes):
  - static screen: about 1 frame per second (`fpsIn` 0.5 to 1.5; `seq` grew by 1 per second, `ageMs` about 500);
  - screen in motion: up to **60 fps** (the highest samples: `60.5` three times and `60` six times; also `53.5`,
    `47.5`, `41`).

**Decision.** S1 passes: the free team signs and runs the extension. The capture pipeline must expect 886 × 1918
frames and an uncapped rate of up to 60 fps, dropping to about 1 fps on a static screen. A frame can therefore be up to
about 1 s old when the screen does not move; `ageMs` alone does not mean that capture stalled.

## S2: can the app reach a listener in the extension over loopback?

**Test.** The extension runs `FrameServer` on `127.0.0.1:8765`; the app calls `GET /status` once a second with the
shared token. The app's Info.plist sets `NSAppTransportSecurity` / `NSAllowsLocalNetworking`.

**Observed.** The app showed `Live 0.5 fps 886x1918 seq 268 ...` (Leo's step 2). The app's console printed, for
example, `running(FrameStatus(live: true, seq: 170, ageMs: 284, width: 886, height: 1918, orientation: up,
fpsIn: 39.5, fpsOut: 0.0, clients: 0, lan: false))`. In S3 the Mac used the token from the app's URL and got `200`, so
the server accepted the token the app sends.

**Decision.** S2 passes with `NSAllowsLocalNetworking`. Plain HTTP over loopback works between the app and the
extension. A build without `NSAllowsLocalNetworking` was not tested.

## S3: can the Mac reach the extension over the network?

**Network found.** The Mac and the phone share the phone's Personal Hotspot. The phone has no `en0` address; its
address on that network is `172.20.10.1` on `bridge100` (table in Environment). The old `LANAddress.wifiIPv4()` read
only `en0`, so LAN mode would have failed with `no Wi-Fi address`.

**Change (the rule decided before the test).** `LANAddress.ipv4()` returns the `en0` address when Wi-Fi has one,
otherwise the `bridge100` address. Only these two interface names count, so it never returns a cellular (`pdp_ip*`),
VPN (`utun*`), or loopback address, and the server never binds `0.0.0.0`. The error text became
`no Wi-Fi or hotspot address`.

**Test.** Leo turned on "Serve on LAN". The app showed `http://172.20.10.1:8765/stream?t=<token>` (Leo's step 3; the
token is not recorded here). Step 4 (tap Copy) has no reported value, so the token was taken from the URL of step 3.
From the Mac:

```
$ curl -s -w ' %{http_code}' -H 'Authorization: Bearer <token>' http://172.20.10.1:8765/status
{"orientation":"up","ageMs":240,"fpsIn":1,"lan":true,"live":true,"clients":0,"fpsOut":0,"seq":1684,"width":886,"height":1918} 200

$ curl -s -i -w ' %{http_code}' -H 'Authorization: Bearer wrong' http://172.20.10.1:8765/status
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Bearer
{"error":"missing or wrong token"} 401

$ curl -s -o /dev/null -w '%{http_code}' 'http://172.20.10.1:8765/status?t=<token>'
200
```

LAN off: the Mac sent `POST /config` `{"lan": false}` over the LAN listener (not the app's toggle) and got `200`
with `"lan":false`. Then:

```
$ curl -sS http://172.20.10.1:8765/status
curl: (7) Failed to connect to 172.20.10.1 port 8765 after 1007 ms: Couldn't connect to server
$ nc -vz -G 3 172.20.10.1 8765
nc: connectx to 172.20.10.1 port 8765 (tcp) failed: Connection refused
```

`ping 172.20.10.1` still answered, so the refusal comes from the closed listener, not from a lost network.

**Decision.** S3 passes over the Personal Hotspot: the extension's listener on `bridge100` serves the Mac, the token
check works over the network, and turning `lan` off closes the port. `GET /frame.jpg` answered
`500 {"error":"JPEG encoding failed"}`, as expected while the skeleton has no JPEG encoder.

## Capture pipeline: two defects that only the phone showed

The capture pipeline passed its Mac tests before it ran on the phone. The phone then showed two defects. Each test on
the Mac had used the same wrong assumption as the code, so it could not fail.

### The throttle kept fewer frames than `fpsCap`

**Test.** The Clock app's stopwatch ran in front, because it changes the screen on every display frame. For each
`fpsCap`, the Mac read `seq` from `/status` twice, 8 s apart, and divided the growth by the time. One frame more or
less changes a value by 0.13.

**Observed.**

| `fpsCap` | Kept frames per second, first rule | Kept frames per second, slot rule |
| --- | --- | --- |
| 30 | 17.7 | 29.8 |
| 29 | 15.2 | 29.0 |
| 25 | 15.1 | 25.0 |
| 20 | 15.1 | 20.1 |
| 19 | 14.9 | 19.0 |
| 15 | 11.4 | 14.9 |
| 10 | 8.1 | 10.0 |
| 5 | 4.4 | 4.9 |

**Cause.** The first rule came from `docs/plan.html`: drop a frame that arrives less than `1/fpsCap` after the last kept
frame. ReplayKit delivered 30 frames per second, and each frame arrived a little early or late. At `fpsCap` 30, a frame
that arrived 33.2 ms after the last kept frame was dropped, and the next frame came 33.3 ms later. The first column
fits a 30 Hz source: every `fpsCap` from 19 to 29 gave 15, which is one frame in two. That ReplayKit delivers 30 frames
per second is an inference from this fit; nothing measured the delivery rate directly.

**Decision.** `CaptureThrottle` now cuts time into slots of `1/fpsCap` seconds and lets one frame pass per slot. A late
frame does not move the next slot. The cost: after a late frame, the next kept frame can follow sooner than `1/fpsCap`,
so one `fpsIn` value can exceed `fpsCap`. The highest value seen in the run was `fpsCap` + 0.5.

### Landscape frames were upside down

**Test.** Safari showed a page with text. The phone turned to landscape with its top to the left, then with its top to
the right, then back to portrait. The Mac saved `/frame.jpg` after each change of `orientation` in `/status`.

**Observed.** ReplayKit reported `right` with the top of the phone to the left, and `left` with the top to the right.
In both cases the sample buffer kept its portrait shape, with the top edge of the phone in its first row. The first
build turned `right` frames one quarter turn clockwise, as the EXIF meaning of `right` asks. Both landscape frames came
out upside down, 1280×590.

**Decision.** `FrameOrientation.clockwiseQuarterTurnsToUpright` now turns `right` frames three quarter turns and `left`
frames one. With that build, both landscape frames and the portrait frame after them were upright. `down` was not
tested: no step of the run held the phone upside down.

### Other values from the same runs

- Portrait `/frame.jpg` at the defaults: 590×1280, 84 572 bytes for the Settings app.
- `POST /config` with `maxEdge` 640 and `quality` 0.3 applied to the next frame: 296×640, 13 590 bytes.
- With the Settings app in front, `seq` stayed the same for 10 s, `ageMs` grew to 10 174, and `live` stayed true. So
  ReplayKit sends no frame while the screen does not change. That nobody touched the phone in those 10 s is an
  inference.

## The app's states: what the phone did in each special case

**Method.** Three sources ran at the same time. The Mac read `/status` twice a second. On the Mac,
`xcrun devicectl device notification observe` recorded the extension's `started` and `finished` signals and the lock
signals of iOS (`com.apple.springboard.lockstate`, `lockcomplete`, `hasBlankedScreen`), each with its time. Leo read
the label on the Home tab. All times are from 8 December 2026.

### A phone lock ends the broadcast

**Expected.** `docs/plan.html` said that ReplayKit pauses the broadcast while the phone is locked, so `/status` reports
`live: false` and the last frame ages.

**Observed.** The broadcast ran, and the Mac got `live: true` until 01:25:19. At 01:25:20 the Mac recorded the three
lock signals and the extension's `finished` signal, all in the same second. From 01:25:21 the Mac got
`Connection refused`. Leo unlocked the phone at 01:25:43: the label showed Stopped, and the red indicator of iOS was
gone. An earlier lock gave the same refusal one second after the lock. The phone has no crash report and no jetsam
report for the extension from these runs.

**Decision.** iOS 27.2 ends the broadcast at a lock and calls `broadcastFinished`; `/status` never reported
`live: false` for a lock. The app shows Stopped, and the text below the label says that a phone lock ends the
broadcast. `docs/protocol.md` and `docs/plan.html` now say the same. A consequence for the later phases: a run that needs
frames ends when the phone locks, and an automatic lock counts. Whether pointer input from the board delays the
automatic lock was not tested.

One run gave no result. The signals `started` and `finished` arrived in the same second (01:20:52), and the Mac never
reached that broadcast. Leo recalls that the label showed Live for several seconds before he locked the phone. That run
recorded no lock signals, so the mismatch is not explained. The next run did the same steps and worked as described
above.

### The other cases

| Case | Observed | State on the Home tab |
| --- | --- | --- |
| Stop from the red indicator of iOS | `finished` at 01:24:38, `Connection refused` from 01:24:39. A new broadcast 24 s later answered from 01:25:03. | Stopped |
| The app closes and opens again during a broadcast | `clients` went from 1 to 0 at 01:19:54 and back to 1 at 01:20:05. The broadcast ran through. | Live |
| Rotation of the app | `/status` reported `right`, 1280×590. Leo saw a wide, upright preview that fitted the screen. | Live |

**The relaunch during a broadcast.** S4 passed, so the token is in the keychain and the claim fallback is not in use.
The app that opens again reads the same token, finds the server on its next `/status` request, and shows Live. It then
sends its saved settings again, so the settings of the app replace a config that another client set in between. The
test for that: the Mac set `fpsCap` to 2, and `fpsIn` stayed at or below 2.5. After the relaunch `fpsIn` reached 8.
That the app's `POST /config` raised the cap is an inference from this value; nothing recorded the request.

`fpsIn` on the Home tab was between 1 and 4 with `fpsCap` at 15. The cause is the screen, not the cap: iOS sends a frame
only when the screen changes, and an idle Home tab changes about once a second.

### Protected content

Leo played "Nocturne" in the Apple TV app during a broadcast. The frames that the Mac fetched showed the picture of the
video; they were not black. Whether that video carries DRM is not known, so this run does not show what iOS does with
protected video. The black frame that `docs/plan.html` expects was not observed. The app's text says that protected content
"can show black".

## Exit checks of phase 1

One broadcast, 8 December 2026, 01:33:42 to 01:39:05, with `fpsCap` 15, `maxEdge` 1280 and `quality` 0.7. The Mac asked
for every frame with `GET /frame.jpg?after=N&wait=2000` in a loop for 3 min 49 s and read `/status` once a second.

| Check | Result | Measured |
| --- | --- | --- |
| `/frame.jpg` from the Mac shows the Settings app | Pass | 590×1280, 86 793 bytes, the first page of Settings. |
| The long poll answers within `1/fpsCap` of a change | Pass for the part that was measured | See below. |
| A landscape app comes out upright | Pass | Safari with the top of the phone to the left and to the right: both frames upright, 1280×590 ("Landscape frames were upside down" above). |
| `/stream` in the app's preview | Pass | Leo saw live video; `/status` counted 1 client; a frame of the Home tab shows the preview inside the preview. |
| `/stream?t=` in a browser on the Mac | Pass | An `<img>` in a WebKit browser showed the stopwatch at 00:48,42 and, 1.6 s later, at 00:50,08. `curl` got 39 parts in 4 s with `fps=10`. |
| A wrong token | Pass | `401` with `{"error":"missing or wrong token"}`, also with no token. The `<img>` with a wrong token stayed empty. |
| Extension memory, peak below 30 MB | Pass, in a run of 5 min 23 s | 17 MB. See below. |
| A 30-minute broadcast | Did not run | The longest broadcast with a record is this one, 5 min 23 s. It ended with the `finished` signal and no lock signal. |

**The long poll.** The header `X-Frame-Age-Ms` gives the time from the moment the extension stored the frame to the
moment it wrote the reply. 25 replies came after the request had waited 300 ms or more on a still screen, so each of them
answers one change of the screen. Their age was 1 to 5 ms, except for the first reply after the LAN listener opened
(595 ms). Over all 2901 replies the median age was 3 ms; two replies were above 66.7 ms, which is `1/fpsCap` at 15: the
595 ms reply and one of 82 ms. The network adds its own time: a `/status` round trip from the Mac took 14 ms (median)
and 20 ms (95th percentile). With the stopwatch in front, the replies came 67.0 ms apart (median; 71 ms at the 95th
percentile, 105 ms at most), which is 15.00 frames per second, and the loop missed 5 of 2907 frames.

Not measured: the time from the change on the glass to the moment ReplayKit hands the frame to the extension. The Mac
and the phone share no clock, so this part needs a camera or a second signal.

**The memory.** For this run only, the extension read its own peak footprint (`ledger_phys_footprint_peak` of
`task_vm_info`) once a second and posted the value in whole megabytes as a Darwin notification, which the Mac recorded.
The values: 14 MB in the first second, 16 MB after 10 s, 17 MB after 81 s, and no higher value in the 4 minutes after
that. During those minutes one client fetched every frame at 15 per second, a second client read `/stream`, and the
Apple TV app played video. The probe is not in the code. A jetsam report from 00:28 on the same day lists the extension
with a lifetime maximum of 1005 pages, which is 16.5 MB.

**Watching the phone from the Mac.** `xcrun devicectl device notification observe --device <UDID> --name <name>` prints
each Darwin notification with its time, for several names at once. It needs exact names, so a value travels as a part of
the name. `xcrun devicectl device info files --domain-type systemCrashLogs` lists crash and jetsam reports, and
`device copy from` fetches one.

## The board link from the app

Two installs of the `hands` branch on 8 December 2026, firmware 0.3.1, two bonds on the board. For these runs only, the
Aim test page appended each shot to a file in the app's container, and the Mac fetched the file with
`xcrun devicectl device copy from --domain-type appDataContainer`. The file log is not in the code.

### Cold launch

After each of two cold launches, the Board pill on the Home tab showed "Ready" with "HID ready, 2 bonds, pairing window
closed, no button held, firmware 0.3.1". iOS asked for Bluetooth access once, at the first launch. Leo read both
values from the screen.

### Board units follow the screen as it is shown

**Expected.** The plan held that board units are fractions of the portrait screen in every orientation. So the first
build turned a point on a landscape frame by `clockwiseQuarterTurnsToUpright` before it sent the tap.

**Observed.** With the top of the phone to the left (`right` in `/status`), that build sent `tap 29704 2797`. The page
received the touch at (772.3, 33.7) on the 852×393 landscape screen. These are the command's own fractions across the
landscape screen: 0.9065 × 852 and 0.0854 × 393. The aim was near the top-left corner, 709.7 pt away. So iOS maps the
board's absolute pointer onto the screen in its current orientation, not onto the portrait screen.

The same run showed a second defect, in the page. The page read its size outside `ignoresSafeArea`, so the size
excluded the safe areas, and the red cross missed the target by 7.0 pt in portrait. That the missing part was the safe
areas is an inference from the numbers: the height that the page used works out to about 760 pt of 852.

**Decision.** `BoardPoint(fractionX:fractionY:)` maps fractions of the upright frame straight to board units, with no
turn. The page reads the screen size inside `ignoresSafeArea`.

**Measured with the fix.** Every reply was `ok`, in 149 to 227 ms. The distance is from the aim to the location of the
touch that the page received, both in screen points.

| Phone | `orientation` in `/status` | Shots | Distance |
| --- | --- | --- | --- |
| Upright | `up` | 2 | 0.1, 0.1 pt |
| Top to the left | `right` | 3 | 0.1, 0.2, 0.1 pt |
| Top to the right | `left` | 3 | 0.2, 0.2, 0.1 pt |

The check called for 5 shots in each orientation; Leo ended the run after 8. Not tested: upside down, and a screen that
stays in portrait while the phone is sideways. For the second case, which `orientation` `/status` reports and where the
board touches are both open.

### Not run

- The background run: 10 minutes with the Settings app in front, a `ping` and a `GET /status` on each `status`
  notification, then a paste from the background. Leo skipped it. So the "Assumption, not tested yet" sentence in
  `docs/protocol.md` stays as it is. The agent run on the phone depends on it: the app holds a background task from Run
  to the run's end, which iOS ends after about 30 s on the simulator, and only these notifications could keep the app
  running past that.
- Stop during a 5 s `longpress`. Leo skipped it.

### Restore identifier

**Decision.** `BoardLink` has no CoreBluetooth restore identifier yet, although PLAN §6 asks for one. **Reason.** State
restoration helps only when iOS ends the app in the background, and no run has measured that. The background run
above decides.

## The agent run on the phone: leaving the app in front

Runs on 9 December 2026 with the iPhone 16 and the board on the Mac's USB port. The app sent its commands over
Bluetooth; the Mac sent the others over the serial port. For the runs before 12:00 the phone was on the Mac's USB cable,
and `idevicesyslog` recorded its log. In that log, SpringBoard writes `beginning transition to mode: 1` when the Home
Screen comes to the front. A build with a file log, which is not in the code, wrote one line per second with the app's
state and `backgroundTimeRemaining`.

### The run goes on in the background

**Expected.** The plan held that the board's `status` notifications keep the app running after the agent leaves it.
The 10-minute run that would test this was skipped on 8 December (see "Not run" above).

**Observed.** In the run from 11:27:52 the app was in the state `background` from 11:27:53 to 11:29:24, for 91 s. The
file log has a line for each of these seconds, each with an unlimited `backgroundTimeRemaining`. The run opened Safari,
searched, and ended with `done` while the app was still in the background. On the simulator, iOS suspended the app
after about 30 s. Not shown: a run longer than 91 s, and whether the "Done" notification arrived, which Leo did not
confirm.

### The `home` swipe stayed held once

**Observed on firmware 0.3.1.** After 1 of 7 `home` commands the card of the app in front stopped at 15 % of the
screen height, where the stroke of `act_home` ends, and stayed there. `info` showed `buttons=0`. `reset` changed
nothing. `xcrun devicectl device process launch` did not return while the card was held. The card went away when the
board was unplugged.

**Inference.** `act_home` sent the press and the first step 0 ms apart, and the lift 8 ms after the last step. A
connection event comes every 11.25 to 15 ms, so the press or the lift could arrive together with a move. The same
pattern gave a second press in a drag on 0.3.0 (`docs/firmware.md`, "Known gaps"). No log shows which reports iOS
got in the held swipe.

**Decision.** Since 0.3.2, `act_home` and `act_flick` wait 30 ms after the press, and 20 ms more before the lift, which
then comes 28 ms after the last step. The upstream agent sends the press, each step and the lift as separate Bluetooth
commands, so its press and lift never share a connection event with a move.

**Measured on 0.3.2.** The bench page was in front in Safari, changed for this run to report when it leaves the
screen. The Mac opened the page with `devicectl device process launch --payload-url` before each swipe. 10 of 10
`home` commands left Safari, 0.78 to 0.90 s after the board's reply, and the launch before the next swipe returned each
time. Leo watched the phone and saw the swipes work. At a rate of 1 in 7, 10 good swipes in a row have a chance of
about 21 %, so the runs do not prove that the held swipe is gone.

The bench on 0.3.2 passed 7 of its 8 checks: 20 of 20 rapid taps, the drag with its press 0.3 px and its lift 0.1 px
from the targets, the idle release and the keyboard. The accuracy check missed 2 of 9 taps. The two points are
(0.85, 0.30) and, right after it, (0.15, 0.55) of the screen: in 6 of 6 more pairs both taps did not reach the page,
and 6 of 6 taps at (0.50, 0.55) did. Inference: the first tap hits the AssistiveTouch button, and the second tap closes
its menu. The frames of the agent run 12 minutes later show that button at about (0.90, 0.28) of the screen; at 12:27
it was at (0.88, 0.78). The `tap` code is the same in 0.3.1 and 0.3.2.

### `key cmd+h` stopped working within one board boot

**Observed.** At 11:25, `key cmd+h` from the serial port brought the Home Screen to the front 5 times of 5. From
11:42:53 it did so 0 times of 11, and Leo saw `key cmd+h` and `key cmd+space` do nothing in Settings. The board ran
from 11:24:20 to 11:49:10 without a restart, so one boot has both results. For each of the 11 commands the phone's log
shows the four key events (Cmd down, H down, Cmd up, H up) in `backboardd`, the keyboard focus on the app in front,
and "Keyboard receives keyEvent" from UIKit in that app. It shows no transition of SpringBoard. So the keys reached
the phone, and iOS gave them to the app. A board that was unplugged and plugged in again, and a text field with the
focus, did not change the result. The cause is not established.

The upstream agent records the same over Bluetooth: "cmd+h with an app in front did nothing six times out of six
(Settings, Weather; 2026-11-26)". It leaves an app with a flick from the home bar and checks the screen after it.

**Decision.** The `home` action stays the board's `home` swipe. `open_app` still sends `key cmd+space`, which was dead
in the same minutes; that is open.

### The app checks the screen after `home`

**Observed.** While HIDPhone is in front during a run, it redraws its step list, so a new frame arrives after a `home`
that did nothing, and the result of the action was `ok`. In the run from 11:42:50 the model sent `home` four times,
each time with the result `ok` and HIDPhone still in front, and then gave up.

**Decision.** `FramePhone` compares the frame from before `home` with the quiet frame after it and sends `home` once
more when the screen stayed (`docs/protocol.md` section 3). The limit of the comparison is 0.05. In the runs from
11:17:45 and 11:42:50, where HIDPhone stayed in front, the 17 pairs of frames from one step to the next differ by 0.000
to 0.023. In the run from 11:27:52, Safari opening, its address bar opening, and a text typed into the bar differ by
0.63, 0.69 and 0.12.

Not built: the upstream rule that sends no flick on the Home Screen, where upstream saw a flick open the App Switcher.
It needs text recognition to know the Home Screen. Here a `home` on the Home Screen that changes nothing is followed
by a second `home`.

**Measured with the check.** One run from 13:24:29 on firmware 0.3.2, with the goal "Download the top trending app
from App Store and open it". Leo pressed Run with HIDPhone in front, and the frame of step 1 shows the Home Screen, so
the `home` at the start of the run left the app. The run log does not say whether one `home` or two went out.
`open_app` then brought the App Store to the front, so `key cmd+space` worked in this run. It took 8.9 s from the
Home Screen, where both `home` commands of the check go out. At 12:27, without the check, an `open_app` from the Home
Screen took 3.7 s. Leo stopped the run at step 4. Not shown on the phone: a first `home` that misses and a second one
that leaves the app.

**After that run.** `open_app` lost its pause of 1 s after `home`, because the check already waits for the quiet
screen. The wait of the check went from 1 s of quiet and at most 3 s to 0.5 s of quiet and at most 1.5 s: Safari left
the screen 0.78 to 0.90 s after the board's reply in the 10 swipes above. On the simulator rig a `home` that changed
nothing then took 3.5 s for its two commands, a `home` that left an app 1.6 s, and `open_app` 6.2 to 6.5 s from an app
in front and 8.3 s from the home screen; each of the three `open_app` runs opened its app. No phone run has measured
the new values.

### Other values from the same runs

- One `type` lost its last four characters, `rona`.
- `z-ai/glm-5.4` answered with prose in place of the JSON object once or twice per run. The run from 11:17:45 ended as
  `stuck` after three steps in a row with no action: two taps whose target Jev did not find, and one prose answer.
- One `make ios-install` stayed in its CodeSign step for 400 s.

## The faster loop on the phone (10 December 2026)

One run on the iPhone 16, method "Model + Jev", chat model `deepseek/deepseek-v4.1-flash-1017`, goal "buy a
Raspberry Pi Zero W on Amazon, add it to my cart". The run ended with the item in the basket after 12 steps: 28.7 s
of model time and 22.6 s of action time.

### iOS asks before HIDPhone opens another app by its URL

`open_app` first asked iOS to open `com.amazon.mobile.shopping://`. iOS showed an alert, `"HIDPhone" wants to open
"Amazon"`, with Cancel and Open, and gave no answer within 2 s. The step ended as `unknown: iOS did not say whether
the app opened`. At the next step the model tapped Open, and Amazon opened. The owner had not agreed to that.

iOS asks this question the first time one app opens another by a URL scheme, and the app that asks cannot turn it
off. The iPhone 17e simulator asked nothing in 70 calls, so the simulator did not show it. A question that the user
did not expect, and that the agent answers itself, is no step of an agent. So the URL launcher is gone
(`AppLauncher`, `SchemeLauncher`, `AppSchemes`), and `open_app` always goes through Spotlight.

### The model wrote `plan` as a list

The first reply held `"plan": ["Open the Amazon app", ...]`. The parser took a string only, so the step ended as
`parse error: Field "plan" must be a string, got an array`, and the Agent tab showed that text. `z-ai/glm-5.4` did
the same on the simulator. The step cost 4.9 s. The parser now takes a list of strings as one line each.

### Times of the new wait

- A tap that changed the screen took 1.7 to 2.0 s. Two taps took 3.2 s, because the screen was still changing at
  the bound of 3 s.
- A swipe took 1.2 and 1.4 s. On 9 December a swipe took 2.9 to 3.0 s.
- The first counted frame changed only at the pointer in 2 of 8 waits, and 10 later frames were left out because
  they changed only there. So the pointer does redraw on the phone after an action, as the two pointer rules assume.
