import AVFoundation
import Foundation
import NotesKit
import Observation
import SwiftUI

/// App-owned, so minimizing the recorder or switching tabs cannot release an active audio recorder.
@MainActor @Observable
final class NoteRecordingSession {
    private(set) var recorder = NoteRecorder()
    var title = ""
    var bodyText = ""
    private(set) var draft: LocalNote?
    private(set) var captured: NoteAudio?
    private(set) var busy = false
    var failure: String?
    private var checkpoints: Task<Void, Never>?

    var hasSession: Bool { recorder.isRecording || captured != nil }
    var status: String {
        if captured != nil { return "Ready to save" }
        if recorder.isRecording { return recorder.isPaused ? "Paused" : "Recording" }
        return "Ready to record"
    }

    func start(in notes: NotesModel) async {
        guard !busy, !hasSession, !notes.transferring else { return }
        busy = true
        failure = nil
        defer { busy = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            failure = "Allow microphone access in iPhone Settings to record a voice note."
            return
        }
        do {
            recorder = NoteRecorder()
            var note = LocalNote(title: title.isEmpty ? "Recording \(Date.now.formatted(date: .abbreviated, time: .shortened))" : title)
            note.body = bodyText
            note.audio = NoteAudio(duration: 0)
            let url = try await notes.repository.prepareAudio(for: note.id)
            try await notes.save(note)
            draft = note
            try recorder.start(at: url)
            checkpoints = Task { [weak self, weak notes] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(10)) } catch { break }
                    guard let self, let notes, self.recorder.isRecording else { break }
                    await self.checkpoint(in: notes)
                }
            }
        } catch { failure = error.localizedDescription }
    }

    func checkpoint(in notes: NotesModel) async {
        guard recorder.isRecording, !busy, var note = draft else { return }
        note.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? note.title : title
        note.body = bodyText
        note.markers = recorder.markers
        // Duration zero identifies an unfinished recording, recovered from the audio on the next launch.
        note.audio = NoteAudio(duration: 0, waveform: recorder.waveform)
        do {
            try await notes.save(note)
            if recorder.isRecording, !busy { draft = note }
        }
        catch { failure = "The recording is continuing, but its notes couldn't be saved. \(error.localizedDescription)" }
    }

    func save(in notes: NotesModel) async -> UUID? {
        guard !busy, var note = draft, hasSession else { return nil }
        busy = true
        failure = nil
        checkpoints?.cancel()
        checkpoints = nil
        defer { busy = false }
        if captured == nil { captured = recorder.stop() }
        note.audio = captured
        note.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? note.title : title
        note.body = bodyText
        note.markers = recorder.markers
        do {
            let url = await notes.repository.audioURL(for: note.id)
            let duration = try await AVURLAsset(url: url).load(.duration).seconds
            guard duration.isFinite, duration > 0 else {
                // Keep the draft's written notes on disk, but don't strand the person in an empty audio session.
                captured = nil
                draft = nil
                failure = "No audio was captured. Your written draft is in the library; you can start recording again."
                return nil
            }
            note.audio?.duration = duration
            try await notes.save(note)
            draft = nil
            captured = nil
            title = ""
            bodyText = ""
            return note.id
        } catch {
            failure = "The audio has been captured, but the note couldn't be saved. \(error.localizedDescription)"
            return nil
        }
    }
}

struct ActiveRecordingBar: View {
    @Environment(NotesModel.self) private var notes
    var open: () -> Void

    var body: some View {
        let session = notes.recording
        HStack(spacing: 12) {
            Button(action: open) {
                HStack {
                    Image(systemName: session.recorder.isPaused ? "pause.circle.fill" : "record.circle.fill")
                        .foregroundStyle(session.recorder.isPaused ? Color.secondary : .red)
                    Text(session.status).fontWeight(.semibold)
                    Text(NoteTime.string(session.recorder.elapsed)).monospacedDigit()
                }
                .font(.subheadline)
            }
            .buttonStyle(.plain)
            Spacer()
            if session.recorder.isRecording {
                Button(session.recorder.isPaused ? "Resume" : "Pause", systemImage: session.recorder.isPaused ? "play.fill" : "pause.fill") {
                    session.recorder.togglePause()
                }
                .labelStyle(.iconOnly)
                .disabled(!session.recorder.canResume || session.busy)
            }
            Button("Open recorder", systemImage: "chevron.up", action: open).labelStyle(.iconOnly)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.regularMaterial)
        .accessibilityIdentifier("notes.activeRecording")
    }
}
