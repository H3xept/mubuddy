# FrameKit

The frame HTTP server that the broadcast upload extension embeds, and the client the app uses. It implements the frame
API in `docs/protocol.md` section 2: `/status`, `/frame.jpg` (plain and long poll), `/stream` (MJPEG),
`POST /config` and `POST /claim`, on `127.0.0.1:8765` and, while `lan` is on, on the LAN address (Wi-Fi, otherwise
the Personal Hotspot bridge). It also holds the capture decisions that need no device: `CaptureThrottle`,
`CaptureSize`, and `FrameOrientation`.

Foundation and Network.framework only. iOS 17, macOS 14, Swift 6 language mode.

## Wiring it into the extension

`ios/BroadcastExtension/SampleHandler.swift` is the wiring, in 60 lines. The order of its calls:

1. `init` creates one `FrameStore` and one `FrameServer` with `.token(try SharedToken.loadOrCreate())`. The app reads
   the same keychain item, so both sides hold the same token. `FrameAuth.claim` is the fallback for a team without
   Keychain Sharing; this project does not use it.
2. `broadcastStarted` awaits `server.start()` and posts `BroadcastSignal.started`.
3. `processSampleBuffer` reads `server.config` for each frame, so a `POST /config` applies from the next frame. It
   calls `store.publish(meta) { encode }`. The closure runs only when a client asks for that frame, at most once.
4. `broadcastFinished` calls `server.stop()` and posts `BroadcastSignal.finished`. iOS also calls it at a phone lock.

The encoder closure is `@Sendable`, and `CVPixelBuffer` is not `Sendable` in Swift 6, so the extension wraps the
buffer in a small `@unchecked Sendable` box. This is safe because the store runs encoders only on one serial queue,
never at the same time.

## The client

`FrameClient(token:)` calls the server on `127.0.0.1`: `status()`, `configure(_:)`, `frame()` and `stream(fps:)`.
A call throws `URLError` when no server listens, which means that no broadcast runs, and `FrameAPIError` when the
server rejects the request. `stream(fps:)` yields one JPEG per frame and keeps only the newest one for a slow reader.
URLSession holds a multipart part shorter than 512 bytes until more bytes arrive (observed on macOS); a real JPEG is
longer, so each frame arrives at once.

## Behaviour worth knowing

- The store keeps one frame. `publish` drops the previous encoder closure (and the pixel buffer it holds) and
  the previous cached JPEG. Nothing is encoded until a client asks; then the latest frame is encoded once and the
  bytes are reused for every client until the next `publish`.
- `FrameMeta.capturedAt` defaults to the publish time. `ageMs` and `X-Frame-Age-Ms` are measured from it.
- `/stream` waits for each write to finish before it picks the next frame, so a slow client gets the newest
  frame and skips the ones in between.
- `clients` in `/status` counts open `/stream` connections plus long polls that are waiting.
- `lan: true` binds a second listener to `LANAddress.ipv4()` on the same port: the Wi-Fi (`en0`) address, or
  the Personal Hotspot bridge (`bridge100`) address when Wi-Fi has none. It never binds a cellular, VPN, loopback
  or wildcard address. With neither address, `POST /config` answers `400` with
  `{"error": "lan: no Wi-Fi or hotspot address"}`. Turning `lan` off also closes the connections that came in
  over the LAN listener.
- `SharedToken.loadOrCreate()` reads the token from one generic-password keychain item, or creates it. The item
  names no access group, so it lands in the first group of the `keychain-access-groups` entitlement, which the app
  and the extension both list first.
- `stop()` closes both listeners and cancels every connection; waiting long polls and streams end at once.
- A client that has not sent a complete request within 10 s is disconnected.

## Tests

```sh
cd ios/Packages/FrameKit
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

The Command Line Tools alone lack the Swift Testing module, hence `DEVELOPER_DIR`. Most tests drive the parser,
router and store without sockets; `EndToEndTests` start the real listener on `127.0.0.1` with port 0.
