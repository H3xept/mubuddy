import Foundation
import NotesKit

// Linked to the production NotesKit package by verify_notes_audio.py, not shipped in the app.
@main
struct NotesStorageProbe {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let root = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let fixture = URL(fileURLWithPath: arguments[3])
        let store = NoteRepository(root: root)
        if arguments[1] == "write" {
            var note = LocalNote(title: "Persistence fixture", body: "Written in the first process")
            note.audio = NoteAudio(duration: 4)
            note.transcript = NoteTranscript(text: "A locally saved transcript")
            note.markers = [NoteMarker(time: 2, label: "A moment")]
            let recording = try await store.prepareAudio(for: note.id)
            try FileManager.default.copyItem(at: fixture, to: recording)
            try await store.save(note)
            var clip = try note.clip(title: "Reusable clip", start: 0.5, end: 1.25)
            let destination = try await store.prepareAudio(for: clip.id)
            clip.audio?.duration = try await AudioClipExporter.export(source: recording, destination: destination, start: 0.5, end: 1.25)
            try await store.save(clip)
            try await store.exportArchive(to: root.deletingLastPathComponent().appendingPathComponent("backup.zip"))
        } else {
            let restored = NoteRepository(root: root.deletingLastPathComponent().appendingPathComponent("restored"))
            let result = try await restored.restoreArchive(from: root.deletingLastPathComponent().appendingPathComponent("backup.zip"))
            let notes = try await restored.notes()
            let original = try await store.notes()
            guard result.imported == 2, result.keptBoth == 0, notes == original else {
                throw NSError(domain: "NotesStorageProbe", code: 3)
            }
            guard notes.count == 2,
                  let note = notes.first(where: { $0.sourceNoteID == nil }),
                  let clip = notes.first(where: { $0.sourceNoteID == note.id }),
                  note.body == "Written in the first process",
                  note.transcript?.text == "A locally saved transcript",
                  note.markers.first?.label == "A moment",
                  clip.sourceStart == 0.5,
                  let clipDuration = clip.audio?.duration, abs(clipDuration - 0.75) < 0.1
            else { throw NSError(domain: "NotesStorageProbe", code: 1) }
            let sourceURL = await restored.audioURL(for: note.id)
            guard try Data(contentsOf: sourceURL) == Data(contentsOf: fixture) else {
                throw NSError(domain: "NotesStorageProbe", code: 2)
            }
            let audio: [[String: Any]] = [
                ["path": sourceURL.path, "duration": 4.0],
                ["path": await restored.audioURL(for: clip.id).path, "duration": clipDuration],
            ]
            print(String(decoding: try JSONSerialization.data(withJSONObject: audio), as: UTF8.self))
        }
    }
}
