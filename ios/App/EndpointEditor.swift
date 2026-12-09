import AgentKit
import SwiftUI

/// The server, model and key of one model role. Each edit saves at once; Test sends one request to the endpoint as it is.
struct EndpointEditor: View {
    let role: ModelRole
    @Environment(AgentSettings.self) private var agent
    /// The URL as typed. The endpoint takes it only when it parses, so a half-typed URL never reaches a request.
    @State private var url: String
    /// The reply limit as typed, or nil before the first edit, when the field shows the stored limit. The endpoint
    /// takes the text only when it is empty (no limit) or a positive integer.
    @State private var limit: String?
    /// Nil before a test, and after an edit that makes the last result stale.
    @State private var check: Check?

    private enum Check: Equatable {
        case running, passed, failed(String)
    }

    init(role: ModelRole, baseURL: URL) {
        self.role = role
        _url = State(initialValue: baseURL.absoluteString)
    }

    var body: some View {
        @Bindable var agent = agent
        Form {
            Section {
                TextField("https://…", text: $url)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .accessibilityIdentifier("settings.endpoint.url")
            } header: {
                Text("Server")
            } footer: {
                if Self.parse(url) == nil {
                    Text("Type the URL with https:// or http://.").foregroundStyle(.red)
                }
            }
            Section {
                SecureField(agent.models[role].needsKey ? "Required" : "Optional", text: $agent.models[role].apiKey)
                    .keyboardType(.asciiCapable)
                    .accessibilityIdentifier("settings.endpoint.key")
                if agent.unsavedKeys.contains(role) {
                    Label("The keychain did not save this key. It works until the app quits.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if !agent.models[role].apiKey.isEmpty {
                    Button("Delete Key", role: .destructive) { agent.models[role].apiKey = "" }
                }
            } header: {
                Text("API key")
            } footer: {
                Text(role.summary)
            }
            Section {
                NavigationLink {
                    ModelPicker(role: role)
                } label: {
                    Text(agent.models[role].model.isEmpty ? "Choose a model" : agent.models[role].model)
                        .foregroundStyle(agent.models[role].model.isEmpty ? .secondary : .primary)
                }
                .disabled(Self.parse(url) == nil)
                .accessibilityIdentifier("settings.endpoint.model")
            } header: {
                Text("Model")
            } footer: {
                Text("The list comes from the server, so set its URL and key first.")
            }
            if role == .chat {
                Section {
                    Picker("Thinking", selection: $agent.models[role].reasoningEffort) {
                        Text("Server default").tag(ReasoningEffort?.none)
                        ForEach(ReasoningEffort.allCases) { effort in
                            Text(effort.rawValue.capitalized).tag(Optional(effort))
                        }
                    }
                    .accessibilityIdentifier("settings.endpoint.effort")
                    LabeledContent("Reply limit") {
                        TextField("None", text: limitText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("settings.endpoint.limit")
                    }
                    Toggle("JSON replies", isOn: $agent.models[role].jsonMode)
                        .accessibilityIdentifier("settings.endpoint.json")
                } header: {
                    Text("Replies")
                } footer: {
                    if let limit, !Self.isLimit(limit) {
                        Text("Type a whole number above 0, or leave the limit empty.").foregroundStyle(.red)
                    } else {
                        Text("""
                            Some models refuse None: pick Minimal for them. Thinking tokens count against the reply \
                            limit. A server that refuses JSON replies fails Test.
                            """)
                    }
                }
            }
            Section {
                Button("Test") { Task { await test() } }
                    .disabled(check == .running || Self.parse(url) == nil)
                    .accessibilityIdentifier("settings.endpoint.test")
                if let check {
                    result(check).accessibilityIdentifier("settings.endpoint.result")
                }
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle(role.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: url) {
            if let parsed = Self.parse(url) { agent.models[role].baseURL = parsed }
        }
        .onChange(of: agent.models[role]) { check = nil }
    }

    @ViewBuilder
    private func result(_ check: Check) -> some View {
        switch check {
        case .running:
            Label { Text("Testing…") } icon: { ProgressView() }
        case .passed:
            Label("Works", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let reason):
            Label(reason, systemImage: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    private func test() async {
        let endpoint = agent.models[role]
        check = .running
        let outcome: Check
        do {
            try await role.check(endpoint)
            outcome = .passed
        } catch {
            outcome = .failed("\(error)")
        }
        // An edit during the test cleared the result; this one belongs to the old endpoint.
        if agent.models[role] == endpoint { check = outcome }
    }

    private var limitText: Binding<String> {
        Binding {
            limit ?? agent.models[role].maxTokens.map(String.init) ?? ""
        } set: { text in
            limit = text
            if Self.isLimit(text) { agent.models[role].maxTokens = Int(text) }
        }
    }

    private static func isLimit(_ text: String) -> Bool {
        text.isEmpty || (Int(text) ?? 0) > 0
    }

    private static func parse(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http", url.host()?.isEmpty == false else { return nil }
        return url
    }
}
