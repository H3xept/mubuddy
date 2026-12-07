/// A frame size in pixels.
public struct CaptureSize: Sendable, Equatable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// The size after scaling so that the long side is at most `maxEdge`. Keeps the aspect ratio and never enlarges.
    /// Both sides come out even, because 4:2:0 video has one chroma sample per 2×2 pixels.
    public func scaled(maxEdge: Int) -> CaptureSize {
        let long = max(width, height)
        let short = min(width, height)
        let newLong = min(long, maxEdge) & ~1
        let newShort = max(2, ((short * newLong + long / 2) / long) & ~1)
        return width >= height ? CaptureSize(width: newLong, height: newShort) : CaptureSize(width: newShort, height: newLong)
    }

    /// The size after `quarterTurns` rotations by 90°: an odd count swaps the sides.
    public func rotated(quarterTurns: Int) -> CaptureSize {
        quarterTurns.isMultiple(of: 2) ? self : CaptureSize(width: height, height: width)
    }
}

extension FrameOrientation {
    /// Maps the value of `RPVideoSampleOrientationKey`, a `CGImagePropertyOrientation` raw value from 1 to 8.
    /// A mirrored value maps to its unmirrored orientation; ReplayKit does not mirror the screen. An unknown value maps to `.up`.
    public init(replayKitValue: UInt32) {
        switch replayKitValue {
        case 3, 4: self = .down
        case 5, 8: self = .left
        case 6, 7: self = .right
        default: self = .up
        }
    }

    /// How many clockwise 90° rotations make a frame with this orientation upright.
    /// Observed on an iPhone 16 with iOS 27.2: ReplayKit reports `.right` when the top of the phone points left.
    /// The buffer keeps its portrait shape, with the top edge of the phone in its first row, so three clockwise turns bring that row to the left.
    /// The EXIF meaning of `.right` asks for the opposite turn, and that turn gave an upside-down picture.
    public var clockwiseQuarterTurnsToUpright: Int {
        switch self {
        case .up: 0
        case .left: 1
        case .down: 2
        case .right: 3
        }
    }
}
