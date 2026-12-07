# FrameKit

The frame HTTP server that the broadcast upload extension embeds. It implements the frame API in
`docs/protocol.md` section 2: `/status`, `/frame.jpg` (plain and long poll), `/stream` (MJPEG),
`POST /config` and `POST /claim`, on `127.0.0.1:8765` and, while `lan` is on, on the LAN address (Wi-Fi, otherwise
the Personal Hotspot bridge).

Foundation and Network.framework only. iOS 17, macOS 14, Swift 6 language mode.

## Wiring it into the extension

```swift
import FrameKit
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
    let store = FrameStore()
    var server: FrameServer?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        // The app and the extension read the same token from one keychain item. Without Keychain Sharing,
        // .claim is the fallback: the first POST /claim within 10 s gets a fresh token.
        let token: String
        do {
            token = try SharedToken.loadOrCreate()
        } catch {
            return finishBroadcastWithError(error)
        }
        let server = FrameServer(store: store, options: .init(auth: .token(token))) { config in
            // Runs on a background thread after a POST /config changed something.
            // fpsCap, maxEdge and quality are for the capture pipeline; FrameKit handles lan itself.
        }
        self.server = server
        Task { try await server.start() }
    }

    override func processSampleBuffer(_ buffer: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video else { return }
        let config = server?.config ?? FrameConfig()
        // Throttle to config.fpsCap, scale to config.maxEdge, rotate upright into a pooled buffer...
        let pixels: CVPixelBuffer = scaledUprightCopy(of: buffer, maxEdge: config.maxEdge)
        store.publish(FrameMeta(width: CVPixelBufferGetWidth(pixels),
                                height: CVPixelBufferGetHeight(pixels),
                                orientation: .up /* from RPVideoSampleOrientationKey */)) {
            // Runs only when a client asks for this frame, at most once per frame.
            try jpegEncoder.encode(pixels, quality: config.quality)
        }
    }

    override func broadcastPaused() { store.setLive(false) }
    override func broadcastResumed() { store.setLive(true) }

    override func broadcastFinished() {
        store.setLive(false)
        server?.stop()
    }
}
```

`scaledUprightCopy` and `jpegEncoder` stand for the extension's own code. The encoder closure is
`@Sendable`, and `CVPixelBuffer` is not `Sendable` in Swift 6, so the real code wraps the buffer in a small
`@unchecked Sendable` box. This is safe because the store runs encoders only on one serial queue, never at the same time.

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
