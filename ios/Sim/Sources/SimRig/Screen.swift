/// The simulator's screen as `axe displays` reports it: the size in points, as AXe's gestures take them, and the
/// pixels per point.
public struct Screen: Equatable, Sendable, Decodable {
    public var width: Double
    public var height: Double
    public var scale: Double

    public init(width: Double, height: Double, scale: Double) {
        self.width = width
        self.height = height
        self.scale = scale
    }

    /// The point of a board position: (0, 0) is the top-left corner, (32767, 32767) the bottom-right one.
    func point(_ p: UnitPoint) -> (x: Double, y: Double) {
        let units = Double(UnitPoint.maxUnit)
        return (Double(p.x) * width / units, Double(p.y) * height / units)
    }

    /// The `stream-video --scale` that gives frames whose long side is `maxEdge` pixels, as the phone's capture does.
    func streamScale(maxEdge: Int) -> Double {
        min(max(Double(maxEdge) / (max(width, height) * scale), 0.1), 1)
    }
}
