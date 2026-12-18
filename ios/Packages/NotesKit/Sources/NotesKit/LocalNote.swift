import Foundation

public struct NoteMarker: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var time: TimeInterval
    public var label: String

    public init(time: TimeInterval, label: String, id: UUID = UUID()) {
        self.id = id
        self.time = time
        self.label = label
    }
}

public struct TranscriptSegment: Codable, Equatable, Sendable {
    public var start: TimeInterval
    public var duration: TimeInterval
    public var text: String

    public init(start: TimeInterval, duration: TimeInterval, text: String) {
        self.start = start
        self.duration = duration
        self.text = text
    }
}

public struct NoteTranscript: Codable, Equatable, Sendable {
    public var text: String
    public var segments: [TranscriptSegment]

    public init(text: String, segments: [TranscriptSegment] = []) {
        self.text = text
        self.segments = segments
    }
}

public struct NoteAudio: Codable, Equatable, Sendable {
    public var duration: TimeInterval
    public var waveform: [Float]

    public init(duration: TimeInterval, waveform: [Float] = []) {
        self.duration = duration
        self.waveform = waveform
    }
}

/// Metadata and text only. Audio lives in recording.m4a beside note.json, in Application Support.
public struct LocalNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var body: String
    public var createdAt: Date
    public var updatedAt: Date
    public var audio: NoteAudio?
    public var transcript: NoteTranscript?
    public var markers: [NoteMarker]
    public var sourceNoteID: UUID?
    public var sourceStart: TimeInterval?

    public init(id: UUID = UUID(), title: String, body: String = "", createdAt: Date = .now) {
        self.id = id
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.markers = []
    }

    public var displayTitle: String {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "Untitled note" : value
    }

    public var plainText: String {
        var sections = [displayTitle]
        if !body.isEmpty { sections.append(body) }
        if let transcript, !transcript.text.isEmpty { sections.append("Transcript\n\(transcript.text)") }
        if !markers.isEmpty {
            sections.append("Markers\n" + markers.map { "\(NoteTime.string($0.time)) — \($0.label)" }.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }

    /// A new note with timestamps relative to the selected range. The source is never changed.
    public func clip(title: String, start: TimeInterval, end: TimeInterval) throws -> LocalNote {
        guard let audio, start.isFinite, end.isFinite, start >= 0,
              end <= audio.duration, end - start >= 0.1 else { throw NoteError.invalidClip }
        var result = LocalNote(title: title)
        result.sourceNoteID = id
        result.sourceStart = start
        result.audio = NoteAudio(duration: end - start)
        result.markers = markers.filter { $0.time >= start && $0.time < end }.map {
            NoteMarker(time: $0.time - start, label: $0.label)
        }
        if let transcript, !transcript.segments.isEmpty {
            let segments = transcript.segments.compactMap { segment -> TranscriptSegment? in
                let lower = max(start, segment.start)
                let upper = min(end, segment.start + segment.duration)
                guard upper > lower else { return nil }
                return TranscriptSegment(start: lower - start, duration: upper - lower, text: segment.text)
            }
            result.transcript = NoteTranscript(text: segments.map(\.text).joined(separator: " "), segments: segments)
        }
        if !audio.waveform.isEmpty, audio.duration > 0 {
            let count = audio.waveform.count
            let lower = max(0, min(count - 1, Int(start / audio.duration * Double(count))))
            let upper = max(lower + 1, min(count, Int(ceil(end / audio.duration * Double(count)))))
            result.audio?.waveform = Array(audio.waveform[lower..<upper])
        }
        return result
    }
}

public enum NoteTime {
    public static func string(_ seconds: TimeInterval) -> String {
        let value = seconds.isFinite ? Int(max(0, min(seconds, 31_536_000))) : 0
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

public enum NoteError: LocalizedError, Sendable {
    case invalidClip
    case invalidEndpoint
    case shortcutNameMissing
    case shortcutTooLong
    case deliveryFailed(Int)
    case noResponse

    public var errorDescription: String? {
        switch self {
        case .invalidClip: "Choose at least 0.1 seconds within the recording."
        case .invalidEndpoint: "Use an HTTPS URL, or an HTTP address on your local network, without a username or password in the URL."
        case .shortcutNameMissing: "Enter the exact name of a shortcut in your Shortcuts app."
        case .shortcutTooLong: "This note is too long for a Shortcut URL. Use Share to send it as a text file."
        case .deliveryFailed(let status): "The connection returned HTTP \(status). The note is still saved on your phone."
        case .noResponse: "The connection did not return an HTTP response."
        }
    }
}
