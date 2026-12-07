import FrameKit
import ReplayKit

/// The broadcast upload extension: runs the frame server for as long as the broadcast lasts,
/// and gives it a scaled, upright copy of each kept frame.
///
/// `@unchecked Sendable`: every stored property is an immutable reference. `pipeline` is the one object that is
/// not thread-safe, and only `processSampleBuffer` uses it; ReplayKit calls that method on one serial queue.
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    private let store: FrameStore
    /// The server with the token the app shares through the keychain, or why the keychain did not give it.
    private let server: Result<FrameServer, any Error>
    private let pipeline = CapturePipeline()
    private let encoder = JPEGEncoder()

    override init() {
        let store = FrameStore()
        self.store = store
        server = Result { FrameServer(store: store, options: .init(auth: .token(try SharedToken.loadOrCreate()))) }
        super.init()
    }

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        Task {
            do {
                try await server.get().start()
                BroadcastSignal.started.post()
            } catch {
                // iOS shows this text in an alert and ends the broadcast.
                finishBroadcastWithError(NSError(domain: "HIDPhone", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "The frame server did not start: \(error)",
                ]))
            }
        }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, let source = sampleBuffer.imageBuffer, let config = try? server.get().config else { return }
        let reported = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber
        let orientation = FrameOrientation(replayKitValue: reported?.uint32Value ?? 1)
        guard let frame = pipeline.process(source, orientation: orientation, config: config) else { return }
        // Runs only when a client asks for this frame. The closure keeps the pooled buffer alive until the next frame replaces it.
        store.publish(frame.meta) { [encoder] in
            try encoder.encode(frame.pixels, quality: config.quality)
        }
    }

    override func broadcastPaused() {
        store.setLive(false)
    }

    override func broadcastResumed() {
        store.setLive(true)
    }

    override func broadcastFinished() {
        store.setLive(false)
        try? server.get().stop()
        BroadcastSignal.finished.post()
    }
}
