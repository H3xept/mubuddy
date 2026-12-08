import Foundation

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
/// The app's adapter reads frames from the frame server and sends commands through the board.
public protocol Phone: Sendable {
    /// The newest frame of the screen. Throws `PhoneError` when there is none.
    func screenshot() async throws -> Screenshot
    /// Carries out one action, then waits until the screen is quiet. The loop never passes `.done` or `.askUser`.
    /// Throws `PhoneError` when no later action can work either.
    func perform(_ action: AgentAction) async throws -> ActionResult
}
