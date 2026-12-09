import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One frame of the phone's screen, as a model sees it.
public struct Screenshot: Equatable, Sendable {
    public var jpeg: Data
    /// Pixels.
    public var width: Int
    public var height: Int

    public init(jpeg: Data, width: Int, height: Int) {
        self.jpeg = jpeg
        self.width = width
        self.height = height
    }

    /// A copy whose long side is at most `maxSide` px, re-encoded as JPEG at `quality` (0...1). Never enlarges.
    /// A screenshot that already fits comes back as it is: re-encoding it would only lose detail.
    /// Throws `PhoneError` when `jpeg` is not an image.
    public func fitted(maxSide: Int, quality: Double) throws -> Screenshot {
        guard max(width, height) > maxSide else { return self }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { throw PhoneError("the screenshot is not an image") }
        return try Screenshot(encoding: image, quality: quality)
    }

    /// Encodes `image` as JPEG at `quality` (0...1).
    init(encoding image: CGImage, quality: Double) throws {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw PhoneError("cannot encode the screenshot as JPEG") }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PhoneError("cannot encode the screenshot as JPEG") }
        self.init(jpeg: data as Data, width: image.width, height: image.height)
    }
}

/// How one action ended on the phone.
public enum ActionResult: Equatable, Sendable {
    /// Every command ran.
    case ok
    /// Every command ran, and the screen stayed as it was.
    case unchanged
    /// The phone refused a command or did not run it.
    case failed(String)
    /// A command may have run. The next screenshot shows what happened.
    case unknown(String)

    /// The result as the history shows it to the model.
    public var text: String {
        switch self {
        case .ok: "ok"
        case .unchanged: "ok, but the screen did not change"
        case .failed(let reason): "failed: \(reason)"
        case .unknown(let reason): "unknown: \(reason)"
        }
    }
}

/// Why a `Phone` cannot go on: no frames (the broadcast ended, the phone locked), or no board to send commands through.
public struct PhoneError: Error, Equatable, Sendable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// The phone as the agent loop uses it: it can be looked at and acted on.
/// `FramePhone` reads frames from a frame server and runs the steps of an action through an executor, the app's or
/// the simulator rig's.
public protocol Phone: Sendable {
    /// The newest frame of the screen. Throws `PhoneError` when there is none.
    func screenshot() async throws -> Screenshot
    /// Carries out one action, then waits until the screen is quiet. The loop never passes `.done` or `.askUser`.
    /// Throws `PhoneError` when no later action can work either.
    func perform(_ action: AgentAction) async throws -> ActionResult
}
