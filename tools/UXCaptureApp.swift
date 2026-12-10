// Native screenshot harness only. This file is copied into the app by prepare_ux_capture.py
// on the isolated capture branch; it is not part of the product PR.
import AgentKit
import NotesKit
import Observation
import SwiftUI
import UIKit

@MainActor
enum UXCapture {
    static let screen = ProcessInfo.processInfo.environment["UX_CAPTURE_SCREEN"] ?? "notes"
    static let noteID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    static let clipID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    static let webhookID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    static let backupURL = FileManager.default.temporaryDirectory.appendingPathComponent("My-notes-backup.zip")
    static let waveform: [Float] = (0..<72).map { index in
        Float(0.12 + abs(sin(Double(index) * 0.57)) * (index % 7 == 0 ? 0.8 : 0.5))
    }
    static var detail: Bool {
        ["note", "transcript", "exports", "edit-note", "clip", "send-note", "delete-note", "share-note"].contains(screen)
    }
    static var data: Bool { ["data", "backup", "restore", "trash"].contains(screen) }
    static var tab: String {
        if screen.hasPrefix("connection") { return "connections" }
        if ["agent", "agent-complete", "agent-step", "past-runs", "run-report"].contains(screen) { return "agent" }
        if ["status", "snapshot", "aim"].contains(screen) { return "status" }
        if screen.hasPrefix("settings") || screen.hasPrefix("model") { return "settings" }
        return "notes"
    }
    static var sample: LocalNote {
        var note = LocalNote(id: noteID, title: "A recorder that works for you",
                             body: "Keep the original recording. Mark useful moments, make clips, and choose where your data goes.",
                             createdAt: Date(timeIntervalSince1970: 1796902800))
        note.audio = NoteAudio(duration: 4, waveform: waveform)
        note.transcript = NoteTranscript(
            text: "The recorder should work without an account or an AI subscription. People should be able to keep their original audio, edit their notes, and use their own tools. A full backup needs the recording, transcript, timestamps, and marked moments together.",
            segments: [TranscriptSegment(start: 0, duration: 2, text: "Keep the original audio."),
                       TranscriptSegment(start: 2, duration: 2, text: "Choose your own tools.")])
        note.markers = [NoteMarker(time: 1.2, label: "Keep the original audio"),
                        NoteMarker(time: 2.8, label: "Use your own tools")]
        return note
    }
    static var webhook: NoteConnection {
        NoteConnection(id: webhookID, name: "My local workspace", kind: .webhook,
                       destination: "http://192.168.1.50:8080/notes")
    }
    static var shortcut: NoteConnection {
        NoteConnection(name: "Save to my journal", kind: .shortcut, destination: "Save to Journal")
    }
}

@MainActor @Observable
final class UXCaptureContext {
    let notes = NotesModel()
    let capture = CaptureModel()
    let board = BoardModel()
    let settings = AgentSettings()
    let run: RunModel
    var ready = false
    var failure: String?
    var sampleLog: RunLog?

    init() {
        run = RunModel(settings: settings, frames: capture.client, board: board.session)
    }

