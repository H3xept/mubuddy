import AgentKit
import BoardKit
import FrameKit
import Observation
import UIKit

/// Hosts one agent run at a time: its state for the Agent tab, Stop, and the answer to a question. The steps and the end
/// of the last run stay until the next run starts or the user clears them. Each run is logged to
/// `runsDirectory/<yyyyMMdd-HHmmss-SSS>/`, where the Past Runs sheet reads it.
///
/// On the phone the agent's first action leaves the app. A background task keeps the run going from Run to its end,
/// for as long as iOS grants it; whether the board's `status` notifications (`bluetooth-central`) keep the app running
/// past that is not measured (docs/spikes.md). Meanwhile `RunActivity` shows the run in the Dynamic Island, and
/// `RunNotifier` brings a question and the end to the user.
@MainActor @Observable
final class RunModel {
    enum Phase: Equatable {
        case idle
        /// Taking the screenshot of this step.
        case looking(step: Int)
        /// The decider has the step's screenshot; the action follows within the same step.
        case deciding(step: Int, screen: UIImage)
        case asking(question: String)
        /// Stop was pressed; the run ends at the loop's next check.
        case stopping
        case ended(RunEnd)
    }

    /// One finished step, with the thumbnail the list shows.
    struct Step: Identifiable {
        let record: StepRecord
        let thumbnail: UIImage
        var id: Int { record.index }
    }

    /// A question that gets no answer for this long ends the run.
    static let answerLimit = Duration.seconds(5 * 60)
    /// The run directories kept on the phone, the newest included. Each holds up to 30 screenshots of the phone.
    static let keptRuns = 20
    /// `Application Support/Runs`. An export adds report.html to each run and index.html beside them.
    nonisolated static let runsDirectory = URL.applicationSupportDirectory.appending(path: "Runs")

    var goal = ""
    private(set) var phase = Phase.idle
    private(set) var steps: [Step] = []
    /// The method of the current or last run, which a change in Settings does not touch.
    private(set) var method = ControlMethod.default
    private(set) var started = Date.now
    private(set) var ended = Date.now

    private let settings: AgentSettings
    private let frames: FrameClient
    private let board: BoardSession
    private var task: Task<Void, Never>?
    private var pending: (answer: CheckedContinuation<String?, Never>, limit: Task<Void, Never>)?
    private var background = UIBackgroundTaskIdentifier.invalid
    private let notifier = RunNotifier()
    private let activity = RunActivity()

    init(settings: AgentSettings, frames: FrameClient, board: BoardSession) {
        self.settings = settings
        self.frames = frames
        self.board = board
        notifier.onAnswer = { [weak self] answer in self?.reply(answer) }
    }

    /// True from Run until the run's task ends, Stop included.
    var isActive: Bool { task != nil }

    /// Forgets the last run and its goal, so that the Agent tab is empty again. Does nothing during a run.
    func clear() {
        guard task == nil else { return }
        steps = []
        phase = .idle
        goal = ""
    }

    func start() {
        guard task == nil else { return }
        let goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let method = settings.method
        let models = settings.models
        var info = method.runInfo(models)
        info["goal"] = goal
        // A run without its log is still a run: the log is for later study, not for the user now.
        let recorder = try? RunRecorder(directory: Self.newRunDirectory(), info: info)
        let apps = Self.knownApps()
        // One trace for the run: the loop drains it into each step.
        let trace = StepTrace()
        var phone = FramePhone.board(frames: frames, session: board)
        phone.trace = trace
        phone.appCheck = SpotlightAppCheck(trace: trace)
        #if !targetEnvironment(simulator)
        // On the simulator rig the app and the driven phone are two devices: HIDPhone is never in front there.
        phone.ownAppInFront = { @MainActor in UIApplication.shared.applicationState == .active }
        #endif
        phone.apps = apps
        let loop = AgentLoop(phone: phone, decider: method.makeDecider(models, trace: trace), apps: apps, trace: trace)

        self.method = method
        steps = []
        phase = .looking(step: 1)
        started = .now
        activity.start(goal: goal)
        // A phone lock ends the broadcast, and with it the run. This keeps the phone awake only while HIDPhone is in
        // front; once the agent leaves the app, Auto-Lock counts again.
        UIApplication.shared.isIdleTimerDisabled = true
        holdBackground()
        task = Task {
            // At the first run iOS asks whether HIDPhone may notify, and the run waits for the answer.
            await notifier.requestPermission()
            let end = await loop.run(
                goal: goal,
                ask: { question in await self.ask(question) },
                onEvent: { event in
                    switch event {
                    case let .deciding(step, screen):
                        await self.show(.deciding(step: step, screen: Self.thumbnail(screen)))
                    case let .step(record):
                        try? recorder?.record(record)
                        await self.add(Step(record: record, thumbnail: Self.thumbnail(record.screen)))
                    }
                })
            // The events of a decision that failed or was stopped: no step took them.
            try? recorder?.finish(end, trace: trace.drain())
            let status = RunStatus.ended(end, steps: steps.count)
            await notifier.ended(status, goal: goal)
            await activity.finish(status)
            finish(end)
        }
    }

