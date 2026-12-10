# HIDPhone protocols

This file is the contract between the parts of HIDPhone:

1. The **board command protocol**: the phone app (or the Mac bench) tells the board what to tap and type.
2. The **frame API**: the broadcast extension serves the latest screen image to the app.
3. The **agent action schema**: the model tells the agent loop which action to take next.

Change this file first when a contract changes, then the code on both sides.

## 1. Board command protocol

### Lines

Commands and replies are text lines that end in `\n`. The board ignores `\r`.

```
<id> <verb> [args]        command, from the app to the board
<id> ok [detail]          reply: success
<id> err <reason>         reply: failure
? err <reason>            reply to a line that has no valid id
log <text>                board log (USB only)
```

- `<id>` is a decimal number from 0 to 2147483647. The sender picks it, usually a counter. The board echoes it and does not check uniqueness.
- Words are separated by single or repeated spaces.
- A line holds at most 255 bytes, without the `\n` and any `\r`. A longer line gets `? err line too long (max 255)`.
- The board runs one command at a time, in arrival order. Up to 4 commands wait in a queue that both transports share. When the queue is full, the board replies `<id> err busy` (`? err busy` when the line does not start with a valid id) and drops the command.
- The board sends the reply when the gesture is complete. A `tap` takes about 200 ms; a `longpress` takes its `MS`. A sender should wait for the expected length plus 2 s before it gives up.
- A reply goes back on the transport that delivered the command.

### Coordinates

`X` and `Y` are screen fractions from 0 to 32767: (0, 0) is the top-left corner and (32767, 32767) is the bottom-right corner of the screen as it is shown now, in portrait or in landscape. The bench verified the range on an iPhone in portrait: it spans the full screen, with a 0.2 px worst error. The app's Aim test verified the orientations on an iPhone 16: with the top of the phone to the left and to the right, the touch landed within 0.2 pt of the command's fractions of the landscape screen, so X runs along the long edge there (`docs/spikes.md`, "Board units follow the screen as it is shown"). Upside down was not tested.

The touch build (`ptr=touch`, `make build-touch`, for Android) is the exception: its units follow the phone's natural orientation, whichever way the screen is shown. Android maps the touch screen onto the default display and turns each touch with the display. Measured on the API 35 emulator (1080 x 2400 in portrait) with the units (8192, 24575): the touch landed at (270, 1800) in portrait, at (1800, 810) with the top of the phone to the left (display rotation 1, frame orientation `right`), at (600, 270) with the top to the right (rotation 3, `left`), and at (810, 600) upside down. With M = 32767, a point (X, Y) of the screen as shown therefore takes the units (X, Y) for `up`, (M − Y, X) for `right`, (Y, M − X) for `left`, and (M − X, M − Y) for `down`. The Android app converts each point so (section 3, "On Android"). `moveby` is a delta in natural units too.

### Verbs

| Command | Effect | Reply detail |
| --- | --- | --- |
| `ping` | Nothing. | none |
| `info` | Reports the board state. | `fw=0.3.0 ptr=abs ready=1 buttons=0 bonds=1 pair=0 up=123456` |
| `tap X Y` | Moves, waits 60 ms, presses for 60 ms, releases. | none |
| `move X Y` | Moves the pointer. With the button held, glides there. | none |
| `moveby DX DY` | Moves by a delta in the same units, each from -32767 to 32767. | none |
| `press` | Presses the button at the current position. | none |
| `release` | Releases the button. | none |
| `click` | Presses and releases at the current position. | none |
| `longpress X Y MS` | Holds at (X, Y) for MS, 1 to 60000. | none |
| `drag X1 Y1 X2 Y2 [MS]` | Presses at the start, glides to the end over MS (0 to 10000; omitted or 0 means a speed-based glide), rests, and lifts. | none |
| `flick X1 Y1 X2 Y2` | A fast stroke with no rest before the lift. | none |
| `home` | Swipes up from the home bar. On the touch build, from the bottom edge of the natural orientation. | none |
| `scroll N` | One wheel step, N from -127 to 127. The touch build has no wheel and refuses it with `not in this pointer build`, after the argument check; a `drag` scrolls there. | none |
| `type TEXT` | Types TEXT on a US layout. See "Text". | none, or `typed N of M` in an error |
| `key COMBO` | Presses and releases a key combo. See "Keys". | none |
| `reset` | Releases every button and key. | none |
| `unpair` | Deletes all bonds on the board. | none |
| `bootloader` | Releases every button and key, replies, then restarts into the UF2 bootloader after 250 ms. A new firmware file can then be copied to the drive with no RST short. | none |
| `result ID` | Returns the reply to an earlier command, from the last 8 replies. | the earlier reply after its id, e.g. `ok`, `ok fw=0.3.0 …` or `err busy` |

`info` fields: `ptr` is `abs`, `rel` or `touch` (the firmware build). `ready=1` means a phone is connected, encrypted, and subscribed to the pointer report; it does not prove that the phone takes the input. `buttons` is the held mouse button mask; on the touch build, 1 means the finger is down. `pair=1` means the pairing window is open. `up` is the uptime in ms.

