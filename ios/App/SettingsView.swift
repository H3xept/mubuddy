import AgentKit
import FrameKit
import SwiftUI

struct SettingsView: View {
    @Environment(CaptureModel.self) private var capture
    @Environment(AgentSettings.self) private var agent

    var body: some View {
        @Bindable var capture = capture
        @Bindable var agent = agent
        NavigationStack {
            Form {
                Section("Agent") {
                    Picker("Control method", selection: $agent.method) {
                        ForEach(ControlMethod.allCases) { method in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(method.title)
                                Text(method.summary).font(.footnote).foregroundStyle(.secondary)
                            }
                            .tag(method)
                        }
                    }
                    .pickerStyle(.inline)
                    .accessibilityIdentifier("settings.method")
                }
                Section {
                    ForEach(agent.method.needs) { role in
                        NavigationLink {
                            EndpointEditor(role: role, baseURL: agent.models[role].baseURL)
                        } label: {
                            LabeledContent(role.title, value: modelState(role))
                        }
                        .accessibilityIdentifier("settings.model.\(role.rawValue)")
                    }
                } header: {
                    Text("Models")
                } footer: {
                    Text("Keys stay in this iPhone's keychain.")
                }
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
            .navigationTitle("Settings")
        }
    }

    /// The model name, or "Not set up" while the role cannot work.
    private func modelState(_ role: ModelRole) -> String {
        agent.models.missing(for: agent.method).contains(role) ? "Not set up" : agent.models[role].model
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
