/// The `/status` body (`docs/protocol.md` section 2). The server encodes it and `FrameClient` decodes it.
public struct FrameStatus: Sendable, Equatable, Codable {
    public var live: Bool
    public var seq: UInt64
    public var ageMs: Int
    public var width: Int
    public var height: Int
    public var orientation: FrameOrientation
    public var fpsIn: Double
    public var fpsOut: Double
    public var clients: Int
    public var lan: Bool
}