    func prepare() async {
        do {
            let fm = FileManager.default
            // Only this isolated simulator's synthetic fixture library is reset.
            if fm.fileExists(atPath: NotesModel.directory.path) { try fm.removeItem(at: NotesModel.directory) }
            if fm.fileExists(atPath: RunModel.runsDirectory.path) { try fm.removeItem(at: RunModel.runsDirectory) }
            if fm.fileExists(atPath: UXCapture.backupURL.path) { try fm.removeItem(at: UXCapture.backupURL) }
            if UXCapture.screen != "notes-empty" {
                let note = UXCapture.sample
                let audio = try await notes.repository.prepareAudio(for: note.id)
                try fm.copyItem(at: Bundle.main.url(forResource: "ux-tone", withExtension: "m4a")!, to: audio)
                try await notes.repository.save(note)
                let written = LocalNote(title: "Ideas for tomorrow", body: "Try the recording workflow. Keep a backup in Files.")
                try await notes.repository.save(written)
                var clip = try note.clip(title: "Use your own tools — clip", start: 1, end: 3.2)
                clip.id = UXCapture.clipID
                let clipAudio = try await notes.repository.prepareAudio(for: clip.id)
                try fm.copyItem(at: Bundle.main.url(forResource: "ux-clip", withExtension: "m4a")!, to: clipAudio)
                try await notes.repository.save(clip)
                let deleted = LocalNote(title: "Earlier draft", body: "A sample deleted note that can be restored.")
                try await notes.repository.save(deleted)
                try await notes.repository.moveToTrash(deleted.id)
            }
            try await notes.repository.saveConnections(UXCapture.screen == "connections-empty" ? [] : [UXCapture.webhook, UXCapture.shortcut])
            await notes.load()
            try await notes.loadDeleted()
            if UXCapture.screen == "backup" || UXCapture.screen == "restore" {
                let prepared = try await notes.export()
                try fm.copyItem(at: prepared, to: UXCapture.backupURL)
                let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try fm.createDirectory(at: documents, withIntermediateDirectories: true)
                let saved = documents.appendingPathComponent("My-notes-backup.zip")
                if fm.fileExists(atPath: saved.path) { try fm.removeItem(at: saved) }
                try fm.copyItem(at: prepared, to: saved)
            }
            if ["recording", "paused", "minimized"].contains(UXCapture.screen) {
                notes.recording.prepareUXCapture(paused: UXCapture.screen == "paused")
                notes.recorderPresented = UXCapture.screen != "minimized"
            }
            if ["agent-complete", "agent-step", "past-runs", "run-report"].contains(UXCapture.screen) {
                let image = UIImage(contentsOfFile: Bundle.main.url(forResource: "ux-frame", withExtension: "png")!.path)!
                let jpeg = image.jpegData(compressionQuality: 0.8)!
                let screenshot = Screenshot(jpeg: jpeg, width: Int(image.size.width), height: Int(image.size.height))
                let decision = AgentDecision(action: .done(summary: "Opened the local notes library."),
                                             reason: "The saved notes are visible.")
                let step = StepRecord(index: 1, screen: screenshot, decision: .act(decision),
                                      result: "Opened the local notes library.", decideSeconds: 1.4, actSeconds: 0.2)
                let directory = RunModel.runsDirectory.appendingPathComponent("20261210-090000-000")
                let recorder = try RunRecorder(directory: directory, info: ["goal": "Open the local notes library", "method": "Sample run"])
                try recorder.record(step)
                try recorder.finish(.done(summary: "Opened the local notes library."))
                sampleLog = try RunLog(directory: directory)
                run.prepareUXCapture(step: step, image: image)
            }
            if UXCapture.screen == "model-local" || UXCapture.screen == "model-picker" {
                settings.models[.chat].baseURL = URL(string: "http://192.168.1.50:11434/v1")!
                settings.models[.chat].model = "my-local-vision-model"
            }
            ready = true
        } catch {
            failure = error.localizedDescription
        }
    }
}

@main
struct HIDPhoneUXCaptureApp: App {
    @State private var context = UXCaptureContext()
    var body: some Scene {
        WindowGroup {
            UXCaptureRoot(context: context)
                .environment(context.notes)
                .environment(context.capture)
                .environment(context.board)
                .environment(context.settings)
                .environment(context.run)
        }
    }
}

struct UXCaptureRoot: View {
    let context: UXCaptureContext
    @State private var sharing = false
    var body: some View {
        Group {
            if context.ready {
                TabView(selection: .constant(UXCapture.tab)) {
                    Tab("Notes", systemImage: "waveform", value: "notes") { NotesView() }
                    Tab("Connections", systemImage: "link", value: "connections") { ConnectionsView() }
                    Tab("Agent", systemImage: "sparkles", value: "agent") { agentContent }
                    Tab("Status", systemImage: "dot.radiowaves.left.and.right", value: "status") { statusContent }
                    Tab("Settings", systemImage: "gearshape", value: "settings") { SettingsView() }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if UXCapture.screen == "minimized" { ActiveRecordingBar {} }
                }
            } else if let failure = context.failure {
                ContentUnavailableView("Capture fixture failed", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                ProgressView("Preparing sample data…")
            }
        }
        .task {
            await context.prepare()
            if UXCapture.screen == "share-note" {
                try? await Task.sleep(for: .seconds(1))
                sharing = true
            }
            try? await Task.sleep(for: .seconds(5))
            let status = ["screen": UXCapture.screen, "status": context.failure == nil ? "ready" : "failed",
                          "message": context.failure ?? ""]
            let marker = URL.applicationSupportDirectory.appendingPathComponent("UXCaptureReady.json")
            try? JSONEncoder().encode(status).write(to: marker, options: .atomic)
        }
        .sheet(isPresented: $sharing) {
            UXNativeShare(file: NotesModel.directory.appendingPathComponent(UXCapture.noteID.uuidString).appendingPathComponent("recording.m4a"))
        }
    }
    @ViewBuilder private var agentContent: some View {
        if UXCapture.screen == "agent-step", let step = context.run.steps.first {
            StepDetail(step: step)
        } else if UXCapture.screen == "run-report", let log = context.sampleLog {
            NavigationStack { RunReportView(log: log) }
        } else {
            AgentView()
        }
    }
    @ViewBuilder private var statusContent: some View {
        if UXCapture.screen == "snapshot" { NavigationStack { SnapshotView() } }
        else if UXCapture.screen == "aim" { AimView() }
        else { StatusView() }
    }
}

struct UXNativeShare: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
