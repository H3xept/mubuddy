import AVFoundation
import Foundation
import Testing
@testable import NotesKit

@Suite struct NoteStorageTests {
    @Test func aSavedRecordingAndItsConnectionsSurviveReopeningTheStore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NoteRepository(root: folder)
        var note = LocalNote(title: "A conversation 你好", body: "Keep this thought.")
        note.audio = NoteAudio(duration: 4, waveform: [0.1, 0.8])
        note.transcript = NoteTranscript(text: "A useful idea.")
        note.markers = [NoteMarker(time: 2, label: "Idea")]
        let audio = try await store.prepareAudio(for: note.id)
        let recording = try Data(contentsOf: recordingFixture())
        try recording.write(to: audio)
        try await store.save(note)
        let connection = NoteConnection(name: "My server", kind: .webhook, destination: "http://192.168.1.2:8000/notes")
        try await store.saveConnections([connection])

        let reopened = NoteRepository(root: folder)
        #expect(try await reopened.notes() == [note])
        #expect(try await reopened.connections() == [connection])
        let reopenedAudio = await reopened.audioURL(for: note.id)
        #expect(try Data(contentsOf: reopenedAudio) == recording)
        try expectPlayableAudio(at: reopenedAudio, duration: 4)
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func aCorruptNoteIsReportedRatherThanSilentlyReplacingTheLibrary() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NoteRepository(root: folder)
        let note = LocalNote(title: "Still here")
        try await store.save(note)
        let metadata = folder.appendingPathComponent(note.id.uuidString).appendingPathComponent("note.json")
        try Data("broken".utf8).write(to: metadata)
        await #expect(throws: (any Error).self) { try await store.notes() }
        #expect(try Data(contentsOf: metadata) == Data("broken".utf8))
    }
}

@Suite struct NoteClipTests {
    @Test func aClipRetimesOnlyTheSelectedTranscriptAndMarkersAndPreservesItsSource() throws {
        var original = LocalNote(title: "Meeting", body: "Full meeting notes")
        original.audio = NoteAudio(duration: 5, waveform: [0.1, 0.2, 0.3, 0.4, 0.5])
        original.transcript = NoteTranscript(text: "before selected after", segments: [
            TranscriptSegment(start: 0, duration: 1, text: "before"),
            TranscriptSegment(start: 1, duration: 2, text: "selected"),
            TranscriptSegment(start: 3, duration: 2, text: "after"),
        ])
        original.markers = [NoteMarker(time: 0.5, label: "Before"), NoteMarker(time: 2, label: "Inside"), NoteMarker(time: 3, label: "End")]
        let clip = try original.clip(title: "The idea", start: 1, end: 3)
        #expect(clip.id != original.id)
        #expect(clip.sourceNoteID == original.id)
        #expect(clip.sourceStart == 1)
        #expect(clip.audio?.duration == 2)
        #expect(clip.audio?.waveform == [0.2, 0.3])
        #expect(clip.transcript?.text == "selected")
        #expect(clip.transcript?.segments.first?.start == 0)
        #expect(clip.markers.map(\.label) == ["Inside"])
        #expect(clip.markers.first?.time == 1)
        #expect(original.audio?.duration == 5)
        #expect(original.transcript?.text == "before selected after")
    }

    @Test func invalidAndNonfiniteRangesCannotCreateAClip() {
        var note = LocalNote(title: "Audio")
        note.audio = NoteAudio(duration: 10)
        for (start, end): (Double, Double) in [(-1, 2), (3, 2), (0, 11), (2, 2.01), (.nan, 5), (0, .infinity)] {
            #expect(throws: NoteError.self) { try note.clip(title: "Bad range", start: start, end: end) }
        }
    }

    @Test func exportingAClipCreatesPlayableAudioWithoutChangingTheOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.m4a")
        let destination = root.appendingPathComponent("clip.m4a")
        // The real recorder saves AAC/M4A. This generated tone exercises that exact container and codec.
        try FileManager.default.copyItem(at: recordingFixture(), to: source)
        let before = try Data(contentsOf: source)
        let duration = try await AudioClipExporter.export(source: source, destination: destination, start: 0.5, end: 1.25)
        #expect(abs(duration - 0.75) < 0.1)
        try expectPlayableAudio(at: destination, duration: 0.75)
        #expect(try Data(contentsOf: source) == before)
        #expect(FileManager.default.fileExists(atPath: destination.path))
        let exported = try Data(contentsOf: destination)
        await #expect(throws: CocoaError.self) {
            try await AudioClipExporter.export(source: source, destination: destination, start: 1, end: 2)
        }
        #expect(try Data(contentsOf: destination) == exported)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["clip.m4a", "source.m4a"])
    }
}

