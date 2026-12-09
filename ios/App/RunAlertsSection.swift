import ActivityKit
import SwiftUI
import UserNotifications

/// Whether the user can learn about a run from outside the app: the Live Activity in the Dynamic Island, and the
/// notifications for a question and the end. The broadcast that the agent needs counts as screen sharing, and by
/// default iOS shows no notification banner while it runs, so the footer names the switch that allows them.
struct RunAlertsSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var notifications: UNAuthorizationStatus?
    @State private var liveActivities: Bool?

    var body: some View {
        Section {
            LabeledContent("Live Activity") {
                state(liveActivities.map { $0 ? "On" : "Off" }, good: liveActivities ?? true)
            }
            LabeledContent("Notifications") {
                state(notificationText, good: notifications != .denied)
            }
            Button("Open Notification Settings", systemImage: "bell.badge") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
        } header: {
            Text("Run alerts")
        } footer: {
            Text("The Dynamic Island shows what the agent does. While the broadcast runs, iOS hides notification banners unless Settings › Notifications › Screen Sharing allows them.")
        }
        // The user may change either switch in the Settings app and come back.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            liveActivities = ActivityAuthorizationInfo().areActivitiesEnabled
        }
    }

    private var notificationText: String? {
        switch notifications {
        case nil: nil
        case .notDetermined: "Asked at the first run"
        case .denied: "Off"
        default: "On"
        }
    }

    private func state(_ text: String?, good: Bool) -> some View {
        Text(text ?? "…").foregroundStyle(good ? Color.secondary : .orange)
    }
}
