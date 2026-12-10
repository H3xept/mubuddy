import Foundation
import ZIPFoundation

public enum NoteArchiveError: LocalizedError, Sendable {
    case invalidArchive, unsupportedVersion, missingAudio, tooLarge, missingNote

    public var errorDescription: String? {
        switch self {
        case .invalidArchive: "This is not a valid notes backup. Your existing library has not been replaced."
        case .unsupportedVersion: "This backup uses a newer format. Update the app before restoring it."
        case .missingAudio: "A recording is missing. The backup was not created."
        case .tooLarge: "This backup exceeds the supported size or file count. Export smaller selections instead."
        case .missingNote: "A selected note is no longer in the library. Try again."
        }
    }
}

public struct NoteRestoreResult: Equatable, Sendable {
    public let imported: Int
    public let keptBoth: Int
}

private struct NoteArchiveManifest: Codable {
    let format: String
    let version: Int
    let noteIDs: [UUID]
}

extension NoteRepository {
    /// Streams media into a standard ZIP; never overwrites an existing export.
    /// A nil selection exports the active library. Deleted notes and connection secrets are excluded.
    public func exportArchive(noteIDs: [UUID]? = nil, to destination: URL) throws {
        let all = try notes()
        let selected: [LocalNote]
        if let noteIDs {
            let requested = Set(noteIDs)
            selected = all.filter { requested.contains($0.id) }
            guard requested.count == selected.count else { throw NoteArchiveError.missingNote }
        } else { selected = all }
        let manager = FileManager.default
        guard !manager.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        let work = manager.temporaryDirectory.appendingPathComponent("NotesExport-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }
        let zip = work.appendingPathComponent("notes.zip")
        let archive = try Archive(url: zip, accessMode: .create)
        let manifest = NoteArchiveManifest(format: "hidphone-notes", version: 1, noteIDs: selected.map(\.id))
        try write(manifest, to: work.appendingPathComponent("manifest.json"))
        try archive.addEntry(with: "manifest.json", relativeTo: work)
        try Data(Self.archiveReadme.utf8).write(to: work.appendingPathComponent("README.txt"))
        try archive.addEntry(with: "README.txt", relativeTo: work)
        for note in selected {
            try Task.checkCancellation()
            let prefix = "notes/\(note.id.uuidString)/"
            let metadata = work.appendingPathComponent("note.json")
            try write(note, to: metadata)
            try archive.addEntry(with: prefix + "note.json", fileURL: metadata)
            let text = work.appendingPathComponent("note.txt")
            try Data(note.plainText.utf8).write(to: text)
            try archive.addEntry(with: prefix + "note.txt", fileURL: text)
            if note.audio != nil {
                let audio = audioURL(for: note.id)
                guard try audio.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw NoteArchiveError.missingAudio
                }
                try archive.addEntry(with: prefix + "recording.m4a", fileURL: audio)
            }
        }
        var total: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            guard count <= 100_000, entry.uncompressedSize <= 64 * 1024 * 1024 * 1024 - total else {
                throw NoteArchiveError.tooLarge
            }
            if !entry.path.hasSuffix(".m4a"), entry.uncompressedSize > 16 * 1024 * 1024 {
                throw NoteArchiveError.tooLarge
            }
            total += entry.uncompressedSize
        }
        // Same-filesystem export destination is not required. copyItem refuses to replace an existing file.
        try manager.copyItem(at: zip, to: destination)
    }

    /// Validate and stage every entry before publishing any note. Collisions get fresh IDs, including clip links.
    public func restoreArchive(from source: URL) throws -> NoteRestoreResult {
        try prepare()
        let manager = FileManager.default
        let work = root.appendingPathComponent(".restore-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }
        let archive = try Archive(url: source, accessMode: .read)
        var entries: [String: Entry] = [:]
        var total: UInt64 = 0
        for entry in archive {
            try Task.checkCancellation()
            guard entries.count < 100_000 else { throw NoteArchiveError.tooLarge }
            let path = entry.path
            guard !path.contains("\\"), !path.contains("\0"), !path.hasPrefix("/"),
                  !path.split(separator: "/", omittingEmptySubsequences: false).contains(".."),
                  entries[path] == nil, entry.type == .file else { throw NoteArchiveError.invalidArchive }
            guard entry.uncompressedSize <= 64 * 1024 * 1024 * 1024 - total else { throw NoteArchiveError.tooLarge }
            total += entry.uncompressedSize
            entries[path] = entry
        }
        guard let manifestEntry = entries["manifest.json"] else { throw NoteArchiveError.invalidArchive }
        let manifestURL = work.appendingPathComponent("manifest.json")
        try extractMetadata(manifestEntry, archive: archive, to: manifestURL)
        let manifest = try JSONDecoder().decode(NoteArchiveManifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.format == "hidphone-notes" else { throw NoteArchiveError.invalidArchive }
        guard manifest.version == 1 else { throw NoteArchiveError.unsupportedVersion }
        guard Set(manifest.noteIDs).count == manifest.noteIDs.count else { throw NoteArchiveError.invalidArchive }
        var allowed: Set<String> = ["manifest.json", "README.txt"]
        var staged: [LocalNote] = []
        var remapped: [UUID: UUID] = [:]
        var reserved = Set(try notes().map(\.id))
        // Deleted IDs also stay reserved so restoring a backup cannot prevent a later trash restore.
        reserved.formUnion(try deletedNotes().map(\.id))
        for id in manifest.noteIDs {
            let prefix = "notes/\(id.uuidString)/"
            allowed.formUnion([prefix + "note.json", prefix + "note.txt", prefix + "recording.m4a"])
            guard let metadata = entries[prefix + "note.json"] else { throw NoteArchiveError.invalidArchive }
            let folder = work.appendingPathComponent(id.uuidString, isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            let json = folder.appendingPathComponent("note.json")
            try extractMetadata(metadata, archive: archive, to: json)
            let note = try JSONDecoder().decode(LocalNote.self, from: Data(contentsOf: json))
            guard note.id == id, validMetadata(note) else { throw NoteArchiveError.invalidArchive }
            if let audio = entries[prefix + "recording.m4a"] {
                guard note.audio != nil else { throw NoteArchiveError.invalidArchive }
                try extract(audio, archive: archive, to: folder.appendingPathComponent("recording.m4a"))
            } else if note.audio != nil { throw NoteArchiveError.invalidArchive }
            if let text = entries[prefix + "note.txt"] {
                try extractMetadata(text, archive: archive, to: folder.appendingPathComponent("note.txt"))
            }
            var target = id
            while true {
                let occupied = manager.fileExists(atPath: directory(for: target).path)
                if !reserved.contains(target) && !occupied { break }
                target = UUID()
            }
            reserved.insert(target)
            if target != id { remapped[id] = target }
            staged.append(note)
        }
        guard Set(entries.keys).isSubset(of: allowed) else { throw NoteArchiveError.invalidArchive }
        if let readme = entries["README.txt"] {
            try extractMetadata(readme, archive: archive, to: work.appendingPathComponent("README.txt"))
        }
        for index in staged.indices {
            let oldID = staged[index].id
            staged[index].id = remapped[oldID] ?? oldID
            if let sourceID = staged[index].sourceNoteID, let replacement = remapped[sourceID] {
                staged[index].sourceNoteID = replacement
            }
            try write(staged[index], to: work.appendingPathComponent(oldID.uuidString).appendingPathComponent("note.json"))
        }
        try Task.checkCancellation()
        var published: [URL] = []
        do {
            for (oldID, note) in zip(manifest.noteIDs, staged) {
                let target = directory(for: note.id)
                try manager.moveItem(at: work.appendingPathComponent(oldID.uuidString), to: target)
                published.append(target)
            }
        } catch {
            // These are only newly imported files. Existing library entries are never touched.
            for url in published { try? manager.removeItem(at: url) }
            throw error
        }
        return NoteRestoreResult(imported: staged.count, keptBoth: remapped.count)
    }

    private func extractMetadata(_ entry: Entry, archive: Archive, to url: URL) throws {
        guard entry.uncompressedSize <= 16 * 1024 * 1024 else { throw NoteArchiveError.tooLarge }
        try extract(entry, archive: archive, to: url)
    }

    private func validMetadata(_ note: LocalNote) -> Bool {
        if !note.createdAt.timeIntervalSinceReferenceDate.isFinite || !note.updatedAt.timeIntervalSinceReferenceDate.isFinite { return false }
        if let audio = note.audio {
            guard audio.duration.isFinite, audio.duration >= 0,
                  audio.waveform.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return false }
        }
        if let start = note.sourceStart, !start.isFinite || start < 0 { return false }
        guard note.markers.allSatisfy({ $0.time.isFinite && $0.time >= 0 }) else { return false }
        return note.transcript?.segments.allSatisfy {
            $0.start.isFinite && $0.start >= 0 && $0.duration.isFinite && $0.duration >= 0
        } ?? true
    }

    private func extract(_ entry: Entry, archive: Archive, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        var count: UInt64 = 0
        let checksum = try archive.extract(entry) { data in
            try Task.checkCancellation()
            guard UInt64(data.count) <= entry.uncompressedSize - count else { throw NoteArchiveError.invalidArchive }
            count += UInt64(data.count)
            try file.write(contentsOf: data)
        }
        guard checksum == entry.checksum, count == entry.uncompressedSize else { throw NoteArchiveError.invalidArchive }
    }

    private static let archiveReadme = """
    HIDPhone notes backup, version 1

    This is a standard ZIP archive. Open it with any ZIP tool; no HIDPhone account or model is needed.
    manifest.json lists all note IDs. Each notes/<UUID>/ directory contains:
      note.json: complete structured metadata (UTF-8 JSON)
      note.txt: readable title, written text, transcript and markers
      recording.m4a: original AAC audio, when the note has audio

    createdAt and updatedAt are seconds since 2001-01-01T00:00:00Z (Apple's reference date).
    Transcript start/duration, marker time, sourceStart and audio duration are seconds.
    sourceNoteID and sourceStart link a clip to its original note and position.
    A single-note export may refer to a source note not included in the archive.
    Authentication secrets, connection settings, and Recently Deleted are excluded.

    Restoring adds notes. Existing IDs are kept as separate copies with fresh IDs; links between
    imported clips and their imported originals are updated together. Existing notes are never replaced.
    Keep backups somewhere you control. The local library is removed if you uninstall the app.
    """
}
