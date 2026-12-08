# BoardKit

The app's link to the HIDPhone board. A host sends a board command line and gets the reply
detail or a typed `BoardError`. BoardKit implements the client side of `docs/protocol.md`
section 1, including its "Client rules", over the board's Bluetooth LE command service.

Foundation, CoreBluetooth, Network and Synchronization only. iOS 18, macOS 15, Swift 6 language mode.
The package builds on macOS so that `swift test` runs there; no Bluetooth code runs on the Mac.

| Type | Job |
| --- | --- |
| `BoardLink` | The CoreBluetooth transport. It attaches to the connection that iOS holds for the board's HID service. |
| `TCPBoardTransport` | The TCP transport to an emulated board. The simulator build of the app uses it, because a simulator has no Bluetooth (`docs/protocol.md` section 1, "Transport: TCP (simulator)"). |
| `BoardSession` | An actor over a transport. It sends one command at a time and maps every outcome to a reply or an error. |
| `BoardStatus` | The decoded `status` characteristic. |
| `BoardPoint` | A point in board units. It maps a point of an upright screen picture, in any orientation, to board units. |

## Use

```swift
import BoardKit

let key = "boardIdentifier"
let link = BoardLink(storedIdentifier: UserDefaults.standard.string(forKey: key).flatMap(UUID.init)) { id, _ in
    UserDefaults.standard.set(id.uuidString, forKey: key)
}
let board = BoardSession(transport: link)

do {
    let detail = try await board.send("tap 16384 16384")   // "" on a plain `ok`; throws only BoardError
} catch BoardError.outcomeUnknown {
    // Look at the screen before you act again.
} catch {
    // See "Errors".
}
```

- Create one `BoardLink` and one `BoardSession` when the app starts, and keep both for the life
  of the app. The link attaches as soon as Bluetooth is on, and again after every disconnect.
- The app needs `NSBluetoothAlwaysUsageDescription` in its Info.plist. iOS asks the user once.
- Store the identifier that `onAttach` reports. On the next launch, `BoardLink` uses it for a
  pending connect when the iPhone is not connected to the board yet.
- A command is the line without its id and without `\n`, as `AgentKit.PlanStep.command` holds
  it: at most `BoardSession.maxCommandBytes` (244) bytes. BoardKit adds the id.
- `abort()` is for a Stop button. It fails every queued `send` and the one in flight with
  `cancelled`, and makes the board release every button and key. A `send` from a task that is
  cancelled already writes nothing.
- A tap on a frame from the frame API: `BoardPoint(fractionX:fractionY:)` with the tap's fractions
  of the frame. Board units span the screen as it is shown, and the frame is always upright, so the
  same fractions fit portrait and landscape.
- `stateUpdates()` and `statusUpdates()` return a new stream on each call. Each stream starts
  with the current value, so any number of views can watch.

## Errors

Each error tells the caller what it knows about the command. Its `description` says the same
in words, for a log or a model; a `board` error reads as the board wrote it, e.g.
`typed 3 of 5: bad argument`.

| Error | What the caller knows |
| --- | --- |
| `invalidCommand` | Nothing was written. The command is empty, holds `\n` or `\r`, or is longer than 244 bytes. |
| `notConnected` | Nothing was written. The link was not ready when the command reached its turn. |
| `notRun(.busy)` | The board did not run it: its queue stayed full through 4 retries. |
| `notRun(.linkLost)` | The board did not run it: the link went down before the board took the whole line. |
| `notRun(.writeFailed(attCode:))` | The board did not run it: it refused a chunk of the line with this ATT error. |
| `board(reason, detail:)` | The board ran or refused it and said why. The reasons are the error table of the contract; `detail` holds the part before the reason, e.g. `typed 3 of 5`. |
| `outcomeUnknown(.noReply)` | The outcome is unknown: no reply came before the deadline, with the link up. The board may still run it. |
| `outcomeUnknown(.disconnected)` | The outcome is unknown: the link went down after the board took the line, and `result` could not tell. |
| `protocolError(reason)` | The outcome is unknown: the board answered `? err` while the command was in flight, so the byte stream is damaged. |
| `cancelled` | `abort()` or task cancellation. A queued command was not written. For the command in flight the outcome is unknown. |

BoardKit retries only `busy`. It never resends a gesture on its own: a doubled tap is worse
than a reported error.

### Known limits

- The board cannot interrupt a running gesture. `abort()` writes `reset`, and the board runs it
  after the current gesture ends.
- The deadline of a command assumes one sender. Commands that another host sends over USB at
  the same time delay the reply, and the session can report `outcomeUnknown(.noReply)`.
- The run-time budgets come from the firmware's timing and assume that each HID report leaves
  at once. A report that Bluetooth holds back for up to 1 s stretches a gesture past them.

## Hardware results

Measured with `ios/Probes/BoardProbe` on an iPhone 16 bonded to the board, firmware 0.3.0,
on 2026-12-08.

**Attach (step 1, raw CoreBluetooth).** An app can attach to the connection that iOS holds for
HID. `retrieveConnectedPeripherals(withServices:)` with the command service UUID returned
"HIDPhone Board"; the 0x180A query was not needed. The subscriptions to `reply` and `status`
worked on the bond that iOS made, with no prompt. `maximumWriteValueLength` was 62 for
`.withoutResponse` and 512 for `.withResponse`. `1 ping` got `1 ok`, 30 ms after the write.

| Check | Result |
| --- | --- |
| Attach from a cold launch | `ready` each time, through the command service query: 675 ms from launch without a stored identifier, then 425 ms and 283 ms. |
| `ping`, 20 times | 20 `ok` in each of 3 launches. Median 30.4, 30.9 and 29.8 ms; worst 90.7, 74.2 and 45.4 ms. |
| `info` | `ok fw=0.3.0 ptr=abs ready=1 buttons=0 bonds=2 pair=0 up=…`. The line is about 77 bytes, so it came in 2 notifications. |
| A 200-byte line: `result`, 182 spaces, `1` | `err unknown id` in 120–134 ms. The line went out in 4 writes. |
| Bluetooth off, then on (Control Centre) | The state went to `poweredOff`, and a `send` failed with `notConnected` in 4 ms. After Bluetooth came back, the link attached through the stored identifier and was `ready` 2.1 s later (10.6 s after it went down), with no relaunch. |
| "Tap centre" | `tap 16384 16384` returned `ok` in 192 ms, and the pointer tapped the centre. The board's mouse works while the app is attached. |

The 200-byte line holds the 189-byte command and an id of 9 or 10 digits, so it is 199 or 200 bytes.

## Tests

`swift test` in this directory. The tests drive `BoardSession` with a fake transport and a
manual clock, and drive `TCPBoardTransport` against a local TCP server.
