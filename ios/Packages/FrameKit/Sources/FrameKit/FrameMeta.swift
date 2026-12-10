import Foundation

/// The orientation ReplayKit reported for a frame (`RPVideoSampleOrientationKey`, folded to four values).
/// Served frames are always upright; this only reports what the capture said.
public enum FrameOrientation: String, Sendable, Codable, CaseIterable {
    case up, down, left, right
}

/// What the extension knows about a frame when it publishes it. The JPEG bytes come later, from the encoder closure.
public struct FrameMeta: Sendable, Equatable {
    /// Size of the upright image the encoder produces, in pixels.
    public var width: Int
    public var height: Int
    public var orientation: FrameOrientation
    /// Capture time on the store's clock. `nil` means the store stamps the publish time.
    public var capturedAt: ContinuousClock.Instant?

    public init(width: Int, height: Int, orientation: FrameOrientation = .up, capturedAt: ContinuousClock.Instant? = nil) {
        self.width = width
        self.height = height
        self.orientation = orientation
        self.capturedAt = capturedAt
    }
}

/// A JPEG encoded for one `seq`, cached by the store until the next frame is published.
struct EncodedFrame: Sendable {
    let seq: UInt64
    let width: Int
    let height: Int
    let orientation: FrameOrientation
    let capturedAt: ContinuousClock.Instant
    let jpeg: Data
}
