#!/usr/bin/env python3
"""Instrument a disposable checkout to render production SwiftUI views with synthetic state."""
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]


def edit(path, before, after, count=1):
    target = ROOT / path
    text = target.read_text()
    assert text.count(before) == count, (path, before, text.count(before))
    target.write_text(text.replace(before, after, count))


shutil.copyfile(ROOT / "tools/UXCaptureApp.swift", ROOT / "ios/App/HIDPhoneApp.swift")
shutil.copyfile(ROOT / "tools/ux-frame.png", ROOT / "ios/App/ux-frame.png")
shutil.copyfile(ROOT / "ios/Packages/NotesKit/Tests/NotesKitTests/Fixtures/recording.m4a", ROOT / "ios/App/ux-tone.m4a")
shutil.copyfile(ROOT / "tools/ux-clip.m4a", ROOT / "ios/App/ux-clip.m4a")

# Only the library's first body gets the capture initializer.
p = ROOT / "ios/App/Notes/NotesView.swift"
s = p.read_text()
s = s.replace("    var body: some View {", """    init() {
        _path = State(initialValue: UXCapture.detail ? [UXCapture.noteID] : [])
        _search = State(initialValue: UXCapture.screen == "search" ? "tools" : "")
        _showingData = State(initialValue: UXCapture.data)
        _editor = State(initialValue: UXCapture.screen == "write" ? LocalNote(title: "") : nil)
    }

    var body: some View {""", 1)
p.write_text(s)

edit("ios/App/Notes/NoteDetailView.swift", "    var body: some View {\n        Group {", """    init(noteID: UUID) {
        self.noteID = noteID
        _clipping = State(initialValue: UXCapture.screen == "clip")
        _sending = State(initialValue: UXCapture.screen == "send-note")
        _editing = State(initialValue: UXCapture.screen == "edit-note")
        _deleting = State(initialValue: UXCapture.screen == "delete-note")
    }

    var body: some View {
        Group {""")
edit("ios/App/Notes/NoteDetailView.swift", "                List {\n", "                ScrollViewReader { captureScroll in\n                List {\n")
edit("ios/App/Notes/NoteDetailView.swift", '} header: { Text("Transcript") }', '} header: { Text("Transcript") }.id("capture-transcript")')
edit("ios/App/Notes/NoteDetailView.swift", """                    } footer: {
                        Text("Created""", """                    } footer: {
                        Text("Created""")  # Keep the production text exactly.
edit("ios/App/Notes/NoteDetailView.swift", """                .navigationTitle(note.displayTitle)""", """                .task {
                    try? await Task.sleep(for: .seconds(1))
                    if UXCapture.screen == "transcript" { captureScroll.scrollTo("capture-transcript", anchor: .top) }
                    if UXCapture.screen == "exports" { captureScroll.scrollTo("capture-export-row", anchor: .top) }
                }
                }
                .navigationTitle(note.displayTitle)""")
edit("ios/App/Notes/NoteDetailView.swift", """                        Text("Created \\(note.createdAt.formatted(date: .abbreviated, time: .shortened)) · Saved on this iPhone")
                    }
""", """                        Text("Created \\(note.createdAt.formatted(date: .abbreviated, time: .shortened)) · Saved on this iPhone")
                    }.id("capture-exports")
""")
edit("ios/App/Notes/NoteDetailView.swift", """        _end = State(initialValue: note.audio?.duration ?? 0)""", """        _start = State(initialValue: 0.7)
        _end = State(initialValue: min(3.2, note.audio?.duration ?? 0))""")
edit("ios/App/Notes/NoteDetailView.swift", '.accessibilityIdentifier("notes.send")',
     '.accessibilityIdentifier("notes.send").id("capture-export-row")')

edit("ios/App/Notes/NoteDataView.swift", "    var body: some View {\n        NavigationStack {", """    @State private var capturePath = UXCapture.screen == "trash" ? ["trash"] : []
    init() {
        _importing = State(initialValue: UXCapture.screen == "restore")
        _exported = State(initialValue: UXCapture.screen == "backup" ? NoteBackupShare(file: UXCapture.backupURL) : nil)
    }
    var body: some View {
        NavigationStack(path: $capturePath) {""")
