import AgentKit
import UIKit

/// Opens an app by its URL instead of a search in Spotlight. This works only while HIDPhone is in front: iOS
/// refuses `open` from an app in the background, so every later `open_app` of a run goes through Spotlight.
///
/// Measured on the iPhone 17e simulator (iOS 27.2), over 70 calls: iOS answered true 20 to 354 ms after the call for
/// an installed app, before that app showed, and false within 36 ms for a missing one, with nothing on the screen.
/// It asked no question before it opened an app. A call from the background answered false. A call from an app
/// that was inactive under a system alert opened the other app under that alert, so only an active app calls.
/// Not measured on a phone, where iOS may ask before the first open: such a question ends as `.unresolved`.
struct SchemeLauncher: AppLauncher {
    /// How long iOS has for its answer. After that the app may still open, so the answer is `.unresolved`.
    static let answerWait = Duration.seconds(2)

    func ownAppInFront() async -> Bool {
        await MainActor.run { UIApplication.shared.applicationState == .active }
    }

    func launch(_ name: String) async -> AppLaunch {
        guard let url = AppSchemes.url(for: name) else { return .refused }
        return await open(url)
    }

    @MainActor
    private func open(_ url: URL) async -> AppLaunch {
        // Stop can arrive before this line. After `open` the app is on its way, and nothing takes that back.
        guard UIApplication.shared.applicationState == .active, !Task.isCancelled else { return .refused }
        let answer = Answer()
        return await withCheckedContinuation { continuation in
            answer.continuation = continuation
            UIApplication.shared.open(url, options: [:]) { opened in answer.give(opened ? .opened : .refused) }
            Task { @MainActor in
                try? await Task.sleep(for: Self.answerWait)
                answer.give(.unresolved)
            }
        }
    }
}

/// The first of iOS's answer and the deadline resumes the continuation; the other one finds it gone.
@MainActor
private final class Answer {
    var continuation: CheckedContinuation<AppLaunch, Never>?

    func give(_ launch: AppLaunch) {
        continuation?.resume(returning: launch)
        continuation = nil
    }
}
