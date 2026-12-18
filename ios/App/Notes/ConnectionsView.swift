import NotesKit
import SwiftUI

struct ConnectionsView: View {
    @Environment(NotesModel.self) private var notes
    @State private var editor: NoteConnection?
    @State private var removing: NoteConnection?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if notes.connections.isEmpty {
                        ContentUnavailableView(
                            "Your notes, your tools", systemImage: "point.3.connected.trianglepath.dotted",
                            description: Text("Add a URL, a local service, or a Shortcut. Choose a note and tap Send when you want to use it."))
                    }
                    ForEach(notes.connections) { connection in
                        Button { editor = connection } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(connection.name).foregroundStyle(.primary)
                                    Text(connection.kind.title).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: connection.kind.symbol).foregroundStyle(.indigo) }
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { removing = connection }
                        }
                    }
                    Button("Add connection", systemImage: "plus.circle") {
                        editor = NoteConnection(name: "", kind: .webhook, destination: "")
                    }
                    .accessibilityIdentifier("connections.add")
                    .disabled(!notes.loaded)
                } header: { Text("Connections") } footer: {
                    Text("Notes are sent when you tap Send. Webhooks receive note text, transcripts, and timestamps as JSON. Use Share to send an audio file.")
                }
                Section {
                    Label("Stored on this iPhone", systemImage: "iphone")
                    Label("Connection keys in Keychain", systemImage: "key")
                    Label("Works with local network services", systemImage: "network")
                }
            }
            .navigationTitle("Connections")
            .sheet(item: $editor) { ConnectionEditorView(connection: $0) }
            .confirmationDialog("Remove this connection?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible) {
                Button("Remove connection", role: .destructive) {
                    guard let connection = removing else { return }
                    Task {
                        do { try await notes.removeConnection(connection) }
                        catch { failure = error.localizedDescription }
                        removing = nil
                    }
                }
            } message: { Text("Your notes and recordings stay in your library.") }
            .alert("Couldn't update connection", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) { failure = nil }
            } message: { Text(failure ?? "") }
        }
        .task { if !notes.loaded { await notes.load() } }
    }
}

private struct ConnectionEditorView: View {
    @Environment(NotesModel.self) private var notes
    @Environment(\.dismiss) private var dismiss
    @State private var connection: NoteConnection
    @State private var token = ""
    @State private var loaded = false
    @State private var saving = false
    @State private var failure: String?

    init(connection: NoteConnection) { _connection = State(initialValue: connection) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. My workspace", text: $connection.name)
                    Picker("Connect with", selection: $connection.kind) {
                        ForEach(NoteConnection.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                if connection.kind == .webhook {
                    Section {
                        TextField("https://… or http://192.168.…", text: $connection.destination)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Bearer token (optional)", text: $token)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } header: { Text("Destination") } footer: {
                        Text("Sends an HTTP POST with JSON to this URL. Use HTTPS for internet services, or HTTP for a service on your local network.")
                    }
                } else {
                    Section {
                        TextField("Exact Shortcut name", text: $connection.destination)
                            .autocorrectionDisabled()
                    } header: { Text("Shortcut") } footer: {
                        Text("Create a Shortcut that accepts text. Send passes the note's title, notes, and transcript as Shortcut Input.")
                    }
                }
                if let failure { Section { Text(failure).foregroundStyle(.red) } }
            }
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            saving = true
                            defer { saving = false }
                            do {
                                connection.name = connection.name.trimmingCharacters(in: .whitespacesAndNewlines)
                                try await notes.saveConnection(connection, token: connection.kind == .webhook ? token : "")
                                dismiss()
                            } catch { failure = error.localizedDescription }
                        }
                    }
                    .disabled(!loaded || saving || connection.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(saving)
        }
        .task {
            do { token = try ConnectionSecrets.token(id: connection.id); loaded = true }
            catch { failure = error.localizedDescription }
        }
    }
}

struct SendNoteView: View {
    @Environment(NotesModel.self) private var notes
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let noteID: UUID
    @State private var selected: UUID?
    @State private var sending = false
    @State private var sent = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if let note = notes.note(noteID) {
                    Section("Note") {
                        Text(note.displayTitle).font(.headline)
                        Text(note.plainText).font(.footnote).lineLimit(8)
                    }
                    if notes.connections.isEmpty {
                        Section {
                            Text("Add a connection in the Connections tab, then return here to send this note.")
                        }
                    } else {
                        Section("Send to") {
                            ForEach(notes.connections) { connection in
                                Button { selected = connection.id; sent = false; failure = nil } label: {
                                    HStack {
                                        Label(connection.name, systemImage: connection.kind.symbol)
                                        Spacer()
                                        if selected == connection.id { Image(systemName: "checkmark") }
                                    }
                                }
                                .disabled(sending)
                            }
                        }
                        if let connection = notes.connections.first(where: { $0.id == selected }) {
                            Section {
                                Text(connection.destination).font(.footnote).textSelection(.enabled)
                                Text(connection.kind == .webhook
                                     ? "Sends this note's title, written notes, transcript, and timestamps."
                                     : "Opens this Shortcut with the note's text as its input.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button {
                                    Task { await send(note, to: connection) }
                                } label: {
                                    Label(sending ? "Sending…" : (connection.kind == .webhook ? "Send note" : "Run Shortcut"),
                                          systemImage: "paperplane.fill")
                                }
                                .disabled(sending || sent)
                            }
                        }
                    }
                    if sent { Section { Label("Sent", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } }
                    if let failure { Section { Text(failure).foregroundStyle(.red) } }
                }
            }
            .navigationTitle("Send note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(sending) } }
            .interactiveDismissDisabled(sending)
        }
    }

    private func send(_ note: LocalNote, to connection: NoteConnection) async {
        sending = true
        failure = nil
        defer { sending = false }
        do {
            if connection.kind == .shortcut {
                let url = try connection.shortcutURL(text: note.plainText)
                openURL(url) { accepted in
                    if accepted { dismiss() }
                    else { failure = "Shortcuts couldn't be opened. Check that the app is installed and the Shortcut name is correct." }
                }
            } else {
                let token = try ConnectionSecrets.token(id: connection.id)
                try await NoteDelivery().send(note: note, connection: connection, token: token)
                sent = true
            }
        } catch {
            // Destination URLs and keys can contain secrets; keep network error details out of the UI and logs.
            failure = (error as? NoteError)?.localizedDescription
                ?? "The note couldn't be sent. Check the connection and try again."
        }
    }
}
