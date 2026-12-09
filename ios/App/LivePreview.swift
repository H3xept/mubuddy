import SwiftUI

/// The frames of `/stream`. Each frame is drawn at its own size, so a rotation of the captured screen needs no handling.
struct LivePreview: View {
    /// Called with a tapped point as fractions of the frame, and the frame's size in pixels.
    var onTap: ((UnitPoint, CGSize) -> Void)?

    @Environment(CaptureModel.self) private var capture
    @Environment(\.scenePhase) private var scenePhase
    @State private var frame: UIImage?

    var body: some View {
        // The stream stays open only while the user can see it.
        let streaming = capture.isRunning && scenePhase == .active
        Group {
            if let frame {
                Image(uiImage: frame).resizable().scaledToFit()
                    .overlay {
                        if let onTap {
                            GeometryReader { proxy in
                                Color.clear.contentShape(Rectangle()).onTapGesture { location in
                                    onTap(UnitPoint(x: location.x / proxy.size.width, y: location.y / proxy.size.height), frame.size)
                                }
                            }
                        }
                    }
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator).allowsHitTesting(false) }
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
