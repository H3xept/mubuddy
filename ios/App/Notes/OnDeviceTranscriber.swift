import Foundation
import NotesKit
import Speech

@MainActor
enum OnDeviceTranscriber {
    static func transcribe(_ url: URL) async throws -> NoteTranscript {
        let allowed = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard allowed else { throw RecordingFailure("Allow speech recognition in iPhone Settings to create a transcript.") }
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.supportsOnDeviceRecognition else {
            throw RecordingFailure("On-device transcription is unavailable for this language on this iPhone. You can still play, clip, and write notes about the recording.")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let job = RecognitionJob(recognizer: recognizer)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                job.continuation = continuation
                job.task = recognizer.recognitionTask(with: request) { result, error in
                    // Only Sendable value types leave Speech's callback queue.
                    let transcript = result.flatMap { result -> NoteTranscript? in
                        guard result.isFinal else { return nil }
                        return NoteTranscript(
                            text: result.bestTranscription.formattedString,
                            segments: result.bestTranscription.segments.map {
                                TranscriptSegment(start: $0.timestamp, duration: $0.duration, text: $0.substring)
                            })
                    }
                    let failed = error != nil
                    Task { @MainActor in
                        if let transcript { job.finish(.success(transcript)) }
                        else if failed { job.finish(.failure(RecordingFailure("On-device transcription could not finish. The recording is saved; you can try again."))) }
                    }
                }
                job.timeout = Task {
                    do { try await Task.sleep(for: .seconds(120)) } catch { return }
                    job.finish(.failure(RecordingFailure("On-device transcription timed out. Try a shorter clip of this recording.")))
                }
            }
        } onCancel: {
            Task { @MainActor in job.finish(.failure(CancellationError())) }
        }
    }
}

@MainActor
private final class RecognitionJob {
    let recognizer: SFSpeechRecognizer
    var continuation: CheckedContinuation<NoteTranscript, any Error>?
    var task: SFSpeechRecognitionTask?
    var timeout: Task<Void, Never>?

    init(recognizer: SFSpeechRecognizer) { self.recognizer = recognizer }

    func finish(_ result: Result<NoteTranscript, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        task?.cancel()
        task = nil
        continuation.resume(with: result)
    }
}
