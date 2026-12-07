import FrameKit
import ReplayKit

/// The broadcast upload extension: runs the frame server for as long as the broadcast lasts.
///
/// `@unchecked Sendable`: every stored property is an immutable reference to a `Sendable` object.
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    private let store: FrameStore
    /// The server with the token the app shares through the keychain, or why the keychain did not give it.
    private let server: Result<FrameServer, any Error>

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
        guard sampleBufferType == .video, let pixels = sampleBuffer.imageBuffer else { return }
        store.publish(FrameMeta(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))) {
            throw CocoaError(.featureUnsupported)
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
