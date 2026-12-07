import Foundation
import notify

/// The Darwin notifications the broadcast extension posts and the app observes.
/// They cross the process boundary without an App Group and carry no payload.
public enum BroadcastSignal: String, Sendable {
    /// The frame server accepts connections.
    case started = "com.leonardocascianelli.hidphone.broadcast.started"
    /// The broadcast ended and the frame server is closed.
    case finished = "com.leonardocascianelli.hidphone.broadcast.finished"

    public func post() {
        notify_post(rawValue)
    }

    /// Calls `handler` on the main actor each time a process posts the signal, for the rest of this process's life.
    /// iOS delivers a signal posted while this process was suspended when the process resumes.
    public func observe(_ handler: @escaping @MainActor @Sendable () -> Void) {
        var token: Int32 = 0
        notify_register_dispatch(rawValue, &token, .main) { _ in
            MainActor.assumeIsolated(handler)
        }
    }
}
