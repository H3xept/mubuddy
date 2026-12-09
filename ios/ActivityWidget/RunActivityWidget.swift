import ActivityKit
import AgentKit
import SwiftUI
import WidgetKit

@main
struct HIDPhoneWidgets: WidgetBundle {
    var body: some Widget {
        RunActivityWidget()
    }
}

/// The agent run in the Dynamic Island and on the Lock Screen. The symbol carries the state at a glance: sparkles
/// while the agent thinks, `!` for trouble, `?` for a question, a check mark at Done. A tap opens HIDPhone.
struct RunActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            LockScreenView(status: context.state, attributes: context.attributes)
        } dynamicIsland: { context in
            let status = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(status.title).lineLimit(1)
                    } icon: {
                        StatusMark(kind: status.kind)
                    }
                    .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Progress(status: status, started: context.attributes.started)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Details(status: status, goal: context.attributes.goal)
                }
            } compactLeading: {
                StatusMark(kind: status.kind)
            } compactTrailing: {
                Text(status.compactText)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(status.kind.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } minimal: {
                StatusMark(kind: status.kind)
            }
            .keylineTint(status.kind.color)
        }
    }
}

private struct LockScreenView: View {
    let status: RunStatus
    let attributes: RunActivityAttributes

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusMark(kind: status.kind).font(.title)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(status.title).font(.headline)
                    Spacer(minLength: 8)
                    Progress(status: status, started: attributes.started)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Details(status: status, goal: attributes.goal)
            }
        }
        .padding()
    }
}

/// The detail of the status on up to 2 lines, then the goal.
private struct Details: View {
    let status: RunStatus
    let goal: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !status.detail.isEmpty {
                Text(status.detail).font(.subheadline).lineLimit(2)
            }
            Text(goal).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// While the run goes on, the step and the time since Run; after the end, the steps it took.
private struct Progress: View {
    let status: RunStatus
    let started: Date

    var body: some View {
        Group {
            if status.kind.isRunning {
                Text("Step \(status.step) · \(Text(started, style: .timer))")
            } else {
                Text(status.step == 1 ? "1 step" : "\(status.step) steps")
            }
        }
        // A timer text takes all the width it gets, so its digits would sit at the left of the space.
        .multilineTextAlignment(.trailing)
    }
}

private struct StatusMark: View {
    let kind: RunStatus.Kind

    var body: some View {
        Image(systemName: kind.symbol).foregroundStyle(kind.color)
    }
}

private extension RunStatus {
    /// The text beside the symbol in the compact island: the step while the run goes on, else a word.
    var compactText: String {
        switch kind {
        case .thinking, .trouble: "Step \(step)"
        case .asking: "Answer"
        case .stopping, .done, .failed, .stopped: title
        }
    }
}

private extension RunStatus.Kind {
    var symbol: String {
        switch self {
        case .thinking: "sparkles"
        case .trouble: "exclamationmark.circle.fill"
        case .asking: "questionmark.circle.fill"
        case .stopping, .stopped: "stop.circle.fill"
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .thinking: .cyan
        case .trouble: .yellow
        case .asking: .orange
        case .stopping, .stopped: .gray
        case .done: .green
        case .failed: .red
        }
    }

    /// True until the run ends.
    var isRunning: Bool {
        switch self {
        case .thinking, .trouble, .asking, .stopping: true
        case .done, .failed, .stopped: false
        }
    }
}
