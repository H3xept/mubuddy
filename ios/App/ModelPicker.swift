import AgentKit
import SwiftUI

/// The models that the role's server lists, to pick one. A tap saves the choice and goes back.
struct ModelPicker: View {
    let role: ModelRole
    @Environment(AgentSettings.self) private var agent
    @Environment(\.dismiss) private var dismiss
    @State private var load: Load = .loading
    @State private var query = ""
    /// Raised by Try Again, which loads the list once more.
    @State private var attempt = 0

    private enum Load {
        case loading, loaded([ModelOption]), failed(String)
    }

    var body: some View {
        List {
            switch load {
            case .loading:
                Label { Text("Loading models…") } icon: { ProgressView() }
            case .failed(let reason):
                Section {
                    Label(reason, systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    Button("Try Again") { attempt += 1 }
                } footer: {
                    Text("The list comes from the server. Check its URL and key.")
                }
            case .loaded(let options):
                let shown = options.filter(matches)
                if shown.isEmpty {
                    Text(options.isEmpty ? "The server lists no model that reads images." : "No model matches.")
                        .foregroundStyle(.secondary)
                }
                ForEach(shown) { option in
                    row(option)
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle("Model")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await fetch() }
    }

    private func row(_ option: ModelOption) -> some View {
        Button {
            agent.models[role].model = option.id
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name).foregroundStyle(Color.primary)
                    if option.name != option.id {
                        Text(option.id).font(.footnote.monospaced()).foregroundStyle(Color.secondary)
                    }
                    if let detail = option.detail {
                        Text(detail).font(.footnote).foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                if option.id == agent.models[role].model {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("settings.model.option")
    }

    private func matches(_ option: ModelOption) -> Bool {
        query.isEmpty || option.id.localizedStandardContains(query) || option.name.localizedStandardContains(query)
    }

    private func fetch() async {
        load = .loading
        do {
            load = .loaded(try await role.models(at: agent.models[role]))
        } catch is CancellationError {
            // The view left, or Try Again started a new load.
        } catch {
            load = .failed("\(error)")
        }
    }
}
