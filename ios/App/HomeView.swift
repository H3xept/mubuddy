import FrameKit
import SwiftUI

struct HomeView: View {
    @Environment(CaptureModel.self) private var capture

    var body: some View {
        Form {
            Section("Capture") {
                LabeledContent("Start or stop") {
                    BroadcastPicker().frame(width: 60, height: 60)
                }
                StatusPill(phase: capture.phase)
            }
            Section {
                LivePreview()
            } header: {
                Text("Preview")
            } footer: {
                Text("Protected content, such as DRM video and some password fields, can show black. That is expected.")
            }
        }
    }
}

/// Live, Paused, Stopped or No access, with the rate, the size and the age of the latest frame.
private struct StatusPill: View {
    let phase: CaptureModel.Phase

    var body: some View {
        let (title, color, detail) = content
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

    private var content: (title: String, color: Color, detail: String) {
        switch phase {
        case .stopped:
            ("Stopped", .gray, "Tap the round button, then Start Broadcast. A phone lock ends the broadcast.")
        case .failed(let reason):
            ("No access", .red, reason)
        case .running(let status) where status.seq == 0:
            ("Paused", .orange, "The broadcast runs and has no frame yet.")
        case .running(let status):
            // `live` is false while iOS pauses the broadcast. The last frame stays and ages.
            (
                status.live ? "Live" : "Paused",
                status.live ? .green : .orange,
                "\(status.fpsIn.formatted()) fps · \(status.width)×\(status.height) · \(age(status.ageMs)) old"
            )
        }
    }

    private func age(_ ms: Int) -> String {
        ms < 1000 ? "\(ms) ms" : "\(ms / 1000) s"
    }
}

/// The frames of `/stream`. Each frame is drawn at its own size, so a rotation of the captured screen needs no handling.
private struct LivePreview: View {
    @Environment(CaptureModel.self) private var capture
    @Environment(\.scenePhase) private var scenePhase
    @State private var frame: UIImage?

    var body: some View {
        // The stream stays open only while the user can see it.
        let streaming = capture.isRunning && scenePhase == .active
        Group {
            if let frame {
                Image(uiImage: frame).resizable().scaledToFit()
            } else {
                ContentUnavailableView("No preview", systemImage: "rectangle.dashed", description: Text("The screen shows here while the broadcast runs."))
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: streaming) {
            guard streaming else {
                if !capture.isRunning { frame = nil }
                return
            }
            while !Task.isCancelled {
                do {
                    // 30 is the highest rate the server offers: the preview shows every frame the capture keeps.
                    for try await jpeg in capture.client.stream(fps: 30) {
                        frame = await UIImage(data: jpeg)?.byPreparingForDisplay()
                    }
                } catch {
                    // `CaptureModel.poll` notices within 1 s that the broadcast ended, and `streaming` then ends this task.
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