private func recordingFixture() throws -> URL {
    try #require(Bundle.module.url(forResource: "recording", withExtension: "m4a", subdirectory: "Fixtures"))
}

private func expectPlayableAudio(at url: URL, duration: Double) throws {
    let audio = try AVAudioFile(forReading: url)
    #expect(abs(Double(audio.length) / audio.processingFormat.sampleRate - duration) < 0.1)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4096))
    do { try audio.read(into: buffer) }
    catch {
        #if os(macOS)
        let native = error as NSError
        guard native.domain == "com.apple.coreaudio.avfaudio", native.code == 1_718_449_215 else { throw error }
        // Some agent sessions cannot register Apple's AAC decoder. Still decode the actual exported bitstream;
        // never skip the check or replace it with a file-exists assertion. Device playback remains a separate check.
        try expectIndependentAACDecode(url, nativeError: error)
        return
        #else
        throw error
        #endif
    }
    #expect(buffer.frameLength > 0)
    let samples = try #require(buffer.floatChannelData?[0])
    #expect((0..<Int(buffer.frameLength)).contains { abs(samples[$0]) > 0.001 })
}

#if os(macOS)
private func expectIndependentAACDecode(_ url: URL, nativeError: any Error) throws {
    let paths = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
    guard let executable = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { throw nativeError }
    let decoder = Process()
    let output = Pipe()
    decoder.executableURL = URL(fileURLWithPath: executable)
    decoder.arguments = ["-v", "error", "-i", url.path, "-t", "0.05", "-ac", "1", "-f", "f32le", "pipe:1"]
    decoder.standardOutput = output
    try decoder.run()
    let pcm = output.fileHandleForReading.readDataToEndOfFile()
    decoder.waitUntilExit()
    #expect(decoder.terminationStatus == 0)
    #expect(pcm.count >= 4)
    #expect(pcm.withUnsafeBytes { bytes in
        stride(from: 0, through: max(-1, bytes.count - 4), by: 4).contains {
            abs(bytes.loadUnaligned(fromByteOffset: $0, as: Float.self)) > 0.001
        }
    })
    print("Audio bitstream decoded with FFmpeg; this session's native AAC decoder is unavailable (fmt?).")
}
#endif

@Suite struct NoteConnectionTests {
    @Test func cleartextConnectionsAreLimitedToLocalAddresses() {
        for address in ["https://example.com/notes", "http://localhost:8000", "http://server.local/notes",
                        "http://10.0.0.1", "http://172.16.1.2", "http://192.168.1.5", "http://[::1]:8000", "http://[fd00::1]"] {
            #expect(throws: Never.self) { try NoteConnection(name: "Local", kind: .webhook, destination: address).validate() }
        }
        for address in ["http://example.com", "file:///etc/passwd", "ftp://example.com", "https://user:pass@example.com",
                        "http://localhost.evil.test", "http://10.foo.0.1.2", "http://172.32.0.1", "https://example.com/#fragment"] {
            #expect(throws: NoteError.self) { try NoteConnection(name: "Bad", kind: .webhook, destination: address).validate() }
        }
    }

    @Test func webhookPayloadContainsTheSelectedNoteAndKeepsTheKeyOutOfItsBodyAndConfiguration() throws {
        let note = LocalNote(title: "Selected note", body: "Only this note")
        let connection = NoteConnection(name: "Workspace", kind: .webhook, destination: "https://example.com/notes")
        let request = try NoteDelivery().request(note: note, connection: connection, token: "test-secret")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret")
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let payloadNote = try #require(json["note"] as? [String: Any])
        #expect(json["event"] as? String == "note.send")
        #expect(payloadNote["body"] as? String == "Only this note")
        #expect(!String(decoding: body, as: UTF8.self).contains("test-secret"))
        #expect(!String(decoding: try JSONEncoder().encode(connection), as: UTF8.self).contains("test-secret"))
    }

    @Test func shortcutInputRoundTripsUnicodeAndURLSyntaxWithoutChangingTheDestination() throws {
        let connection = NoteConnection(name: "Notes", kind: .shortcut, destination: "Save & organize 你好")
        let text = "An idea? #notes & another = yes\n你好 👋"
        let url = try connection.shortcutURL(text: text)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "shortcuts")
        #expect(components.host == "run-shortcut")
        #expect(components.queryItems?.first { $0.name == "name" }?.value == connection.destination)
        #expect(components.queryItems?.first { $0.name == "text" }?.value == text)
        #expect(throws: NoteError.self) { try connection.shortcutURL(text: String(repeating: "你好", count: 10_000)) }
    }
}
