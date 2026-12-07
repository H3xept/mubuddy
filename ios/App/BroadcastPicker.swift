import ReplayKit
import SwiftUI

/// The system button that starts and stops the broadcast. iOS accepts only a real tap on it.
struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        // With the extension preselected, the sheet offers only "Start Broadcast".
        picker.preferredExtension = Bundle.main.bundleIdentifier! + ".broadcast"
        picker.showsMicrophoneButton = false
        return picker
    }

    func updateUIView(_ picker: RPSystemBroadcastPickerView, context: Context) {}
}
