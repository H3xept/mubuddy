import AVFoundation
import Foundation
import NotesKit
import Observation

@MainActor @Observable
final class NoteRecorder: NSObject, AVAudioRecorderDelegate {
    private(set) var isRecording = false
    private(set) var isPaused = false
    private(set) var canResume = true
    private(set) var elapsed: TimeInterval = 0
    private(set) var waveform: [Float] = []
    private(set) var markers: [NoteMarker] = []
    var failure: String?
    private var recorder: AVAudioRecorder?
    private var meterTask: Task<Void, Never>?
    private var ticksPerSample = 1
    private var ticks = 0
    private var peak: Float = 0

    func start(at url: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        do {
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw RecordingFailure("Recording could not start. Try again.") }
            self.recorder = recorder
            isRecording = true
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
                    self?.refresh()
                }
            }
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    func togglePause() {
        guard let recorder, canResume else { return }
        if isPaused {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                try AVAudioSession.sharedInstance().setActive(true)
            }
            catch { failure = error.localizedDescription; return }
            guard recorder.record() else { failure = "Recording could not resume. Save the audio captured so far."; return }
            isPaused = false
        } else {
            refresh()
            recorder.pause()
            isPaused = true
        }
    }

    func interruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began, isRecording, !isPaused else { return }
        togglePause()
        failure = "Recording paused because another app needed the microphone. Resume when you're ready."
    }

    func mark() {
        markers.append(NoteMarker(time: elapsed, label: "Moment \(markers.count + 1)"))
    }

    func stop() -> NoteAudio {
        refresh()
        recorder?.stop()
        recorder = nil
        meterTask?.cancel()
        meterTask = nil
        isRecording = false
        isPaused = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return NoteAudio(duration: elapsed, waveform: waveform)
    }

    private func refresh() {
        guard let recorder, !isPaused else { return }
        elapsed = recorder.currentTime
        recorder.updateMeters()
        peak = max(peak, pow(10, recorder.averagePower(forChannel: 0) / 40))
        ticks += 1
        if ticks >= ticksPerSample {
            waveform.append(min(1, max(0.02, peak)))
            ticks = 0
            peak = 0
            if waveform.count >= 600 {
                waveform = stride(from: 0, to: waveform.count - 1, by: 2).map { max(waveform[$0], waveform[$0 + 1]) }
                ticksPerSample *= 2
            }
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        Task { @MainActor [weak self] in
            self?.failure = "Recording stopped unexpectedly. Save the audio captured so far."
            self?.isPaused = true
            self?.canResume = false
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder != nil, self.isRecording else { return }
            self.isPaused = true
            self.canResume = false
            self.failure = "Recording ended. Save the audio captured so far."
        }
    }
}

@MainActor @Observable
final class NotePlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?
    private var end: TimeInterval?
    private var ownsAudioSession = false

    func load(_ url: URL) throws {
        stop()
        player = try AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        duration = player?.duration ?? 0
        position = 0
    }

    func toggle() throws {
        if isPlaying { pause(); return }
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try AVAudioSession.sharedInstance().setActive(true)
        ownsAudioSession = true
        guard let player else { return }
        if player.currentTime >= (end ?? duration) { player.currentTime = 0 }
        guard player.play() else { throw RecordingFailure("This recording could not be played.") }
        isPlaying = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
                self?.refresh()
            }
        }
    }

    func play(start: TimeInterval, end: TimeInterval) throws {
        pause()
        self.end = end
        seek(start)
        try toggle()
    }

    func seek(_ value: TimeInterval) {
        position = min(duration, max(0, value))
        player?.currentTime = position
    }

    func pause() {
        player?.pause()
        isPlaying = false
        ticker?.cancel()
        ticker = nil
    }

    func stop() {
        pause()
        player?.stop()
        player = nil
        end = nil
        if ownsAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsAudioSession = false
        }
    }

    private func refresh() {
        position = player?.currentTime ?? position
        if let end, position >= end { pause(); seek(end) }
        else if player?.isPlaying != true { pause() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.pause() }
    }
}

struct RecordingFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
