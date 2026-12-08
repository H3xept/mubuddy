import BoardKit
import FrameKit
import SwiftUI

/// A coloured title with one line of detail below it.
struct StatusPill: View {
    let title: String
    let color: Color
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .foregroundStyle(color)
                .background(color.opacity(0.2), in: Capsule())
            Text(detail).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

extension StatusPill {
    /// Live, Paused, Stopped or No access, with the rate, the size and the age of the latest frame.
    init(_ phase: CaptureModel.Phase) {
        switch phase {
        case .stopped:
            self.init(title: "Stopped", color: .gray, detail: "Tap the round button, then Start Broadcast. A phone lock ends the broadcast.")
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

    /// The link state, and on a ready link the board's status and firmware.
    init(_ board: BoardModel) {
        let pairAgain = "Forget the board in Settings › Bluetooth, then pair it again in Settings › Accessibility › Touch › AssistiveTouch › Devices"
        switch board.link {
        case .ready:
            guard let status = board.status else {
                self.init(title: "Connected", color: .gray, detail: "Waiting for the board's status.")
                return
            }
            let detail = [
                status.hidReady ? "HID ready" : "HID not ready: turn on AssistiveTouch",
                status.bonds == 1 ? "1 bond" : "\(status.bonds) bonds",
                status.pairingOpen ? "pairing window open" : "pairing window closed",
                status.buttonHeld ? "button held" : "no button held",
                "firmware \(board.firmware ?? "not read")",
            ]
            self.init(
                title: status.hidReady ? "Ready" : "Not ready",
                color: status.hidReady ? .green : .orange,
                detail: detail.joined(separator: " · ")
            )
        case .searching:
            self.init(title: "Searching", color: .gray, detail: "The iPhone is not connected to the board. Pair it in Settings › Accessibility › Touch › AssistiveTouch › Devices.")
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
