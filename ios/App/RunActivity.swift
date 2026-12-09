import ActivityKit
import AgentKit
import UIKit

/// Shows the run's `RunStatus` in the Dynamic Island and on the Lock Screen through a Live Activity, so that the user
/// sees what the agent does while another app is in front. iOS lets only an app in front start one, so Run starts it.
///
/// A status that needs the user (a question, the end) also alerts while HIDPhone is not in front: the island expands
/// and the alert sound plays. While the broadcast runs, iOS silences notification banners by default (Settings ›
/// Notifications › Screen Sharing), so the island is the one sign of the run that the user surely gets.
@MainActor
final class RunActivity {
    /// The `Activity.id` of the current run's activity. `Activity` is not Sendable, so each update finds it again by
    /// this ID where the update runs.
    private var id: String?
    /// The update in flight. Each update waits for the one before, so that they reach iOS in order.
    private var queue: Task<Void, Never>?

    /// The most a goal holds in the activity. ActivityKit refuses large attributes, and the island shows one line.
    private static let goalLimit = 120

    /// Starts the activity of a new run, after it ends any that is left. Does nothing when the user turned Live
    /// Activities off for HIDPhone.
    func start(goal: String) {
        dismiss()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let goal = goal.count > Self.goalLimit ? goal.prefix(Self.goalLimit - 1) + "…" : goal
        id = try? Activity.request(
            attributes: RunActivityAttributes(goal: goal, started: .now),
            content: ActivityContent(state: .started, staleDate: nil)
        ).id
    }

    func show(_ status: RunStatus) {
        guard let id else { return }
        let alert = status.needsUser && isAway
            ? AlertConfiguration(
                title: LocalizedStringResource(stringLiteral: status.title),
                body: LocalizedStringResource(stringLiteral: status.detail), sound: .default)
            : nil
        enqueue {
            for activity in Self.activities([id]) {
                await activity.update(ActivityContent(state: status, staleDate: nil), alertConfiguration: alert)
            }
        }
    }

    /// Shows the end of the run, and returns once iOS has it, so that the app may be suspended after it. Away from
    /// HIDPhone the activity stays with the end until the user opens the app; in front the Agent tab shows the end, so
    /// the activity goes at once.
    func finish(_ status: RunStatus) async {
        if isAway {
            show(status)
        } else if let id {
            self.id = nil
            enqueue {
                for activity in Self.activities([id]) {
                    await activity.end(ActivityContent(state: status, staleDate: nil), dismissalPolicy: .immediate)
                }
            }
        }
        await queue?.value
    }

    /// Ends the activity of the last run, and any that an earlier launch of the app left behind.
    func dismiss() {
        id = nil
        let all = Set(Activity<RunActivityAttributes>.activities.map(\.id))
        guard !all.isEmpty else { return }
        enqueue {
            for activity in Self.activities(all) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private nonisolated static func activities(_ ids: Set<String>) -> [Activity<RunActivityAttributes>] {
        Activity<RunActivityAttributes>.activities.filter { ids.contains($0.id) }
    }

    private func enqueue(_ update: @escaping @Sendable () async -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            await update()
        }
    }

    private var isAway: Bool {
        UIApplication.shared.applicationState != .active
    }
}