    /// Ends the run so that no further action reaches the phone, then aborts the board's command in flight. Any Stop
    /// button of the app calls it, also without a run: the board's abort is its own use.
    func stop() {
        if let task {
            task.cancel()
            phase = .stopping
            activity.show(.stopping(step: steps.count + 1))
        }
        reply(nil)
        Task { await board.abort() }
    }

    /// Answers the pending question; nil ends the run.
    func reply(_ answer: String?) {
        guard let pending else { return }
        self.pending = nil
        pending.limit.cancel()
        notifier.clearQuestion()
        // A reply from a notification can wake the app after its background task ran out.
        if task != nil { holdBackground() }
        if phase != .stopping { phase = .looking(step: steps.count + 1) }
        pending.answer.resume(returning: answer)
    }

    /// Removes the Live Activity of an ended run: the user is back in the app, whose Agent tab shows the end. Does
    /// nothing during a run.
    func dismissActivity() {
        guard task == nil else { return }
        activity.dismiss()
    }

    private func ask(_ question: String) async -> String? {
        // Stop runs on the main actor too: before this point it cancelled the task, after it, it resumes the answer.
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { answer in
            phase = .asking(question: question)
            let limit = Task {
                do { try await Task.sleep(for: Self.answerLimit) } catch { return }
                reply(nil)
            }
            pending = (answer, limit)
            activity.show(.asking(question, step: steps.count + 1))
            notifier.ask(question, goal: goal)
        }
    }

    private func show(_ phase: Phase) {
        if self.phase != .stopping { self.phase = phase }
    }

    private func add(_ step: Step) {
        steps.append(step)
        show(.looking(step: step.id + 1))
        if phase != .stopping { activity.show(.after(step.record)) }
    }

    private func finish(_ end: RunEnd) {
        task = nil
        ended = .now
        phase = .ended(end)
        UIApplication.shared.isIdleTimerDisabled = false
        releaseBackground()
    }

    /// Asks iOS to keep the app running in the background; it ends the grant after a while, often 30 s.
    private func holdBackground() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "Agent run") { [weak self] in
            self?.releaseBackground()
        }
    }

    private func releaseBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    /// 3 times the 40 pt of a row's thumbnail; the full screenshot is decoded only when the user opens it.
    private nonisolated static func thumbnail(_ screen: Screenshot) -> UIImage {
        let image = UIImage(data: screen.jpeg) ?? UIImage()
        return image.preparingThumbnail(of: CGSize(width: 120, height: 120 * screen.height / screen.width)) ?? image
    }

    /// The app names that `open_app` found in Spotlight, kept for the next run in `apps.json`: the model then knows
    /// an app's name from the first step. A file that is missing or does not decode gives an empty list, and a save
    /// that fails loses only that: `open_app` finds each app again.
    private static func knownApps() -> KnownApps {
        let file = URL.applicationSupportDirectory.appending(path: "apps.json")
        let stored = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String].self, from: $0) }
        return KnownApps(installed: stored ?? []) { names in
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(names).write(to: file, options: .atomic)
        }
    }

    /// A name for the new run's directory, after the older runs beyond `keptRuns` are deleted. Backups skip `Runs`:
    /// the screenshots show the user's phone. The names sort by time, and the milliseconds keep two runs in one second
    /// apart. The index.html of an export is not a run, so it neither counts nor goes.
    private static func newRunDirectory() throws -> URL {
        let files = FileManager.default
        var runs = runsDirectory
        try files.createDirectory(at: runs, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try runs.setResourceValues(values)
        let old = try files.contentsOfDirectory(
            at: runs, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for run in old.dropLast(keptRuns - 1) {
            try files.removeItem(at: run)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return runs.appending(path: formatter.string(from: .now))
    }
}
