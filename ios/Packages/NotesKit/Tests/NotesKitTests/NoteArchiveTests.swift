import Foundation
import Testing
import ZIPFoundation
@testable import NotesKit

@Suite struct NoteArchiveTests {
    @Test func aWholeLibraryRoundTripsOriginalAudioMetadataAndUntranscribedNotes() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = NoteRepository(root: root.appendingPathComponent("source"))
        let (note, clip, written) = try await fixture(in: source)
        let zip = root.appendingPathComponent("backup.zip")
        try await source.exportArchive(to: zip)
        let archive = try Archive(url: zip, accessMode: .read)
        #expect(archive["notes/\(note.id)/recording.m4a"] != nil)
        #expect(archive["notes/\(written.id)/note.txt"] != nil)
        #expect(!archive.contains { $0.path.contains("connections") })
        let destination = NoteRepository(root: root.appendingPathComponent("restored"))
        let result = try await destination.restoreArchive(from: zip)
        #expect(result.imported == 3)
        #expect(result.keptBoth == 0)
        #expect(Set(try await destination.notes().map(\.id)) == Set([note.id, clip.id, written.id]))
        for original in [note, clip, written] {
            #expect(try await destination.notes().first { $0.id == original.id } == original)
            if original.audio != nil {
                let restoredAudio = await destination.audioURL(for: original.id)
                let sourceAudio = await source.audioURL(for: original.id)
                #expect(try Data(contentsOf: restoredAudio) == Data(contentsOf: sourceAudio))
            }
        }
    }

    @Test func restoreKeepsBothConflictsAndRemapsImportedClipLinks() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteRepository(root: root.appendingPathComponent("library"))
        let (note, clip, _) = try await fixture(in: store)
        let zip = root.appendingPathComponent("backup.zip")
        try await store.exportArchive(to: zip)
        let result = try await store.restoreArchive(from: zip)
        let notes = try await store.notes()
        #expect(result.imported == 3 && result.keptBoth == 3)
        #expect(notes.count == 6)
        #expect(notes.first { $0.id == note.id } == note)
        #expect(notes.first { $0.id == clip.id } == clip)
        let restoredOriginal = try #require(notes.first { $0.title == note.title && $0.id != note.id })
        let restoredClip = try #require(notes.first { $0.title == clip.title && $0.id != clip.id })
        #expect(restoredClip.sourceNoteID == restoredOriginal.id)
        #expect(restoredClip.sourceStart == clip.sourceStart)
    }

    @Test func singleNoteExportsOnlyTheSelectionAndNeverReplacesAnExport() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteRepository(root: root.appendingPathComponent("library"))
        let (note, _, _) = try await fixture(in: store)
        let zip = root.appendingPathComponent("backup.zip")
        try await store.exportArchive(noteIDs: [note.id], to: zip)
        let before = try Data(contentsOf: zip)
        await #expect(throws: (any Error).self) { try await store.exportArchive(to: zip) }
        #expect(try Data(contentsOf: zip) == before)
        let restored = NoteRepository(root: root.appendingPathComponent("restored"))
        #expect(try await restored.restoreArchive(from: zip).imported == 1)
        #expect(try await restored.notes() == [note])
    }

    @Test func missingAudioFailsWithoutPublishingABackup() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteRepository(root: root.appendingPathComponent("library"))
        var note = LocalNote(title: "Missing audio")
        note.audio = NoteAudio(duration: 2)
        try await store.save(note)
        let zip = root.appendingPathComponent("backup.zip")
        await #expect(throws: (any Error).self) { try await store.exportArchive(to: zip) }
        #expect(!FileManager.default.fileExists(atPath: zip.path))
        #expect(try await store.notes() == [note])
    }

    @Test func pathTraversalAndSymlinksAreRejectedBeforeChangingTheLibrary() async throws {
        for kind in [Entry.EntryType.file, .symlink] {
            let root = try temporaryFolder()
            defer { try? FileManager.default.removeItem(at: root) }
            let store = NoteRepository(root: root.appendingPathComponent("library"))
            let existing = LocalNote(title: "Keep me")
            try await store.save(existing)
            let zip = root.appendingPathComponent("bad.zip")
            let archive = try Archive(url: zip, accessMode: .create)
            try add(Data("outside".utf8), path: kind == .file ? "../escaped" : "link", type: kind, to: archive)
            await #expect(throws: (any Error).self) { try await store.restoreArchive(from: zip) }
            #expect(try await store.notes() == [existing])
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("escaped").path))
        }
    }

    @Test func incompleteArchiveRollsBackAllStagedNotes() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteRepository(root: root.appendingPathComponent("library"))
        let first = LocalNote(title: "Valid first note")
        let second = LocalNote(title: "Missing second note")
        let zip = root.appendingPathComponent("partial.zip")
        let archive = try Archive(url: zip, accessMode: .create)
        let manifest: [String: Any] = ["format": "hidphone-notes", "version": 1, "noteIDs": [first.id.uuidString, second.id.uuidString]]
        try add(JSONSerialization.data(withJSONObject: manifest), path: "manifest.json", to: archive)
        try add(JSONEncoder().encode(first), path: "notes/\(first.id)/note.json", to: archive)
        await #expect(throws: (any Error).self) { try await store.restoreArchive(from: zip) }
        #expect(try await store.notes().isEmpty)
    }

    @Test func checksumCorruptionIsRejectedBeforeImport() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = NoteRepository(root: root.appendingPathComponent("source"))
        let note = LocalNote(title: "A checksum test with a distinctive title")
        try await source.save(note)
        let zip = root.appendingPathComponent("backup.zip")
        try await source.exportArchive(to: zip)
        var bytes = try Data(contentsOf: zip)
        let range = try #require(bytes.range(of: Data(note.title.utf8)))
        bytes[range.lowerBound] = 66
        try bytes.write(to: zip)
        let destination = NoteRepository(root: root.appendingPathComponent("destination"))
        await #expect(throws: (any Error).self) { try await destination.restoreArchive(from: zip) }
        #expect(try await destination.notes().isEmpty)
    }

    @Test func deletionIsRecoverableAndBackupConflictsDoNotBlockTrashRestoration() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteRepository(root: root.appendingPathComponent("library"))
        let (note, _, _) = try await fixture(in: store)
        let audio = try Data(contentsOf: await store.audioURL(for: note.id))
        let zip = root.appendingPathComponent("backup.zip")
        try await store.exportArchive(noteIDs: [note.id], to: zip)
        try await store.moveToTrash(note.id)
        #expect(try await store.notes().count == 2)
        #expect(try await store.deletedNotes() == [note])
        await #expect(throws: (any Error).self) { try await store.save(note) }
        #expect(try await store.restoreArchive(from: zip).keptBoth == 1)
        try await store.restoreDeleted(note.id)
        #expect(try await store.deletedNotes().isEmpty)
        #expect(try await store.notes().count == 4)
        #expect(try Data(contentsOf: await store.audioURL(for: note.id)) == audio)
        try await store.moveToTrash(note.id)
        try await store.deletePermanently(note.id)
        #expect(try await store.deletedNotes().isEmpty)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveTests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func fixture(in store: NoteRepository) async throws -> (LocalNote, LocalNote, LocalNote) {
        var note = LocalNote(title: "Original 你好", body: "Untranscribed original")
        note.audio = NoteAudio(duration: 4, waveform: [0.2, 0.8])
        note.markers = [NoteMarker(time: 1.2, label: "Useful")]
        let fixture = Bundle.module.url(forResource: "recording", withExtension: "m4a", subdirectory: "Fixtures")!
        try FileManager.default.copyItem(at: fixture, to: await store.prepareAudio(for: note.id))
        try await store.save(note)
        var clip = try note.clip(title: "Clip", start: 1, end: 2)
        clip.transcript = NoteTranscript(text: "A segment", segments: [TranscriptSegment(start: 0.1, duration: 0.5, text: "A segment")])
        try FileManager.default.copyItem(at: fixture, to: await store.prepareAudio(for: clip.id))
        try await store.save(clip)
        let written = LocalNote(title: "Written note", body: "No audio required")
        try await store.save(written)
        return (note, clip, written)
    }

    private func add(_ data: Data, path: String, type: Entry.EntryType = .file, to archive: Archive) throws {
        try archive.addEntry(with: path, type: type, uncompressedSize: Int64(data.count)) { position, size in
            data.subdata(in: Int(position)..<min(data.count, Int(position) + size))
        }
    }
}