The board releases a held mouse button, or lifts the finger, after 5 s without a pointer report, for example after a `press` that no `move` or `release` follows.

`result ID` exists for a sender that lost a reply, for example in a Bluetooth disconnect. Its reply is `<rid> ok <stored>`, where `<rid>` is the id of the `result` line and `<stored>` is the earlier reply after its id. A recovered success reads `43 ok ok` or `43 ok ok fw=0.3.0 …`; a recovered failure reads `43 ok err busy`. Only a failure of `result` itself is an `err`: `43 err unknown id`. The board remembers the last 8 replies that carry an id, in a ring of 8 slots. Each `err busy` reply and each reply to `result` takes a slot too, so every `result` pushes one older reply out. A `? err` reply has no id and is not remembered. When several remembered replies have the id, `result` returns the newest. A remembered reply is cut at 127 bytes. An id that is not among the last 8 replies gets `<id> err unknown id`.

### Text

`type` sends each character of TEXT as a key press. TEXT starts after the single space that follows `type`; the board drops further leading spaces. TEXT can hold printable ASCII and tab. A character with no US key stops the command with `<id> err typed N of M: bad argument`, after N characters were typed. A sender types other text (emoji, CJK) through the clipboard and `key cmd+v`.

### Keys

COMBO is zero or more modifiers and one key, joined by `+`, case-insensitive:

