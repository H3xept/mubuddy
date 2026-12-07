import FrameKit
import SwiftUI

struct SettingsView: View {
    @Environment(CaptureModel.self) private var capture

    var body: some View {
        @Bindable var capture = capture
        Form {
            Section {
                choice("Frame rate cap", $capture.config.fpsCap, [1, 2, 5, 10, 15, 30]) { "\($0.formatted()) fps" }
                choice("Long side", $capture.config.maxEdge, [640, 960, 1280, 1920, 2560]) { "\($0) px" }
                choice("JPEG quality", $capture.config.quality, [0.3, 0.5, 0.7, 0.9]) { $0.formatted(.percent) }
            } header: {
                Text("Capture")
            } footer: {
                Text("A change applies from the next frame. The settings stay for later broadcasts.")
            }
            Section {
                Toggle("Serve on LAN", isOn: $capture.config.lan)
                if let error = capture.configError {
                    Text(error).foregroundStyle(.red)
                }
                if capture.config.lan, let url = lanURL {
                    Text(url).font(.footnote.monospaced()).textSelection(.enabled)
                    Button("Copy") { UIPasteboard.general.string = url }
                }
            } header: {
                Text("Network")
            } footer: {
                Text("The address holds the access token. Anyone on the network who has it can watch the screen.")
            }
        }
    }

    private func choice<Value: Hashable>(_ title: String, _ value: Binding<Value>, _ options: [Value], label: @escaping (Value) -> String) -> some View {
        Picker(title, selection: value) {
            ForEach(options, id: \.self) { Text(label($0)).tag($0) }
        }
    }

    private var lanURL: String? {
        guard let address = LANAddress.ipv4(), let token = capture.client.token else { return nil }
        return "http://\(address):\(FrameServer.defaultPort)/stream?t=\(token)"
    }
}
