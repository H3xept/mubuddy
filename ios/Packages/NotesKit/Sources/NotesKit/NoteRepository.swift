import Foundation

/// Serial, atomic local writes. No account, networking, or automatic delivery is part of this store.
public actor NoteRepository {
    public let root: URL

    public init(root: URL) { self.root = root }

    public func notes() throws -> [LocalNote] {
        try prepare()
        return try readNotes(in: root)
    }

    private func readNotes(in location: URL) throws -> [LocalNote] {
        return try FileManager.default.contentsOfDirectory(at: location, includingPropertiesForKeys: nil)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .compactMap { folder in
                let metadata = folder.appendingPathComponent("note.json")
                guard FileManager.default.fileExists(atPath: metadata.path) else { return nil }
                let note = try JSONDecoder().decode(LocalNote.self, from: Data(contentsOf: metadata))
                guard UUID(uuidString: folder.lastPathComponent) == note.id else { throw NoteArchiveError.invalidArchive }
                return note
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func save(_ note: LocalNote) throws {
        try prepare()
        guard !FileManager.default.fileExists(atPath: trashDirectory.appendingPathComponent(note.id.uuidString).path) else {
            throw NoteArchiveError.missingNote
        }
        let folder = directory(for: note.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(note, to: folder.appendingPathComponent("note.json"))
    }

    public func audioURL(for id: UUID) -> URL {
        directory(for: id).appendingPathComponent("recording.m4a")
    }

    public func connections() throws -> [NoteConnection] {
        let url = root.appendingPathComponent("connections.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([NoteConnection].self, from: Data(contentsOf: url))
    }

    public func saveConnections(_ connections: [NoteConnection]) throws {
        try prepare()
        try write(connections, to: root.appendingPathComponent("connections.json"))
    }

    /// The folder can remain after a failed export, but contains no library entry until save succeeds.
    public func prepareAudio(for id: UUID) throws -> URL {
        try prepare()
        try FileManager.default.createDirectory(at: directory(for: id), withIntermediateDirectories: true)
        return audioURL(for: id)
    }

    public func deletedNotes() throws -> [LocalNote] {
        try prepareTrash()
        return try readNotes(in: trashDirectory)
    }

    public func moveToTrash(_ id: UUID) throws {
        try prepareTrash()
        try FileManager.default.moveItem(at: directory(for: id), to: trashDirectory.appendingPathComponent(id.uuidString))
    }

    public func restoreDeleted(_ id: UUID) throws {
        try prepareTrash()
        // A collision leaves both directories intact. Never replace a note when restoring one.
        try FileManager.default.moveItem(at: trashDirectory.appendingPathComponent(id.uuidString), to: directory(for: id))
    }

    public func deletePermanently(_ id: UUID) throws {
        try FileManager.default.removeItem(at: trashDirectory.appendingPathComponent(id.uuidString))
    }

    private var trashDirectory: URL { root.appendingPathComponent("Trash", isDirectory: true) }

    private func prepareTrash() throws {
        try prepare()
        try FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
    }

    func directory(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var url = root
        var values = URLResourceValues()
        // Notes stay on this device; exporting is an explicit action in the app.
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: root.path)
        #endif
    }

    func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try encoder.encode(value).write(to: url, options: options)
    }
}
