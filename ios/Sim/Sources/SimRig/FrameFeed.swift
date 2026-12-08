import Foundation
import FrameKit
import ImageIO

/// Feeds the simulator's screen into a `FrameStore`. `axe stream-video --format raw` writes a JPEG per capture and
/// repeats the same bytes while the screen is still; the feed publishes only a JPEG that differs from the one before,
/// as ReplayKit sends a frame only when the screen changes.
public final class FrameFeed: Sendable {
    private let axe: URL
    private let udid: String
    private let screen: Screen
    private let store: FrameStore
    private let lock = NSLock()
    /// The running `stream-video`; guarded by `lock`.
    private nonisolated(unsafe) var stream: ChildProcess?

    public init(axe: URL, udid: String, screen: Screen, store: FrameStore) {
        self.axe = axe
        self.udid = udid
        self.screen = screen
        self.store = store
    }

    /// Starts the stream, or restarts it, with the config's frame rate, long side and JPEG quality: the settings
    /// that the app sends with `POST /config` and that the phone's capture applies.
    public func start(_ config: FrameConfig) throws {
        try lock.withLock {
            stream?.stop()
            let child = try ChildProcess.launch(axe, [
                "stream-video", "--udid", udid, "--format", "raw",
                "--fps", "\(max(Int(config.fpsCap.rounded()), 1))",
                "--quality", "\(Int((config.quality * 100).rounded()))",
                "--scale", String(format: "%.3f", screen.streamScale(maxEdge: config.maxEdge)),
            ], input: false, errors: false)
            stream = child
            Thread.detachNewThread { self.publish(from: child.output) }
        }
    }

    /// Reads `stream-video` frames, a 4-byte big-endian length and then a JPEG, until the stream ends.
    private func publish(from output: FileHandle) {
        var last = Data()
        while let header = Self.read(output, 4) {
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard let jpeg = Self.read(output, length) else { return }
            guard jpeg != last, let (width, height) = Self.pixelSize(jpeg) else { continue }
            last = jpeg
            store.publish(FrameMeta(width: width, height: height)) { jpeg }
        }
    }

    private static func read(_ handle: FileHandle, _ count: Int) -> Data? {
        var data = Data()
        while data.count < count {
            guard let chunk = try? handle.read(upToCount: count - data.count), !chunk.isEmpty else { return nil }
            data.append(chunk)
        }
        return data
    }

    private static func pixelSize(_ jpeg: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }
}

extension FrameServer {
    /// The token of the rig's frame API; the simulator build of the app uses the same fixed string.
    public static let simulatorToken = "simulator"

    /// The real frame server on 127.0.0.1, fed with the screen of simulator `udid`, as the broadcast extension feeds
    /// it on the phone. `port` 0 picks a free port: read it from `port`. A `POST /config` restarts the capture with
    /// the new settings; when that fails the rig stops, as it cannot serve frames.
    public static func simulator(axe: URL, udid: String, screen: Screen, port: UInt16) async throws -> FrameServer {
        let store = FrameStore()
        let feed = FrameFeed(axe: axe, udid: udid, screen: screen, store: store)
        let server = FrameServer(store: store, options: .init(port: port, auth: .token(simulatorToken), lanAddress: { nil })) { config in
            do {
                try feed.start(config)
            } catch {
                log("cannot restart the frame stream: \(error)")
                AXe.stopAll()
                exit(1)
            }
        }
        try feed.start(server.config)
        try await server.start()
        return server
    }
}
