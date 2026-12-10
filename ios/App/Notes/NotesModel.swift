import AVFoundation
import Foundation
import NotesKit
import Observation
import Security

@MainActor @Observable
final class NotesModel {
    private(set) var notes: [LocalNote] = []
    private(set) var connections: [NoteConnection] = []
    private(set) var deleted: [LocalNote] = []
    private(set) var transferring = false
    private(set) var loaded = false
    private var loading = false
    private var connectionRevision = 0
    var failure: String?
    let recording = NoteRecordingSession()
    var recorderPresented = false
    let repository: NoteRepository

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notes", isDirectory: true)
    }

    init() {
        repository = NoteRepository(root: Self.directory)
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let revision = connectionRevision
        do {
            var persisted = try await repository.notes()
            // A note is persisted before recording starts. Recover a finalized file after an interrupted app session.
            for index in persisted.indices where persisted[index].audio?.duration == 0 {
                let url = await repository.audioURL(for: persisted[index].id)
                if FileManager.default.fileExists(atPath: url.path),
                   let duration = try? await AVURLAsset(url: url).load(.duration).seconds,
                   duration.isFinite, duration > 0 {
                    persisted[index].audio?.duration = duration
                    try await repository.save(persisted[index])
                }
            }
            let destinations = try await repository.connections()
            // Foreground refreshes can overlap an editor or a completed recording.
            var merged = persisted.reduce(into: [UUID: LocalNote]()) { $0[$1.id] = $1 }
            for current in notes where merged[current.id].map({ $0.updatedAt < current.updatedAt }) ?? true {
                merged[current.id] = current
            }
            notes = merged.values.sorted { $0.createdAt > $1.createdAt }
            if revision == connectionRevision { connections = destinations }
            loaded = true
        } catch { failure = error.localizedDescription }
    }

    func note(_ id: UUID) -> LocalNote? { notes.first { $0.id == id } }

    func save(_ value: LocalNote) async throws {
        var note = value
        note.updatedAt = .now
        try await repository.save(note)
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            if notes[index].updatedAt <= note.updatedAt { notes[index] = note }
        } else {
            notes.insert(note, at: 0)
        }
    }

    func saveConnection(_ connection: NoteConnection, token: String) async throws {
        try connection.validate()
        // A failed Keychain write leaves the editor open, with the user's draft intact.
        try ConnectionSecrets.set(token, id: connection.id)
        var updated = connections
        if let index = updated.firstIndex(where: { $0.id == connection.id }) { updated[index] = connection }
        else { updated.append(connection) }
        try await repository.saveConnections(updated)
        connectionRevision += 1
        connections = updated
    }

    func removeConnection(_ connection: NoteConnection) async throws {
        let updated = connections.filter { $0.id != connection.id }
        try await repository.saveConnections(updated)
        connectionRevision += 1
        connections = updated
        try ConnectionSecrets.set("", id: connection.id)
    }

    func clip(_ note: LocalNote, title: String, start: TimeInterval, end: TimeInterval) async throws -> LocalNote {
        var clip = try note.clip(title: title, start: start, end: end)
        let source = await repository.audioURL(for: note.id)
        let destination = try await repository.prepareAudio(for: clip.id)
        clip.audio?.duration = try await AudioClipExporter.export(source: source, destination: destination, start: start, end: end)
        try await save(clip)
        return clip
    }

    func textFile(for note: LocalNote) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NoteExports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("note-\(note.id.uuidString).txt")
        try Data(note.plainText.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return file
    }

    func metadataFile(for note: LocalNote) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NoteExports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("note-\(note.id.uuidString).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(note).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return file
    }

    func export(noteIDs: [UUID]? = nil) async throws -> URL {
        guard !recording.hasSession, !recording.busy, !transferring else { throw DataBusy() }
        transferring = true
        defer { transferring = false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NoteExports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Notes-\(UUID()).zip")
        try await repository.exportArchive(noteIDs: noteIDs, to: file)
        return file
    }

    func restore(from url: URL) async throws -> NoteRestoreResult {
        guard !recording.hasSession, !recording.busy, !transferring else { throw DataBusy() }
        transferring = true
        defer { transferring = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let result = try await repository.restoreArchive(from: url)
        await load()
        return result
    }

    func trash(_ id: UUID) async throws {
        guard !recording.hasSession, !recording.busy, !transferring else { throw DataBusy() }
        try await repository.moveToTrash(id)
        notes.removeAll { $0.id == id }
        try await loadDeleted()
    }

    func loadDeleted() async throws { deleted = try await repository.deletedNotes() }

    func restoreDeleted(_ id: UUID) async throws {
        guard !transferring else { throw DataBusy() }
        try await repository.restoreDeleted(id)
        try await loadDeleted()
        await load()
    }

    func deletePermanently(_ id: UUID) async throws {
        guard !transferring else { throw DataBusy() }
        try await repository.deletePermanently(id)
        try await loadDeleted()
    }

    private struct DataBusy: LocalizedError {
        var errorDescription: String? { "Finish saving your recording or transferring your library, then try again." }
    }
}

enum ConnectionSecrets {
    private static let service = "com.leonardocascianelli.hidphone.note-connection"

    static func token(id: UUID) throws -> String {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query(id).merging([kSecReturnData: true]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data else { throw SecretFailure() }
        return String(decoding: data, as: UTF8.self)
    }

    static func set(_ token: String, id: UUID) throws {
        let item = query(id) as CFDictionary
        if token.isEmpty {
            let status = SecItemDelete(item)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretFailure() }
            return
        }
        let attributes: [CFString: Any] = [
            kSecValueData: Data(token.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(item, attributes as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query(id).merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess else { throw SecretFailure() }
        } else if status != errSecSuccess { throw SecretFailure() }
    }

    private static func query(_ id: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString]
    }

    private struct SecretFailure: LocalizedError {
        var errorDescription: String? { "The iPhone's Keychain is unavailable. Unlock the phone and try again." }
    }
}
