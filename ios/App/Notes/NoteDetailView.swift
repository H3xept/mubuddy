import NotesKit
import SwiftUI
import UniformTypeIdentifiers

struct NoteDetailView: View {
    @Environment(NotesModel.self) private var notes
    @Environment(\.dismiss) private var dismiss
    let noteID: UUID
    @State private var player = NotePlayer()
    @State private var audioURL: URL?
    @State private var textURL: URL?
    @State private var jsonURL: URL?
    @State private var backup: NoteBackupShare?
    @State private var deleting = false
    @State private var editing = false
    @State private var clipping = false
    @State private var sending = false
    @State private var clipID: UUID?
    @State private var failure: String?
    @State private var transcription: Task<Void, Never>?

    var body: some View {
        Group {
            if let note = notes.note(noteID) {
                List {
                    if let audio = note.audio {
                        Section {
                            VStack(spacing: 14) {
                                NoteWaveform(samples: audio.waveform)
                                if player.duration > 0 {
                                    Slider(value: Binding(get: { player.position }, set: { player.seek($0) }), in: 0...player.duration)
                                        .accessibilityLabel("Playback position")
                                    HStack {
                                        Text(NoteTime.string(player.position)).monospacedDigit()
                                        Spacer()
                                        Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                                            do { try player.toggle() } catch { failure = error.localizedDescription }
                                        }
                                        .buttonStyle(.borderedProminent).tint(.indigo)
                                        .disabled(notes.recording.hasSession)
                                        Spacer()
                                        Text(NoteTime.string(audio.duration)).monospacedDigit()
                                    }
                                    .font(.subheadline)
                                }
                            }
                            .padding(.vertical, 10)
                            HStack {
                                Button("Make a clip", systemImage: "scissors") { player.pause(); clipping = true }
                                    .disabled(player.duration < 0.1 || notes.recording.hasSession)
                                Spacer()
                                if let audioURL {
                                    ShareLink(item: NoteAudioShare(file: audioURL), preview: SharePreview(note.displayTitle)) {
                                        Label("Audio", systemImage: "square.and.arrow.up")
                                    }
                                }
                            }
                            if notes.recording.hasSession {
                                Text("Save the current recording to play or clip other audio.").font(.footnote).foregroundStyle(.secondary)
                            }
                        } header: { Text(note.sourceNoteID == nil ? "Recording" : "Audio clip") }
                    }
                    Section("Your notes") {
                        if note.body.isEmpty {
                            Button("Add your notes", systemImage: "square.and.pencil") { editing = true }
                        } else { Text(note.body).textSelection(.enabled) }
                    }
                    Section {
                        if let transcript = note.transcript, !transcript.text.isEmpty {
                            Text(transcript.text).textSelection(.enabled)
                        }
                        if note.audio != nil {
                            if transcription != nil {
                                HStack {
                                    ProgressView()
                                    Text("Transcribing on this iPhone…").font(.subheadline)
                                    Spacer()
                                    Button("Cancel") { transcription?.cancel() }
                                }
                            } else {
                                Button(note.transcript == nil ? "Create transcript" : "Transcribe again", systemImage: "text.bubble") {
                                    startTranscription()
                                }
                            }
                        } else if note.transcript == nil {
                            Text("Add a recording to create a transcript.").foregroundStyle(.secondary)
                        }
                    } header: { Text("Transcript") }
                    if !note.markers.isEmpty {
                        Section("Marked moments") {
                            ForEach(note.markers) { marker in
                                Button { player.seek(marker.time) } label: {
                                    HStack {
                                        Label(marker.label, systemImage: "bookmark")
                                        Spacer()
                                        Text(NoteTime.string(marker.time)).monospacedDigit()
                                    }
                                }
                                .disabled(player.duration == 0)
                            }
                        }
                    }
                    Section {
                        Button("Send to a connection", systemImage: "paperplane") { sending = true }
                            .accessibilityIdentifier("notes.send")
                        if let textURL {
                            ShareLink(item: NoteTextShare(file: textURL), preview: SharePreview(note.displayTitle)) {
                                Label("Share as text", systemImage: "square.and.arrow.up")
                            }
                        }
                        if let jsonURL {
                            ShareLink(item: NoteMetadataShare(file: jsonURL), preview: SharePreview(note.displayTitle)) {
                                Label("Share structured data", systemImage: "curlybraces")
                            }
                        }
                        Button("Prepare complete note export", systemImage: "archivebox") {
                            Task {
                                do { backup = NoteBackupShare(file: try await notes.export(noteIDs: [noteID])) }
                                catch { failure = error.localizedDescription }
                            }
                        }
                        .disabled(notes.recording.hasSession || notes.recording.busy || notes.transferring)
                        if let backup {
                            ShareLink(item: backup, preview: SharePreview(note.displayTitle)) {
                                Label("Save or share complete note", systemImage: "square.and.arrow.up")
                            }
                        }
                    } footer: {
                        Text("Created \(note.createdAt.formatted(date: .abbreviated, time: .shortened)) · Saved on this iPhone")
                    }
                }
                .navigationTitle(note.displayTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { Button("Edit", systemImage: "pencil") { editing = true } }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Delete note", systemImage: "trash", role: .destructive) { deleting = true }
                            .disabled(notes.recording.hasSession || notes.recording.busy || notes.transferring)
                    }
                }
                .sheet(isPresented: $editing) { NoteEditorView(note: note) }
                .sheet(isPresented: $clipping) { NoteClipView(note: note) { clipID = $0 } }
                .sheet(isPresented: $sending) { SendNoteView(noteID: noteID) }
                .task(id: note.updatedAt) {
                    do {
                        textURL = try notes.textFile(for: note)
                        jsonURL = try notes.metadataFile(for: note)
                    } catch { failure = error.localizedDescription }
                }
            } else {
                ContentUnavailableView("Note unavailable", systemImage: "doc", description: Text("Return to your library and try again."))
            }
        }
        .task {
            guard notes.note(noteID)?.audio != nil else { return }
            let url = await notes.repository.audioURL(for: noteID)
            do { try player.load(url); audioURL = url }
            catch { failure = "The recording couldn't be opened. \(error.localizedDescription)" }
        }
        .onDisappear { player.stop(); transcription?.cancel() }
        .navigationDestination(item: $clipID) { NoteDetailView(noteID: $0) }
        .confirmationDialog("Move this note to Recently Deleted?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Move to Recently Deleted", role: .destructive) {
                player.stop()
                transcription?.cancel()
                Task {
                    do { try await notes.trash(noteID); dismiss() }
                    catch { failure = error.localizedDescription }
                }
            }
        } message: { Text("You can restore the note and its audio from Your data → Recently Deleted.") }
        .alert("Couldn't finish", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func startTranscription() {
        player.pause()
        transcription = Task {
            defer { transcription = nil }
            do {
                let url = await notes.repository.audioURL(for: noteID)
                let result = try await OnDeviceTranscriber.transcribe(url)
                try Task.checkCancellation()
                if var note = notes.note(noteID) {
                    note.transcript = result
                    try await notes.save(note)
                }
            } catch is CancellationError {
                // Cancelling leaves the saved audio and any existing transcript intact.
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct NoteClipView: View {
    @Environment(NotesModel.self) private var notes
    @Environment(\.dismiss) private var dismiss
    let note: LocalNote
    var onSave: (UUID) -> Void
    @State private var player = NotePlayer()
    @State private var title: String
    @State private var start: Double = 0
    @State private var end: Double
    @State private var saving = false
    @State private var failure: String?

    init(note: LocalNote, onSave: @escaping (UUID) -> Void) {
        self.note = note
        self.onSave = onSave
        _title = State(initialValue: "\(note.displayTitle) — clip")
        _end = State(initialValue: note.audio?.duration ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Clip name") { TextField("Clip name", text: $title) }
                Section {
                    let duration = max(0.1, note.audio?.duration ?? 0.1)
                    NoteWaveform(samples: note.audio?.waveform ?? [], selection: (start / duration)...(end / duration))
                    LabeledContent("Start", value: NoteTime.string(start))
                    Slider(value: $start, in: 0...max(0.001, duration - 0.1), step: 0.1)
                        .accessibilityLabel("Clip start")
                        .onChange(of: start) {
                            player.pause()
                            if end < start + 0.1 { end = min(duration, start + 0.1) }
                        }
                    LabeledContent("End", value: NoteTime.string(end))
                    Slider(value: $end, in: 0.1...duration, step: 0.1)
                        .accessibilityLabel("Clip end")
                        .onChange(of: end) {
                            player.pause()
                            if start > end - 0.1 { start = max(0, end - 0.1) }
                        }
                    LabeledContent("Length", value: NoteTime.string(end - start))
                    Button(player.isPlaying ? "Pause preview" : "Preview selection", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                        do {
                            if player.isPlaying { player.pause() }
                            else { try player.play(start: start, end: end) }
                        } catch { failure = error.localizedDescription }
                    }
                    .disabled(player.duration == 0)
                } header: { Text("Choose a moment") } footer: { Text("Saves a separate audio file in your library and keeps the original recording.") }
                if let failure { Section { Text(failure).foregroundStyle(.red) } }
            }
            .navigationTitle("Make a clip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save clip") {
                        player.pause()
                        Task {
                            saving = true
                            defer { saving = false }
                            do {
                                let clip = try await notes.clip(note, title: title, start: start, end: end)
                                dismiss()
                                onSave(clip.id)
                            } catch { failure = error.localizedDescription }
                        }
                    }
                    .disabled(saving || end - start < 0.099 || player.duration == 0)
                }
            }
            .interactiveDismissDisabled(saving)
        }
        .task {
            do { try player.load(await notes.repository.audioURL(for: note.id)) }
            catch { failure = error.localizedDescription }
        }
        .onDisappear { player.stop() }
    }
}

private struct NoteAudioShare: Transferable {
    let file: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .mpeg4Audio) { SentTransferredFile($0.file) }
    }
}

private struct NoteTextShare: Transferable {
    let file: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { SentTransferredFile($0.file) }
    }
}

private struct NoteMetadataShare: Transferable {
    let file: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { SentTransferredFile($0.file) }
    }
}