edit("ios/App/Notes/NoteDataView.swift", """            .navigationTitle("Your data")""", """            .navigationDestination(for: String.self) { _ in DeletedNotesView() }
            .navigationTitle("Your data")""")

p = ROOT / "ios/App/Notes/ConnectionsView.swift"
s = p.read_text().replace("    var body: some View {\n        NavigationStack {", """    init() {
        _editor = State(initialValue: UXCapture.screen == "connection-webhook" ? UXCapture.webhook :
                        (UXCapture.screen == "connection-shortcut" ? UXCapture.shortcut : nil))
    }
    var body: some View {
        NavigationStack {""", 1)
p.write_text(s)
edit("ios/App/Notes/ConnectionsView.swift", "    @State private var selected: UUID?", "    @State private var selected: UUID? = UXCapture.webhookID")

with (ROOT / "ios/App/Notes/NoteAudioController.swift").open("a") as out:
    out.write("""
extension NoteRecorder {
    func prepareUXCapture(paused: Bool) {
        isRecording = true
        isPaused = paused
        elapsed = 138
        waveform = UXCapture.waveform
        markers = [NoteMarker(time: 41, label: "Moment 1"), NoteMarker(time: 105, label: "Moment 2")]
    }
}
""")
with (ROOT / "ios/App/Notes/NoteRecordingSession.swift").open("a") as out:
    out.write("""
extension NoteRecordingSession {
    func prepareUXCapture(paused: Bool) {
        draft = UXCapture.sample
        title = "Ideas while walking"
        bodyText = "A useful thought, marked while recording."
        recorder.prepareUXCapture(paused: paused)
    }
}
""")
edit("ios/App/AgentView.swift", "    @State private var showsPastRuns = false", '    @State private var showsPastRuns = UXCapture.screen == "past-runs"')
edit("ios/App/AgentView.swift", "private struct StepDetail: View", "struct StepDetail: View")
edit("ios/App/PastRunsView.swift", "private struct RunReportView: View", "struct RunReportView: View")
with (ROOT / "ios/App/RunModel.swift").open("a") as out:
    out.write("""
extension RunModel {
    func prepareUXCapture(step: StepRecord, image: UIImage) {
        goal = "Open the local notes library"
        steps = [Step(record: step, thumbnail: image)]
        phase = .ended(.done(summary: "Opened the local notes library."))
        started = Date(timeIntervalSince1970: 1796902800)
        ended = started.addingTimeInterval(6)
    }
}
""")
edit("ios/App/SettingsView.swift", "    var body: some View {", """    @State private var capturePath: [String] = UXCapture.screen.hasPrefix("model") ?
        (UXCapture.screen == "model-picker" ? ["endpoint", "models"] : ["endpoint"]) : []
    var body: some View {""")
edit("ios/App/SettingsView.swift", "        NavigationStack {\n            Form {", """        NavigationStack(path: $capturePath) {
            ScrollViewReader { captureScroll in
            Form {""")
edit("ios/App/SettingsView.swift", """                RunAlertsSection()""", """                RunAlertsSection().id("capture-options")""")
edit("ios/App/SettingsView.swift", """            .navigationTitle("Settings")
""", """            .navigationDestination(for: String.self) { page in
                if page == "models" { ModelPicker(role: .chat) }
                else { EndpointEditor(role: .chat, baseURL: agent.models[.chat].baseURL) }
            }
            .task {
                if UXCapture.screen == "settings-capture" {
                    try? await Task.sleep(for: .seconds(1))
                    captureScroll.scrollTo("capture-options", anchor: .top)
                }
            }
            }
            .navigationTitle("Settings")
""")
edit("ios/App/ModelPicker.swift", "        .task(id: attempt) { await fetch() }", """        .task(id: attempt) {
            load = .loaded([
                ModelOption(id: "my-local-vision-model", name: "My local vision model", detail: "Sample model from your own server"),
                ModelOption(id: "another-compatible-model", name: "Another compatible model", detail: "Illustrative model list")
            ])
        }""")
print("Prepared native production-view captures with synthetic data; no real model, board, or microphone use.")
