import AVFoundation
import NotesKit
import SwiftUI

struct NotesView: View {
    @Environment(NotesModel.self) private var notes
    @State private var search = ""
    @State private var editor: LocalNote?
    @State private var path: [UUID] = []
    @State private var showingData = false

    var body: some View {
        @Bindable var notes = notes
        NavigationStack(path: $path) {
            List {
                Section {
                    Button { notes.recorderPresented = true } label: {
                        HStack(spacing: 16) {
                            Image(systemName: "mic.fill")
                                .font(.title2).foregroundStyle(.white)
                                .frame(width: 52, height: 52).background(.indigo, in: .circle)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Capture a thought").font(.headline).foregroundStyle(.primary)
                                Text("Record now. Find the useful moments later.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .disabled(!notes.loaded)
                    .accessibilityIdentifier("notes.record")
                }
                Section {
                    if !notes.loaded {
                        ProgressView("Opening your notes…")
                    } else if filtered.isEmpty {
                        ContentUnavailableView(
                            search.isEmpty ? "A place for your thoughts" : "No matching notes",
                            systemImage: search.isEmpty ? "waveform" : "magnifyingglass",
                            description: Text(search.isEmpty ? "Record a conversation or start with a written note." : "Search titles, notes, and transcripts."))
                    } else {
                        ForEach(filtered) { note in
                            if note.id == notes.recording.draft?.id, notes.recording.hasSession {
                                Button { notes.recorderPresented = true } label: { NoteLibraryRow(note: note) }
                                    .buttonStyle(.plain)
                            } else {
                                NavigationLink(value: note.id) { NoteLibraryRow(note: note) }
                            }
                        }
                    }
                } header: {
                    Text("Your library")
                } footer: {
                    Text("Saved on this iPhone. Use Share to export a copy, or Send to choose a connection.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Notes")
            .searchable(text: $search, prompt: "Search your notes")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Write a note", systemImage: "square.and.pencil") { editor = LocalNote(title: "") }
                        .disabled(!notes.loaded)
                        .accessibilityIdentifier("notes.write")
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Your data", systemImage: "externaldrive") { showingData = true }
                        .accessibilityIdentifier("notes.data")
                }
            }
            .navigationDestination(for: UUID.self) { NoteDetailView(noteID: $0) }
            .sheet(isPresented: $notes.recorderPresented) {
                NoteRecordingView { id in
                    notes.recorderPresented = false
                    path.append(id)
                }
            }
            .sheet(item: $editor) { note in
                NoteEditorView(note: note) { id in path.append(id) }
            }
            .sheet(isPresented: $showingData) { NoteDataView() }
        }
        .task { if !notes.loaded { await notes.load() } }
        .alert("Couldn't open your notes", isPresented: Binding(
            get: { notes.failure != nil }, set: { if !$0 { notes.failure = nil } }
        )) {
            Button("Try again") { Task { await notes.load() } }
            Button("Close", role: .cancel) { notes.failure = nil }
        } message: { Text(notes.failure ?? "") }
    }

    private var filtered: [LocalNote] {
        guard !search.isEmpty else { return notes.notes }
        return notes.notes.filter { $0.plainText.localizedStandardContains(search) }
    }
}

private struct NoteLibraryRow: View {
    let note: LocalNote

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: note.audio == nil ? "text.alignleft" : (note.sourceNoteID == nil ? "waveform" : "scissors"))
                .font(.title3).foregroundStyle(.indigo)
                .frame(width: 36, height: 40)
            VStack(alignment: .leading, spacing: 6) {
                Text(note.displayTitle).font(.headline).lineLimit(2)
                let preview = note.body.isEmpty ? (note.transcript?.text ?? "") : note.body
                if !preview.isEmpty { Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                HStack(spacing: 8) {
                    Text(note.createdAt, format: .dateTime.month(.abbreviated).day())
                    if let audio = note.audio { Text("· \(NoteTime.string(audio.duration))") }
                    if note.sourceNoteID != nil { Text("· Clip") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }
}

struct NoteEditorView: View {
    @Environment(NotesModel.self) private var notes
    @Environment(\.dismiss) private var dismiss
    let original: LocalNote
    var onSave: (UUID) -> Void = { _ in }
    @State private var title: String
    @State private var bodyText: String
    @State private var transcript: String
    @State private var saving = false
    @State private var failure: String?

    init(note: LocalNote, onSave: @escaping (UUID) -> Void = { _ in }) {
        original = note
        self.onSave = onSave
        _title = State(initialValue: note.title)
        _bodyText = State(initialValue: note.body)
        _transcript = State(initialValue: note.transcript?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") { TextField("Untitled note", text: $title) }
                Section("Your notes") {
                    TextEditor(text: $bodyText).frame(minHeight: 220)
                        .accessibilityLabel("Your notes")
                }
                if original.transcript != nil {
                    Section("Transcript") {
                        TextEditor(text: $transcript).frame(minHeight: 180)
                            .accessibilityLabel("Transcript")
                    }
                }
                if let failure { Section { Text(failure).foregroundStyle(.red) } }
            }
            .navigationTitle(notes.note(original.id) == nil ? "New note" : "Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(saving)
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            // Preserve audio/transcription changes made while this editor was open.
            var note = notes.note(original.id) ?? original
            note.title = title
            note.body = bodyText
            if transcript != (original.transcript?.text ?? "") { note.transcript = NoteTranscript(text: transcript) }
            try await notes.save(note)
            dismiss()
            onSave(note.id)
        } catch { failure = error.localizedDescription }
    }
}

struct NoteWaveform: View {
    let samples: [Float]
    var selection: ClosedRange<Double> = 0...1

    var body: some View {
        Canvas { context, size in
            let values: [Float] = samples.isEmpty ? Array(repeating: 0.05, count: 50) : samples
            let count = min(90, values.count)
            let step = size.width / Double(max(1, count))
            for index in 0..<count {
                let position = Double(index) / Double(max(1, count - 1))
                let sampleIndex = min(values.count - 1, index * values.count / count)
                let height = max(3, CGFloat(values[sampleIndex]) * size.height)
                let rect = CGRect(x: Double(index) * step, y: (size.height - height) / 2, width: max(2, step - 2), height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(selection.contains(position) ? .indigo : .gray.opacity(0.25)))
            }
        }
        .frame(height: 76)
        .accessibilityHidden(true)
    }
}
