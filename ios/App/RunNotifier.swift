import AgentKit
import UIKit
import UserNotifications

/// Tells the user about the run while HIDPhone is not in front, as on the phone once the agent leaves the app: a
/// question, whose reply field answers it, and the end of the run. In front the Agent tab shows both, so nothing is
/// posted then.
@MainActor
final class RunNotifier: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    /// Gets the reply to the open question.
    var onAnswer: (String) -> Void = { _ in }

    private let center = UNUserNotificationCenter.current()
    /// The identifier of the open question's notification. A reply to another one is stale and goes nowhere.
    private var question: String?

    private static let questionCategory = "question"

    /// Call it before the app finishes launching: a reply can launch the app in the background, and only the delegate
    /// set by then gets it.
    override init() {
        super.init()
        center.delegate = self
        let answer = UNTextInputNotificationAction(
            identifier: "answer", title: "Answer", textInputButtonTitle: "Send", textInputPlaceholder: "Your answer")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.questionCategory, actions: [answer], intentIdentifiers: [])
        ])
    }

    /// Asks for the permission. iOS shows its alert only the first time and returns at once after that.
    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    func ask(_ question: String) {
        guard isAway else { return }
        let id = UUID().uuidString
        self.question = id
        let content = UNMutableNotificationContent()
        content.title = "The agent asks"
        content.body = question
        content.categoryIdentifier = Self.questionCategory
        content.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Removes the question's notification: it was answered, or its run ended.
    func clearQuestion() {
        guard let question else { return }
        self.question = nil
        center.removeDeliveredNotifications(withIdentifiers: [question])
    }

    /// Returns once iOS has the notification, so that the app may be suspended after it.
    func ended(_ end: RunEnd) async {
        clearQuestion()
        guard isAway else { return }
        let content = UNMutableNotificationContent()
        switch end {
        case let .done(summary):
            content.title = "Done"
            content.body = summary
        case let .stopped(reason):
            content.title = "Stopped"
            content.body = reason.text
        }
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "end", content: content, trigger: nil))
    }

    private var isAway: Bool {
        UIApplication.shared.applicationState != .active
    }

    // iOS calls the delegate on the main thread, which `@preconcurrency` checks. The completion-handler forms answer
    // there: UIKit aborts when the async forms complete on another thread, as a reply did on the simulator.

    /// iOS asks here when the app is still in front as the notification arrives, as when it was posted while the user
    /// leaves the app. It shows the notification unless the app is active again.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(isAway ? [.banner, .list, .sound] : [])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let reply = response as? UNTextInputNotificationResponse {
            answer(reply.userText.trimmingCharacters(in: .whitespacesAndNewlines), to: reply.notification.request.identifier)
        }
        completionHandler()
    }

    private func answer(_ text: String, to id: String) {
        guard id == question, !text.isEmpty else { return }
        onAnswer(text)
    }
}
