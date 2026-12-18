import AVFoundation
import NotesKit
import SwiftUI

struct NoteRecordingView: View {
    @Environment(NotesModel.self) private var notes
    @Environment(\.dismiss) private var dismiss
    var onSave: (UUID) -> Void
    @State private var attemptedStart = false

    private var recorder: NoteRecorder { notes.recording.recorder }

    var body: some View {
        @Bindable var session = notes.recording
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Label(session.status,
                              systemImage: recorder.isRecording && !recorder.isPaused ? "record.circle.fill" : "mic")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(recorder.isRecording && !recorder.isPaused ? Color.red : Color.secondary)
                        Text(NoteTime.string(recorder.elapsed)).font(.system(size: 58, weight: .light, design: .rounded))
                            .monospacedDigit().contentTransition(.numericText())
                    }
                    .padding(.top, 20)
                    NoteWaveform(samples: recorder.waveform)
                    TextField("Give it a title", text: $session.title).font(.title2.weight(.semibold))
                    TextField("Jot down a thought while you record…", text: $session.bodyText, axis: .vertical)
                        .lineLimit(4...10)
                    if recorder.isRecording {
                        HStack(spacing: 16) {
                            Button(recorder.isPaused ? "Resume" : "Pause", systemImage: recorder.isPaused ? "play.fill" : "pause.fill") {
                                recorder.togglePause()
                            }
                            .disabled(!recorder.canResume || session.busy)
                            Button("Mark moment", systemImage: "bookmark") { recorder.mark() }
                        }
                        .buttonStyle(.bordered)
                        ForEach(recorder.markers) { marker in
                            HStack {
                                Label(marker.label, systemImage: "bookmark.fill")
                                Spacer()
                                Text(NoteTime.string(marker.time)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                    if let message = session.failure ?? recorder.failure { Text(message).font(.callout).foregroundStyle(.red) }
                    Button {
                        Task {
                            if session.hasSession {
                                if let id = await session.save(in: notes) { onSave(id) }
                            } else { await session.start(in: notes) }
                        }
                    } label: {
                        Label(session.busy ? "Please wait…" : (session.captured != nil ? "Retry save" : (recorder.isRecording ? "Stop & save" : "Start recording")),
                              systemImage: session.hasSession ? "stop.fill" : "mic.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent).tint(.indigo)
                    .disabled(session.busy || (recorder.isRecording && recorder.canResume && recorder.elapsed < 0.1))
                    .accessibilityIdentifier("notes.recording.primary")
                    Text("Audio is saved on this iPhone. Add a transcript from the saved recording.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .navigationTitle("Record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.hasSession ? "Minimize" : "Close") { dismiss() }.disabled(session.busy)
                }
            }
            .interactiveDismissDisabled(session.busy)
            .task {
                guard !attemptedStart else { return }
                attemptedStart = true
                if !session.hasSession { await session.start(in: notes) }
            }
        }
    }

}
