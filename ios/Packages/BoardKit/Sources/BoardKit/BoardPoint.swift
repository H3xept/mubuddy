/// A point in board units: 0 to 32767 across the screen as it shows now, in portrait or in
/// landscape, from its top-left corner (docs/protocol.md section 1, "Coordinates").
public struct BoardPoint: Equatable, Sendable {
    public static let maxUnit = 32767

    public var x: Int
    public var y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }

    /// The point at fractions `fractionX` and `fractionY` of an upright picture of the screen,
    /// such as a frame from the frame API, from the picture's top-left corner. A fraction
    /// outside 0...1 is clamped.
    public init(fractionX: Double, fractionY: Double) {
        func units(_ fraction: Double) -> Int {
            Int((min(max(fraction, 0), 1) * Double(Self.maxUnit)).rounded())
        }
        self.init(x: units(fractionX), y: units(fractionY))
    }
}
