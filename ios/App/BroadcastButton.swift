import ReplayKit
import SwiftUI

/// Starts or stops the broadcast. iOS accepts only a real tap on its own `RPSystemBroadcastPickerView`, so that view
/// lies over the label, without its glyph, and takes the tap. The system sheet that opens then asks once more.
struct BroadcastButton: View {
    @Environment(CaptureModel.self) private var capture

    var body: some View {
        // A broadcast whose server refuses the app still runs: the remedy is to stop it.
        let runs = capture.phase != .stopped
        let title = runs ? "Stop Broadcast" : "Start Broadcast"
        Label(title, systemImage: runs ? "stop.circle.fill" : "record.circle.fill")
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(runs ? AnyShapeStyle(.red) : AnyShapeStyle(.white))
            .background(runs ? AnyShapeStyle(.red.opacity(0.12)) : AnyShapeStyle(.tint), in: .capsule)
            .accessibilityHidden(true)
            .overlay { SystemPicker(title: title) }
    }
}

private struct SystemPicker: UIViewRepresentable {
    let title: String

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        // With the extension preselected, the sheet offers only "Start Broadcast".
        picker.preferredExtension = Bundle.main.bundleIdentifier! + ".broadcast"
        picker.showsMicrophoneButton = false
        // The picker is one button with a record glyph. Cleared and stretched, the button is the label's tap area.
        // On an iOS whose picker has no such button, the glyph shows over the label and still takes the tap.
        for case let button as UIButton in picker.subviews {
            button.setImage(nil, for: .normal)
            button.frame = picker.bounds
            button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        return picker
    }

    func updateUIView(_ picker: RPSystemBroadcastPickerView, context: Context) {
        for case let button as UIButton in picker.subviews {
            button.accessibilityLabel = title
        }
    }
}
