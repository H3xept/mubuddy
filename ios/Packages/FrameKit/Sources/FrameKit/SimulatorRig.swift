/// The values that the simulator build of the app and the simulator rig `simphone` (docs/simulator.md) share. They
/// sit in FrameKit, which both sides link; the rig does not link BoardKit. The frame API keeps its own port,
/// `FrameServer.defaultPort`, as on the phone.
public enum SimulatorRig {
    /// The fixed token of the rig's frame API. A simulator has no broadcast extension to share a keychain token with.
    public static let token = "simulator"
    /// The TCP port of the rig's emulated board on 127.0.0.1. A simulator has no Bluetooth.
    public static let boardPort: UInt16 = 8766
}