- Modifiers: `cmd` (or `gui`), `ctrl`, `alt` (or `opt`), `shift`.
- Keys: one ASCII character, or `return` (`enter`), `escape` (`esc`), `backspace` (`delete`), `forwarddelete`, `tab`, `space`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown`. `cmd++` is Cmd and the plus key.
- Media keys, without modifiers: `volup`, `voldown`, `mute`, `playpause`, `next`, `prev`, `eject`. `eject` shows or hides the software keyboard while a hardware keyboard is connected.

Examples: `key cmd+space` (Spotlight), `key return`, `key cmd+v`, `key shift+tab`.

### Errors

| Reason | Cause |
| --- | --- |
| `usage: <form>` | Wrong arguments. The form shows the right ones. |
| `unknown command` | The verb does not exist. |
| `not ready: pair the board, turn on AssistiveTouch` | No phone is connected and subscribed. |
| `not in this pointer build` | The verb needs another pointer build: an aiming verb (`tap`, `move`, `longpress`, `drag`, `flick`, `home`) on the relative build, or `scroll` on the touch build. |
| `bad argument` | An argument is out of range or not typeable. |
| `report failed (<errno>)` | Bluetooth refused a report for 1 s. The board releases a held button. |
| `busy` | The command queue was full. |
| `unknown id` | `result` found no reply for that id. |

### Transport: USB serial

The board shows up as a USB CDC ACM serial port (`/dev/cu.usbmodem*` on a Mac). Any baud rate works. Lines in both directions as above; `log` lines appear only here.

### Transport: Bluetooth LE command service

The board serves one custom GATT service next to the HID service, on the same connection that iOS uses for HID. iOS hides the HID service from apps, but an app can attach to the connection with `retrieveConnectedPeripherals(withServices: [service UUID])` and use this service.

| Item | UUID | Properties |
| --- | --- | --- |
| Command service | `B91C0001-1CA7-49CB-B10F-76D99E92D7D7` | primary |
| `cmd` | `B91C0002-1CA7-49CB-B10F-76D99E92D7D7` | write, write without response |
| `reply` | `B91C0003-1CA7-49CB-B10F-76D99E92D7D7` | notify |
| `status` | `B91C0004-1CA7-49CB-B10F-76D99E92D7D7` | read, notify |

- All three characteristics need an encrypted link, so only a bonded central can use them.
- `cmd` and `reply` carry byte streams, not messages. A write may hold part of a line or several lines; the board joins the bytes and splits at `\n`. The board sends reply lines in chunks of at most ATT MTU − 3 bytes; the app joins them and splits at `\n`.
- A write to `cmd` must fit in one ATT packet (ATT MTU − 3 bytes): the board refuses long (prepared) writes. The board drops a partial line when the central disconnects; commands that wait in the queue or run still run. A reply whose central has disconnected is lost; `result ID` recovers it.
- `status` is a 12-byte value, little-endian. The board notifies it when the central subscribes and then every 1 s while the central stays subscribed. Assumption, seen in one run of 91 s (`docs/spikes.md`) and not tested for longer: the notifications keep an iOS app running in the background with the `bluetooth-central` mode.

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 1 | version, 1 |
| 1 | 1 | flags: bit 0 HID ready, bit 1 mouse button held (the finger down on the touch build), bit 2 pairing window open, bit 3 the board aims (the absolute or the touch build; 0 on the relative build) |
| 2 | 1 | commands waiting in the queue, not counting the running one |
| 3 | 1 | number of bonds |
| 4 | 4 | uptime in seconds |
| 8 | 4 | id of the last command that ran to its reply (a command dropped as busy does not count), 0xFFFFFFFF before the first |

The board registers the command service before the HID service, so its handles stay stable, and it supports Service Changed. iOS caches the GATT table and the HID report map per bond, and Android caches the report map: after a firmware change to either, or a switch between the builds, forget the board on the phone and pair again.

The Android app (`docs/android.md`) uses the same service through `BleBoardLink`: it connects to the bonded board, asks for an ATT MTU of 247, and subscribes to `reply` and `status`.

### Transport: TCP (simulator)

A simulator has no Bluetooth, so the simulator build of the app reaches an emulated board, the simulator rig in `ios/Sim`, over TCP on `127.0.0.1:8766`. The device build never uses it. The rig serves one client at a time. The byte stream is the same as on the command service: the app writes `<id> <verb> [args]\n` and reads reply lines, and the "Client rules" below apply unchanged.

The Android app does the same on an emulator: `TcpBoardTransport` in `:boardkit` connects to `127.0.0.1:8766`, which `adb reverse` forwards to the Android rig in `android/rig`.

`TCPBoardTransport` in BoardKit gives the session the events of the Bluetooth transport:

- `connecting` until the TCP connection is up, then `ready` with a write length of 62 bytes, the chunk size of the command service at an ATT MTU of 65.
- One synthetic `status` value at connect, since TCP has no `status` characteristic: version 1, HID ready, absolute pointer build, 1 bond, no last id. It is not repeated.
- Each chunk counts as acknowledged when the TCP stack takes it; a send error is a failed write.
- When the rig closes the connection or refuses it, the link goes back to `connecting`, and the transport tries again every second.

### Pairing

The board accepts a new bond only while its pairing window is open: for 120 s after it starts, or at any time while it has no bond. To pair a new phone, reset the board (RST to GND once) and pair within 2 minutes. Every pairing needs the window, also a bonded phone that forgot the board and pairs again; outside the window the board refuses it ("pairing not allowed"). A bonded phone reconnects without pairing at any time. Pairing uses LE Secure Connections, Just Works. The board keeps up to 3 bonds (2 before firmware 0.4.0); with 3 stored, a new pairing fails until `unpair` deletes them. The board takes one connection: a bonded phone that reconnects first keeps the other phones out, so turn its Bluetooth off before another phone pairs or connects.

### Client rules

A client that sends commands over the Bluetooth command service follows these rules, so that every client reports the same outcome for the same events. `ios/Packages/BoardKit` implements them.

1. **Ids.** The client keeps a counter that starts at a random value and wraps inside 0 to 2147483647. Every line it writes gets a fresh id, also a retry, because `result` returns the newest reply for an id.
2. **One command at a time.** The client writes the next line after the previous command's reply, error, or deadline. It registers the id before it writes the first chunk, and accepts the reply before the acknowledgement of the last chunk: the Bluetooth receive thread has a lower priority than the command worker, so the reply to a short command can arrive first.
3. **Writes.** With response, in chunks of `maximumWriteValueLength(for: .withoutResponse)` bytes (62 at an ATT MTU of 65), each chunk after the acknowledgement of the previous one. The chunks of two lines never mix. A line cut short with the link still up leaves a partial line on the board. Before its next line, the client writes 256 spaces and `\n`: the board drops that line as too long, the partial line with it, and answers `? err line too long (max 255)`, which the client ignores.
4. **Busy.** `<id> err busy` means the board dropped the command. The client retries with a fresh id after 100, 200, 400 and 800 ms, then reports that the command did not run.
5. **Deadline.** Each command has a budget, an upper bound of its run time from `firmware/src/actions.c`: `longpress` MS + 1 s; `drag` MS + 1 s, or 3 s when MS is 0 or absent; `type` 20 ms per byte of the command + 1 s; every other verb 3 s. The deadline is the budget plus 2 s after the acknowledgement of the last chunk. Without a reply by then, with the link up, the outcome is unknown, and the client drops a later reply to that id. The deadline assumes one sender: commands that another host sends over USB at the same time delay the reply.
6. **Disconnect with a command in flight.** When the last chunk was not written yet, the board did not run the command. When it was written, the client waits up to 8 s for the link, then sends `result <id>` once, with a fresh id and the deadline of the original command. A stored `ok …` or `err …` is the command's reply. `err unknown id` means the command did not run if the last chunk was never acknowledged, and an unknown outcome if it was. Anything else, a second disconnect included, gives an unknown outcome. The client does not poll: each `result` costs a ring slot.
7. **No automatic retry of a gesture.** The client retries only `busy`. A doubled tap is worse than a reported error.

A `? err` reply while a command is in flight means that the byte stream is damaged: the client fails that command, whose outcome is unknown. A reply with an unknown id is dropped.

## 2. Frame API

The broadcast extension serves HTTP/1.1 on `127.0.0.1:8765`. With LAN mode on, it also listens on the phone's LAN address, same port: the Wi-Fi address, or the Personal Hotspot address when Wi-Fi has none (the phone then hosts the network). It never listens on a cellular, VPN, or wildcard address.

The Android app serves the same API from `CaptureService`, a foreground service of the app's own process, with the same addresses and port (`docs/android.md`). The server code is the port of FrameKit in `android/framekit`, so the routes, fields and status codes below hold for both.

### Requests

- The server closes the connection after each response, except `/stream`.
- Headers may total 8 KB and a body 4 KB. Larger requests get `431` or `413`.
- Every route except `/claim` needs the token: `Authorization: Bearer <token>`, or `?t=<token>` in the query (for browser `<img>` tags). A missing or wrong token gets `401`.
- Unknown paths get `404`; a wrong method gets `405` with an `Allow` header. The server checks in this order: `404`, `405`, then `401`.
- Every error response carries a JSON body `{"error": "..."}`. A `401` adds `WWW-Authenticate: Bearer`. A request with `Transfer-Encoding` gets `501`; an HTTP version other than 1.0 or 1.1 gets `505`.
- A client that sends no complete request within 10 s is disconnected.

### Routes

| Route | Response |
| --- | --- |
| `GET /status` | `200` JSON, below. |
| `GET /frame.jpg` | `200` with the latest JPEG and headers `X-Frame-Seq`, `X-Frame-Age-Ms`, `X-Frame-Width`, `X-Frame-Height`, `X-Frame-Orientation`. `X-Frame-Orientation` is the frame's orientation at the capture, as `orientation` in `/status`: `up`, `down`, `left` or `right`. `503` when no frame exists yet. |
| `GET /frame.jpg?after=SEQ&wait=MS` | Long poll. Answers like `/frame.jpg` as soon as a frame with `seq > SEQ` exists, or `204` after MS (0 to 30000). `after` and `wait` default to 0, so `?wait=MS` alone waits for the first frame. Invalid values get `400`. |
| `GET /stream?fps=N` | `200` `multipart/x-mixed-replace; boundary=frame`. One JPEG part per new frame, at most N per second (1 to 30, default 5). Each part has `Content-Type: image/jpeg`, `Content-Length`, and `X-Frame-Seq`. A slow client skips to the latest frame; the server never queues frames for a client. |
| `POST /config` | JSON body with any of the config fields below. `200` with the full config, or `400` with `{"error": "..."}`. If `lan: true` cannot open a listener (no Wi-Fi or hotspot address), the reply is `400` and `lan` stays false. |
| `POST /claim` | Fallback auth, below. `200` `{"token": "..."}`, or `403`. |

`/status` body:

```json
{"live": true, "seq": 1042, "ageMs": 180, "width": 590, "height": 1280,
 "orientation": "up", "fpsIn": 4.9, "fpsOut": 4.8, "clients": 1, "lan": false}
