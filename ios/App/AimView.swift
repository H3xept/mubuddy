import BoardKit
import FrameKit
import SwiftUI

/// The debug screen of the closed loop: a tap on the preview makes the board tap the same point of the screen.
/// It draws the aim as a red cross and the board's touch as a green ring, and lists their distance in points.
struct AimView: View {
    @Environment(BoardModel.self) private var board
    @Environment(CaptureModel.self) private var capture
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// A 5 s long press instead of a tap, to try Stop during a gesture.
    @State private var hold = false
    /// The whole screen in points, in the current orientation.
    @State private var screen = CGSize.zero
    /// The latest shot first.
    @State private var shots: [Shot] = []
    @State private var note: String?
    @State private var stoppedAt: ContinuousClock.Instant?

    var body: some View {
        ZStack {
            controls.padding()
            marks
            // Only the newest shot can wait for its touch: the catcher covers the preview until the touch lands.
            if shots.first?.listening == true {
                catcher
            }
        }
    }

    private var controls: some View {
        let landscape = verticalSizeClass == .compact
        let layout = landscape ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        return VStack(spacing: 12) {
            HStack {
                Button("Close") { dismiss() }
                Spacer()
                Picker("Gesture", selection: $hold) {
                    Text("Tap").tag(false)
                    Text("Hold 5 s").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                Spacer()
                StopButton { stoppedAt = .now }
            }
            layout {
                LivePreview { point, frameSize in aim(at: point, frameSize: frameSize) }
                VStack(alignment: .leading, spacing: 8) {
                    StatusRow(name: "Board", systemImage: "cpu", status: StatusSummary(board))
                    Text(note ?? "Tap the preview. The board taps the same point of this screen.")
                        .font(.footnote)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(shots) { Text($0.summary) }
                        }
                    }
                    .font(.caption.monospacedDigit())
                }
                .frame(maxWidth: landscape ? 280 : .infinity, maxHeight: landscape ? .infinity : 220, alignment: .topLeading)
            }
        }
    }

    /// The newest shot: its aim and the touch that the board made, in screen points.
    private var marks: some View {
        Canvas { context, _ in
            guard let shot = shots.first else { return }
            let r = 14.0
            var cross = Path()
            cross.move(to: CGPoint(x: shot.aim.x - r, y: shot.aim.y))
            cross.addLine(to: CGPoint(x: shot.aim.x + r, y: shot.aim.y))
            cross.move(to: CGPoint(x: shot.aim.x, y: shot.aim.y - r))
            cross.addLine(to: CGPoint(x: shot.aim.x, y: shot.aim.y + r))
            context.stroke(cross, with: .color(.red), lineWidth: 2)
            if let landed = shot.landed {
                let ring = Path(ellipseIn: CGRect(x: landed.x - r, y: landed.y - r, width: 2 * r, height: 2 * r))
                context.stroke(ring, with: .color(.green), lineWidth: 2)
            }
        }
        // The size inside `ignoresSafeArea`: the whole screen, in the space where the Canvas draws and the catcher reads.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { screen = $0 }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// Takes the next touch on the whole screen: it is the board's.
    private var catcher: some View {
        Color.clear
            .contentShape(.rect)
            .ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { touch in
                guard shots.first?.listening == true else { return }
                shots[0].landed = touch.startLocation
                shots[0].listening = false
            })
    }

    private func aim(at point: UnitPoint, frameSize: CGSize) {
        guard case .running(let status) = capture.phase else { return }
        // `/status` follows a rotation within a second. Until then the frame, the screen and the orientation disagree.
        let sideways = status.orientation == .left || status.orientation == .right
        guard sideways == (frameSize.width > frameSize.height), sideways == (screen.width > screen.height) else {
            note = "The screen turned. Wait a second, then tap again."
            return
        }
        note = nil
        let target = BoardPoint(fractionX: point.x, fractionY: point.y)
        let command = hold ? "longpress \(target.x) \(target.y) 5000" : "tap \(target.x) \(target.y)"
        let shot = Shot(
            id: shots.count + 1, orientation: status.orientation, command: command,
            aim: CGPoint(x: point.x * screen.width, y: point.y * screen.height)
        )
        shots.insert(shot, at: 0)
        Task { await fire(shot) }
    }

    private func fire(_ shot: Shot) async {
        let start = ContinuousClock.now
        var reply = "ok"
        do {
            _ = try await board.session.send(shot.command)
        } catch {
            reply = error.description
            if error == .cancelled, let stoppedAt, stoppedAt > start {
                reply += " \(Shot.milliseconds(.now - stoppedAt)) after Stop"
            }
        }
        update(shot) { $0.reply = "\(reply) in \(Shot.milliseconds(.now - start))" }
        // The touch lands before the reply comes back. A touch that never lands ends the wait after a moment.
        try? await Task.sleep(for: .milliseconds(500))
        update(shot) { $0.listening = false }
    }

    private func update(_ shot: Shot, _ change: (inout Shot) -> Void) {
        if let index = shots.firstIndex(where: { $0.id == shot.id }) {
            change(&shots[index])
        }
    }
}

/// One command from the aim screen and where its touch landed.
private struct Shot: Identifiable {
    let id: Int
    let orientation: FrameOrientation
    let command: String
    /// Where the board should touch, in screen points.
    let aim: CGPoint
    /// Where the touch landed, in screen points.
    var landed: CGPoint?
    var reply: String?
    /// The next touch on the screen is the board's.
    var listening = true

    var summary: String {
        let touch = landed.map { "landed \(Self.format($0)) · \(String(format: "%.1f", hypot($0.x - aim.x, $0.y - aim.y))) pt" }
            ?? (listening ? "waiting for the touch" : "no touch")
        return "#\(id) \(orientation.rawValue) · \(command) · aim \(Self.format(aim)) · \(touch) · \(reply ?? "no reply yet")"
    }

    static func format(_ point: CGPoint) -> String {
        String(format: "(%.1f, %.1f)", point.x, point.y)
    }

    static func milliseconds(_ duration: Duration) -> String {
        "\(Int((duration / .milliseconds(1)).rounded())) ms"
    }
}
