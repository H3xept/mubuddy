import NotesKit
import SwiftUI
import UniformTypeIdentifiers

struct NoteDataView: View {
    @Environment(NotesModel.self) private var notes
    @Environment(\.dismiss) private var dismiss
    @State private var exported: NoteBackupShare?
    @State private var importing = false
    @State private var message: String?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Your recordings and notes are yours. Save a complete copy, use it with your own tools, or restore it on another device.")
                    Text("No account or AI model is needed.").font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    Button("Prepare library backup", systemImage: "archivebox") {
                        Task {
                            do { exported = NoteBackupShare(file: try await notes.export()) }
                            catch { failure = error.localizedDescription }
                        }
                    }
                    .disabled(unavailable)
                    .accessibilityIdentifier("notes.backup")
                    if let exported {
                        ShareLink(item: exported, preview: SharePreview("Notes backup")) {
                            Label("Save or share backup", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("notes.backup.share")
                    }
                    Button("Restore a backup", systemImage: "square.and.arrow.down") { importing = true }
                        .disabled(unavailable)
                        .accessibilityIdentifier("notes.restore")
                    if notes.transferring { ProgressView("Transferring your notes…") }
                    if let message { Text(message).foregroundStyle(.secondary) }
                } header: { Text("Back up and restore") } footer: {
                    Text("ZIP backups include original audio, written notes, transcripts, markers and clip metadata. Recently Deleted and connection settings are excluded. Restore keeps existing notes and adds copies when IDs conflict. Save your backup before uninstalling the app.")
                }
                Section {
                    NavigationLink("Recently Deleted", destination: DeletedNotesView())
                } footer: { Text("Deleted notes stay here until you restore them or choose to delete them permanently.") }
                if notes.recording.hasSession || notes.recording.busy {
                    Section { Text("Stop and save your current recording before backing up or restoring your library.") }
                }
            }
            .navigationTitle("Your data")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
                Task {
                    do {
                        let url = try result.get()
                        let restored = try await notes.restore(from: url)
                        message = "Restored \(restored.imported) notes. Kept both versions of \(restored.keptBoth) existing notes."
                    } catch { failure = error.localizedDescription }
                }
            }
            .alert("Couldn't transfer notes", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }

    private var unavailable: Bool { !notes.loaded || notes.recording.hasSession || notes.recording.busy || notes.transferring }
}

struct NoteBackupShare: Transferable {
    let file: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { SentTransferredFile($0.file) }
    }
}

private struct DeletedNotesView: View {
    @Environment(NotesModel.self) private var notes
    @State private var failure: String?
    @State private var removing: LocalNote?

    var body: some View {
        List {
            if notes.deleted.isEmpty { ContentUnavailableView("No deleted notes", systemImage: "trash") }
            ForEach(notes.deleted) { note in
                VStack(alignment: .leading, spacing: 10) {
                    Text(note.displayTitle).font(.headline)
                    HStack {
                        Button("Restore", systemImage: "arrow.uturn.backward") {
                            Task {
                                do { try await notes.restoreDeleted(note.id) }
                                catch { failure = error.localizedDescription }
                            }
                        }
                        Spacer()
                        Button("Delete permanently", role: .destructive) { removing = note }
                    }
                    .buttonStyle(.borderless)
                    .disabled(notes.transferring)
                }
            }
        }
        .navigationTitle("Recently Deleted")
        .task {
            do { try await notes.loadDeleted() }
            catch { failure = error.localizedDescription }
        }
        .confirmationDialog("Permanently delete this note and its audio?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            Button("Delete permanently", role: .destructive) {
                guard let id = removing?.id else { return }
                Task {
                    do { try await notes.deletePermanently(id) }
                    catch { failure = error.localizedDescription }
                }
            }
        } message: { Text("This cannot be undone. Any copies you exported will remain where you saved them.") }
        .alert("Couldn't update deleted notes", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }
}