```

- `live` is false before the first frame and while iOS pauses the broadcast. The server exists only while the broadcast runs: when the broadcast ends, the extension closes the server, and a new connection is refused. A phone lock ends the broadcast; it does not pause it (observed on an iPhone 16 with iOS 27.2).
- `seq` starts at 1 for the first frame and grows by 1 per kept frame; 0 means no frame yet.
- `orientation` is the orientation ReplayKit reported for the latest frame: `up`, `down`, `left`, or `right`. ReplayKit reports `right` when the top of the phone points left, and `left` when the top points right (observed on an iPhone 16 with iOS 27.2). Served frames are always upright.
- `fpsIn` counts kept frames per second; `fpsOut` counts JPEGs sent per second over all clients. Both cover the last 2 s. Over a long time the extension keeps at most `fpsCap` frames per second; one `fpsIn` value can exceed `fpsCap` by up to 1.
- `clients` counts open `/stream` connections and waiting long polls.

Config fields:

| Field | Type | Range | Default |
| --- | --- | --- | --- |
| `fpsCap` | number | 1 to 30 | 5 |
| `maxEdge` | integer | 320 to 2560 | 1280 |
| `quality` | number | 0.1 to 1.0 | 0.7 |
| `lan` | bool | | false |

### Token

The app and the extension share the token through a keychain item: the first one that needs it creates it, and the extension starts the server with it. The Personal Team provisions Keychain Sharing (`docs/spikes.md`, S4). The server also implements a claim fallback for a build without Keychain Sharing: for 10 s after the broadcast starts, the first `POST /claim` gets a fresh random token, and every later claim gets `403`. The app does not use it.

On Android one process holds the server and its client, so the token is a random string in the app's private storage, and no claim happens.

## 3. Agent action schema

Each step, the model returns one JSON object. Coordinates are integers from 0 to 1000 on the screenshot it saw: (0, 0) is the top-left corner and (1000, 1000) the bottom-right corner.

`tap` and `longpress` point at their element in one of two ways, set by the control method:

- **By coordinates** (method `model`): `x` and `y`.
- **By target** (methods with Jev): `target`, a short description of the element, such as `the Wi-Fi row`. Jev finds the element on the screenshot, and the app taps the centre of its box. An object with `x` or `y` is a parse error in this mode, so that every tap goes through Jev. When Jev scores the element below 0.7 as visible, nothing is sent, and the step result is `the target is not on the screen: <target>`.

| `action` | Fields | Board commands |
| --- | --- | --- |
| `tap` | `x`, `y`; or `target` | `tap X Y` |
| `longpress` | `x`, `y`; or `target`. `ms` (optional, 300 to 5000, default 800) | `longpress X Y MS` |
| `drag` | `x1`, `y1`, `x2`, `y2`, `ms` (optional, 100 to 5000, default 400), in both modes | `drag X1 Y1 X2 Y2 MS` |
| `swipe` | `direction`: `up`, `down`, `left` or `right`, the way the finger moves (`up` shows what is below) | One `drag` of 500 across the centre in 400 ms, e.g. `up`: `drag 16384 24575 16384 8192 400` |
| `find` | `text`: the words to look for, 1 to 80 characters on one line; `direction` (optional): `up` (default) or `down`, as for `swipe` | None of its own: one `swipe` per step until the words show; see below |
| `type` | `text` (1 to 500 characters, counted as grapheme clusters); by target also `target` (optional) | See "Typing"; with `target`, see below |
| `key` | `combo`: one word with no spaces, e.g. `cmd+space` | `key COMBO` |
| `home` | none | `home`, then the check below |
| `open_app` | `name`, with no line break | `home` with its check, `key cmd+space`, pause 600 ms, `key cmd+a`, NAME typed by the Typing rules, the app check, `key return`. Without a board command when the app opens the URL of NAME: see below |
| `wait` | `ms` (100 to 10000) | pause |
| `done` | `summary` | none; the run ends |
| `ask_user` | `question` | none; the run pauses |
| `give_up` | `reason` | none; the run ends without the goal |

**The wait after an action.** After each action that sends commands, except `home` and `wait`, the app waits until the screen is quiet: 0.5 s without a frame that counts as a change (1 s after `open_app`, because an app that loads pauses longer than an animation), at most 3 s in all. A new frame alone is no change: ReplayKit sends about one frame a second on a still screen. Each frame becomes a grey thumbnail of 32 × 32 pixels, without rows 0 and 1 (the status bar and the Dynamic Island, which change by themselves). A cell changed when it differs by more than 4 grey levels: two captures of one screen differed by at most 1, a re-encoded JPEG by at most 3, and the smallest real changes measured on the phone by 5 to 30. The first reference is the frame from before the action. A frame counts, and becomes the reference, when it has a changed cell against the reference, unless it changes at most 2 cells and has none against the reference before: a blinking text cursor. A frame that is not an image counts. The mouse pointer has two rules, for the actions that move it (`tap`, `longpress`, `drag`, `swipe`). Its place is the cell of the action's last point and the 8 cells around it. When the first counted frame has no changed cell outside the pointer's old place and its new one, the pointer moved and the screen did not answer yet, so the quiet time is 0.8 s. After the first counted frame, a frame whose changed cells all lie at the pointer's new place does not count: iOS dims a pointer that rests. The 0.5 s and both pointer rules are not measured on the phone; the `settle` event of a step's trace shows when the first and the last counted frame came. With no counted frame within the 3 s, the result is `ok, but the screen did not change`. On the phone a tap moves the mouse pointer, so a tap almost never reports `unchanged`. A `wait` pauses, then compares the newest frame with the frame from before: without a changed cell it ends at once, else it waits as above, up to 3 s more, from that frame on, without the pointer rules. It looks at the state after the pause only: a change that came and went during the pause does not make it longer. The app checks for Stop before each command of an action.

**The check after `home`.** The board's swipe does not always leave the app in front. So after each `home` the app waits until the screen is quiet, for no new frame within 0.5 s and at most 1.5 s in all, and compares that frame with the frame from before the command. Each frame becomes a grey thumbnail of 32 × 32 pixels, and the difference is the mean distance of the pixels, from 0 to 1. A difference of at most 0.05, or no new frame at all, means that the screen stayed, and the app sends `home` once more. One action sends at most two `home` commands. When the screen stayed after the second one too, the result of a `home` action is `ok, but the screen did not change`, and an `open_app` goes on, because the phone can be on the Home Screen already. The wait of the check is also the pause between `home` and `key cmd+space` in `open_app`.

**`type` with a target.** In the methods with Jev, `type` may carry `target`, the field to type into. Absent or `null`, the text goes to the field that holds the cursor, as in method `model`, which ignores the field. With a target, `x` or `y` is a parse error, as for `tap`, and so is a text that starts with a line break: the text before it is what shows that the typing reached the field. The app splits the action into up to three steps, each with its own record, its own Stop check, and the stuck rule:

1. The tap on the target, located as for `tap`. A target that is not visible is the same skip, and nothing follows.
2. When the tap's result is `ok` or `ok, but the screen did not change` (a tap on a field that holds the cursor already changes nothing): the text up to its first line break, without asking the model. Any other result: the model decides, and nothing is typed.
3. When the text has a line break and step 2 went as planned: Jev checks, in one request, that the screenshot shows the typed text in the target. Yes: the rest, from the line break on, so a `"\n"` presses Return. No, or an answer without the fields: the model decides, and its prompt says that the rest was not sent and shows it. A tap that hit another element, such as a conversation row instead of the field, thus never gets a Return.

**Several actions in one reply (`then`).** A model request takes about 5 s, so one reply may carry up to three further actions. The reply stays one JSON object: its action, plus `then`, an array of 1 to 3 action objects that the app sends in order after it. Each entry is a step of its own, with its own screenshot, record, Stop check and history line, but without a model request.

- `then` takes `tap`, `longpress`, `drag`, `swipe`, `type`, `wait` and `find`. It refuses `key`, `home`, `open_app`, `done`, `ask_user`, `give_up`, and a `then` inside an entry. `done`, `ask_user` and `give_up` take no `then`.
- Each entry follows the pointing rules of the method, as a first action does: by target, a `tap` or `longpress` with `x` or `y` is a parse error.
- A `type` in `then` may hold a line break only with `target`. Without one it is a parse error, and its message tells the model to send the Return in a later reply. With one, the Return waits for the text check above. So no Return in `then` submits a text that nothing checked.
- The `plan` and `note` of an entry are ignored, and its `reason` is kept. The reply's plan and note come from its first action.
- The app checks the whole reply, the first action and every entry, before anything goes to Jev or the phone. One bad entry makes the whole reply a parse error, and the message names the entry and the cause, e.g. `Entry 2 of "then": Missing field "y" for action "tap".`
- The app reads a reply strictly: a `{` before the first valid object that is never closed is a parse error. A reply that the model server cut off after a complete entry of `then` would otherwise run that entry as if it were the reply. A balanced span that is not JSON, such as `{this}` in prose, is still skipped.

An entry goes out only while every gate holds:

1. The step before ended `ok`. `ok, but the screen did not change`, a failure, or an unknown result means that the steps did not go as the model foresaw. (Inside a `type` with a target, the tap's `ok, but the screen did not change` still counts as planned, as above.)
2. An entry with coordinates (a `tap` or `longpress` of method `model`, and a `drag`): the screen is still the screen that the model saw when it wrote the reply, by the mean measure of the check after `home`. Its coordinates point at that screenshot; on any other screen they mean nothing.
3. An entry with a target: Jev finds the target on the screenshot of the entry's own step. A target that is not visible stops the rest.

`swipe`, `wait`, `find` and a `type` without target need gate 1 only. An action in progress, a `type` with a target or a `find`, finishes before the next entry. When it fails (the tap's result, the text check, or a `find` that ends without its words), the rest is not sent either.

When an entry is not sent, no later entry of that reply is sent, and the model decides in the same step, so no step is lost. Its prompt carries a note that lists each action that was not sent, as compact JSON, with the reason: the step before did not end ok; the screen changed, so the coordinates would point at a screen the model did not see; the target is not on the screen; the text check failed; or how the `find` ended. The note ends with `Decide again from the screenshot.`

A prompt lists the last 8 steps, and a reply with `then` fills them fast. So when earlier steps are not shown, the prompt still lists each of them whose result is an answer of the user (`the user answered: ...`), with its step number, before the shown steps.

**`find`.** `find` scrolls until a line of the screen shows its words. The phone never gets it: the app reads each screenshot with the text recognition of the device (Vision), without a model request, and sends one `swipe` per step in the direction, with the reason `Find "WORDS"`. A line shows the words when it holds the same words in the same order, as whole words, without regard to case, diacritics, or the spaces and punctuation between them. A longer line counts: `Not available` shows `available`, and the model judges the screen afterwards. `About` does not show `Abo`.

- The words show: the next entry of `then` goes on in the same step, through its gates. With no entry left, the model decides, and its prompt says that the screen now shows the words after N swipes. When `find` is the first action of the reply and the words show before any swipe, the step is a skip whose result says that the words are on the screen already: one step makes at most one model request.
- The words do not show after 6 swipes, or a swipe left the same screen as before it (the end of the list, by the mean measure of the check after `home`), or a swipe's result was not `ok`, or the screen cannot be read: the rest of the reply is not sent, and the model decides. Its prompt says how the `find` ended and after how many swipes. In the step of the reply itself, the step is a skip whose result says the same.

**The app's own screen.** On the phone the agent runs in HIDPhone, and HIDPhone is in front when a run starts and after the user answered a question. A command would then land on HIDPhone, on its Stop button too. So while HIDPhone is in front and active, the app sends the commands of `home`, `open_app` and `wait` only. Every other action sends nothing, and its result is `failed: the agent's own app is in front, so nothing was sent. Leave it first with open_app or home`. `simphone run` has no such rule: there the agent does not run on the device that it drives.

**No `open_app` by URL.** `open_app` always goes through Spotlight. An app can open another app by its URL, without a board command, but iOS then asks the user `"HIDPhone" wants to open "Amazon"`, with Cancel and Open, the first time for each app. The user did not ask for that question, and the model answered it with a tap on Open (docs/spikes.md). The simulator asks no such question.

**The search field of `open_app`.** Spotlight keeps the text of the last search for some time: on the simulator, opened 5 s after a search for "Maps", its field still held "Maps", and "Settings" typed then gave "MapsSettings", whose Return opens a web search. So `key cmd+a` selects what the field holds before the name is typed, and the name replaces it. In an empty field the key does nothing. Whether the phone keeps the text, and how long, is not measured.

**The app check.** `open_app` reads Spotlight's results before it presses Return, in every method. The read runs on the device, with the text recognition of Vision, and needs no model. After the last character of the name, the app reads the newest frame and then each frame that counts as a change, until the answer is "present" or 1.5 s are over. The answer of the last read holds. The rule works on the place of each text line, in thousandths of the frame:

- Unsure unless a line low on the screen starts with the name: the search field. The key that opens Spotlight sometimes does nothing, and a Home Screen must not read as a missing app. Unsure also while the results are not there: no section header, or "Siri Suggestions".
- Present when the first section is "Top Hit", it shows app tiles (an icon with its name under it), and the first tile's name is NAME, also shortened or misspelled. Return opens that tile.
- Absent when the "Top Hit" is a wide row (a page inside Settings, a switch) or missing, no "Apps" section shows, and the header after "Suggestions" was read.
- Unsure otherwise: the "Top Hit" is another app, or the app can be in the "Apps" section.

The rule knows the English section names only. On a phone in another language every read is unsure, and `open_app` presses Return after the 1.5 s. On the iPhone 17 simulator (588 × 1279 px, on-screen keyboard), over 109 frames with a known answer, the rule gave no wrong "present" and no wrong "absent", and called 3 frames unsure that had a sure answer. Over 854 frames taken while the result list filled, it gave no "absent" for an app that the finished list showed. The first right answer came 0.11 to 0.79 s after the last character (median 0.35 s), and one read took 68 ms on the Mac (median). Nothing of this is measured on a phone.

The first read of a program is slow, because Vision then builds its model and stores it for that program: 26 s on the Mac, and 0.05 to 0.15 s for each later read, in a new process too. A new build of the program builds the model again. So the app reads one drawn word when it starts, and a read that is not done after 2 s counts as unsure. The same limit ends a `find` whose screen cannot be read in time.

- Present: `key return`, then the wait after an action. The app records the name as installed, also for later runs; `simphone run` keeps it for the run only.
- Unsure, or the frame cannot be read: `key return`, then the wait after an action. Nothing is recorded.
- Absent: `home` with its check, which closes Spotlight, and no `key return`. The result is `failed: Spotlight shows no app named "NAME"`. The name counts as missing for the rest of the run, and leaves the installed names.

The wait after `key return` counts the changes against the frames of the read, so a Return that opened nothing gives `ok, but the screen did not change`. Each later prompt lists the installed names and the missing ones.

Every object may also carry `reason`, a short string the run log stores; in `give_up` it is required and tells the user why. A model gives up when the goal cannot be done on the phone, or when several different attempts made no progress. The string fields `combo`, `name`, `summary`, `question`, `target`, and the `reason` of `give_up` must not be empty or blank. `text` must not be empty, but it may be only whitespace: a `type` of `"\n"` presses Return, which submits a field. The parser ignores unknown fields.

Every object, `give_up` and `done` included, may also carry `plan` and `note`, two strings that the model writes for its own later steps. `plan` replaces the plan it wrote before; `note` adds one fact to its notes. `plan` may also be a list of strings, which the app joins with one entry per line: models write a numbered list so. An absent, `null` or blank field changes nothing. The app keeps the plan to 600 characters, each note to 200 characters, and the 8 newest notes, each once, and shows them in each later prompt. The history line of a step leaves both out, so two actions that differ only in them are the same action for the stuck rule.

```json
{"action": "tap", "x": 512, "y": 88, "reason": "Open the Wi-Fi row"}
{"action": "tap", "target": "the Wi-Fi row", "reason": "Open the Wi-Fi settings"}
{"action": "type", "target": "the search field", "text": "AA batteries\n", "reason": "Search for the batteries"}
{"action": "swipe", "direction": "up", "reason": "About is below the fold"}
{"action": "open_app", "name": "Amazon", "plan": "1. Open Amazon 2. Search for AA batteries 3. Report the cheapest price"}
{"action": "swipe", "direction": "up", "note": "The first result costs 9.99 €"}
{"action": "give_up", "reason": "This phone has no Camera app."}
{"action": "tap", "x": 500, "y": 140, "reason": "Open the search field", "then": [{"action": "type", "text": "milk"}]}
{"action": "find", "text": "About", "reason": "About is further down", "then": [{"action": "tap", "target": "the About row"}]}
```

- Board units: `round(v * 32767 / 1000)`, for `x` and `y` alike.
- Typing: text with only printable ASCII and tab goes out as `type` commands of at most 200 bytes of text each. A newline becomes `key return`. Each leading space of a chunk goes out as `key space`, because the board drops leading spaces. Text with any other character goes through the clipboard: the app writes it to the pasteboard, then sends `key cmd+v`.
- An object with an unknown `action`, a missing field, or a value out of range is a parse error. The loop shows the error to the model and asks again.

### On Android

The Android app keeps this contract with the differences below; the parser, the planner and the prompts of `android/agentkit` follow them. Each key command was checked on the API 35 emulator.

| `action` | Fields | Board commands |
| --- | --- | --- |
| `home` | none | none: the app starts the home screen; when the screen stayed, `key alt+escape`; the check after each try |
| `back` | none | `key cmd+escape` |
| `open_app` | `name`, with no line break | none; see below |

- **`home`.** The app starts the home screen itself, as it starts an app for `open_app` (the same grant), and sends no board command. Then the check after `home` follows. When the screen stayed, the second try sends `key alt+escape`: Android's key character map turns Alt+Escape into HOME, but only as a fallback, so a focused text field (a search field, say) consumes the Escape and the key does nothing; the start of the home screen leaves any app. The key stays as the fallback when Android refuses the start. `cmd+h` and `cmd+return` do nothing there. The check after the second try is as before, and one `home` makes at most two tries.
- **`back`.** A further action, on Android only, without fields: `{"action": "back"}`. It sends `key cmd+escape`, the system's Back shortcut, then the wait after an action. An extra field is ignored, as for `home`. `then` refuses `back`, as it refuses `home`: the screen after it cannot be foreseen. A parse error that lists the actions names `back` after `home`.
- **`open_app`.** No board command. The app looks the name up among the apps that the launcher shows, and starts the launch activity of the app it finds. Android allows the start from the background while a screen capture runs, because it then grants `SYSTEM_ALERT_WINDOW`. A name finds a label by the first of these rules that gives an answer: the same text without regard to case and diacritics; the same letters and digits (`Wi-Fi` is `WiFi`); one label holds the name's words in order, the last one perhaps cut (`Play Store` finds `Google Play Store`); the name holds one label's words with a word too many (`Settings app` finds `Settings`), the label at the end of the name first (`Google Chrome` finds `Chrome`, not `Google`). The last two rules hold only when one label fits.
  - Found: the name is recorded as installed, then the wait after an action follows (1 s quiet, as after `open_app` on iOS).
  - Not found: no command. The name counts as missing for the rest of the run and leaves the installed names, and the result is `failed: no app named "NAME" is installed`.
  - There is no Spotlight, no `key cmd+space`, no `key cmd+a`, and no app check. Each later prompt lists the installed names and the missing ones, as on iOS.
- **Paste.** Text that the Typing rule sends through the clipboard goes to the `ClipboardManager`, then `key ctrl+v`, Android's paste shortcut. The app clears its own clip 60 s later, or once HIDPhone is in front again when it was in the background at that time; a clip from another app stays.
- **`find`.** The app reads each screenshot with the text recognition of ML Kit, on the device and without a model request. The rule of `find` is the same.
- **The app's own screen.** The rule holds: while HIDPhone is in front and resumed, only `home`, `open_app` and `wait` send anything, and every other action, `back` too, gets the same `failed` result. The app checks again right before each board command of such an action. When HIDPhone came to the front after the first command went out, the rest is not sent, and the result is `failed: the agent's own app came to the front, so the rest of the action was not sent. Leave it first with open_app or home`.
- **The prompts** speak of an Android phone: they name no iPhone, iOS, Spotlight, Dynamic Island or AssistiveTouch, list `back`, and send the model to Chrome where the iPhone's prompt names Safari.
- **The touch build.** The Android app needs the touch build (`ptr=touch`): Android takes no absolute mouse. Its units follow the phone's natural orientation (section 1, "Coordinates"). So the app turns each point of `tap`, `longpress`, `drag` and `swipe` into natural units, with the orientation of the screenshot that the model saw (the `X-Frame-Orientation` of its frame). Before the first screenshot, the newest frame's orientation counts. When the newest frame has another orientation, the screen turned since that screenshot, and the point would land elsewhere: nothing is sent, and the result is `failed: the screen turned since the screenshot, so nothing was sent. Choose the action again on the new screenshot`.
- **The wait after an action** has no pointer rules: a touch screen draws no pointer, and the rule for the frames after the first counted one could miss a real change at the touched spot, such as a switch. The quiet time is 0.5 s after every action but `open_app`, and a `tap` that changed nothing reports `unchanged`.
