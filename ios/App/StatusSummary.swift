import BoardKit
import FrameKit
import SwiftUI

/// The state of the broadcast or of the board in words: a short title with its colour, and one line that gives the
/// facts of a good state or the remedy of a bad one.
struct StatusSummary {
    let title: String
    let color: Color
    let detail: String
}

extension StatusSummary {
    /// Live, Paused, Stopped or No access, with the rate, the size and the age of the latest frame.
    init(_ phase: CaptureModel.Phase) {
        switch phase {
        case .stopped:
            self.init(title: "Stopped", color: .gray, detail: Hint.startFrames)
        case .failed(let reason):
            self.init(title: "No access", color: .red, detail: reason)
        case .running(let status) where status.seq == 0:
            self.init(title: "Paused", color: .orange, detail: "The broadcast runs and has no frame yet.")
        case .running(let status):
            // `live` is false while iOS pauses the broadcast. The last frame stays and ages.
            let age = status.ageMs < 1000 ? "\(status.ageMs) ms" : "\(status.ageMs / 1000) s"
            self.init(
                title: status.live ? "Live" : "Paused",
                color: status.live ? .green : .orange,
                detail: "\(status.fpsIn.formatted()) fps · \(status.width)×\(status.height) · \(age) old"
            )
        }
    }

    /// The link state, and on a ready link whether the phone takes the board's reports.
    @MainActor init(_ board: BoardModel) {
        let pairAgain = "Forget the board in Settings › Bluetooth, then pair it again in Settings › Accessibility › Touch › AssistiveTouch › Devices"
        switch board.link {
        case .ready:
            guard let status = board.status else {
                self.init(title: "Connected", color: .gray, detail: "Waiting for the board's status.")
                return
            }
            self.init(
                title: status.hidReady ? "Ready" : "Not ready",
                color: status.hidReady ? .green : .orange,
                detail: status.hidReady ? "The phone takes the board's taps and keys." : Hint.readyBoard
            )
        case .searching:
            self.init(title: "Searching", color: .gray, detail: "The iPhone is not connected to the board. \(Hint.connectBoard)")
        case .connecting:
            self.init(title: "Connecting", color: .gray, detail: "The app attaches to the board's command service.")
        case .poweredOff:
            self.init(title: "Bluetooth off", color: .red, detail: "Turn on Bluetooth.")
        case .unauthorized:
            self.init(title: "No Bluetooth access", color: .red, detail: "Allow Bluetooth for HIDPhone in Settings › Privacy & Security › Bluetooth.")
        case .unsupported:
            self.init(title: "No Bluetooth", color: .red, detail: "This device has no Bluetooth LE.")
        case .resetting:
            self.init(title: "Bluetooth restarts", color: .orange, detail: "The link comes back when Bluetooth is on again.")
        case .unavailable(.gattOutOfDate):
            self.init(title: "Pair again", color: .red, detail: "The board's services changed. \(pairAgain).")
        case .unavailable(.subscribeRefused):
            self.init(title: "Pair again", color: .red, detail: "The board refused a subscription. \(pairAgain).")
        }
    }
}

/// The title of a status in its colour, as a capsule.
struct StatusBadge: View {
    let status: StatusSummary

    var body: some View {
        Text(status.title)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(status.color)
            .background(status.color.opacity(0.15), in: .capsule)
    }
}

/// What a status is about, its badge, and its detail below them.
struct StatusRow: View {
    let name: String
    let systemImage: String
    let status: StatusSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(name, systemImage: systemImage).font(.headline)
                Spacer()
                StatusBadge(status: status)
            }
            Text(status.detail).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
