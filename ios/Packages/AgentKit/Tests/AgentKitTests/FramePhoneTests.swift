import Foundation
import FrameKit
import Testing

@testable import AgentKit

/// `FramePhone` against the real `FrameServer` on a free loopback port.
@Suite(.serialized) struct FramePhoneTests {
    private static let token = "frame-phone-test"
    private static let noFrames = "Start the capture again."

    private let server = FrameServer(store: FrameStore(), options: .init(port: 0, auth: .token(token), lanAddress: { nil }))

    /// Starts the server with one frame on it, as the screen before an action.
    private func start() async throws -> FrameClient {
        try await server.start()
        publish(1)
        return FrameClient(port: try #require(server.port), token: Self.token)
    }

    private func publish(_ n: Int) {
        _ = server.store.publish(FrameMeta(width: 590, height: 1280)) { Data("jpeg-\(n)".utf8) }
    }

    private func publish(_ jpeg: Data) {
        _ = server.store.publish(FrameMeta(width: 590, height: 1280)) { jpeg }
    }

    /// A phone with waits short enough for a test.
    private func phone(
        _ frames: FrameClient, settleBound: Duration = .milliseconds(300), settleQuiet: Duration = .milliseconds(100),
        execute: @escaping FramePhone.Executor
    ) -> FramePhone {
        FramePhone(frames: frames, noFrames: Self.noFrames, settleBound: settleBound, settleQuiet: settleQuiet,
                   homeBound: .milliseconds(300), homeQuiet: .milliseconds(100), execute: execute)
    }

    /// Publishes `jpegs` in turn, one every 25 ms, until the task is cancelled.
    private func cycle(_ jpegs: [Data]) -> Task<Void, any Error> {
        Task {
            for index in 0... {
                try await Task.sleep(for: .milliseconds(25))
                publish(jpegs[index % jpegs.count])
            }
        }
    }

    /// A phone with the app check whose executor records each step and shows a new screen after it.
    private func openAppPhone(_ frames: FrameClient, check: ScriptedAppCheck, apps: KnownApps, ran: Steps)
        -> FramePhone
    {
        var phone = phone(frames) { step in
            await ran.append(step)
            let count = await ran.steps.count
            publish(Data("after-\(count)".utf8))
            return .ok
        }
        phone.appCheck = check
        phone.apps = apps
        return phone
    }

    @Test func anActionAfterWhichNoFrameArrivesIsUnchanged() async throws {
        let frames = try await start()
        defer { server.stop() }
        #expect(try await phone(frames) { _ in .ok }.perform(.tap(x: 500, y: 500)) == .unchanged)
    }

    @Test func anActionFollowedByANewFrameIsOkAndTheScreenshotShowsIt() async throws {
        let frames = try await start()
        defer { server.stop() }
        let phone = phone(frames) { _ in
            publish(2)
            return .ok
        }
        #expect(try await phone.perform(.tap(x: 500, y: 500)) == .ok)
        #expect(try await phone.screenshot().jpeg == Data("jpeg-2".utf8))
    }

    @Test func theFirstResultThatIsNotOkEndsTheAction() async throws {
        let frames = try await start()
        defer { server.stop() }
        let ran = Steps()
        let phone = phone(frames) { step in
            await ran.append(step)
            return .failed("bad argument")
        }
        let action = AgentAction.openApp(name: "Notes")
        #expect(ActionPlanner.steps(for: action).count > 1)
        #expect(try await phone.perform(action) == .failed("bad argument"))
        #expect(await ran.steps == Array(ActionPlanner.steps(for: action).prefix(1)))
    }

    /// With the real waits: a still screen is what a `wait` waits for, so it neither reads as unchanged nor waits out
    /// the settle bound.
    @Test func aWaitOnAStillScreenIsOk() async throws {
        let frames = try await start()
        defer { server.stop() }
        let phone = FramePhone(frames: frames, noFrames: Self.noFrames) { _ in .ok }
        let started = ContinuousClock.now
        #expect(try await phone.perform(.wait(ms: 100)) == .ok)
        #expect(ContinuousClock.now - started < FramePhone.settleBound / 2)
    }

    @Test func noFrameServerGivesTheTextPassedIn() async throws {
        let frames = try await start()
        server.stop()
        let phone = phone(frames) { _ in .ok }
        await #expect(throws: PhoneError(Self.noFrames)) { try await phone.screenshot() }
        await #expect(throws: PhoneError(Self.noFrames)) { try await phone.perform(.home) }
    }

    /// The app in front redraws by itself, so a new frame arrives after a swipe that missed.
    @Test func aHomeThatLeavesTheAppInFrontIsSentOnceMore() async throws {
        let frames = try await start()
        defer { server.stop() }
        let app = try makeScreen(grey: 0.8), redrawn = try makeScreen(grey: 0.8, band: 0.03)
        let homeScreen = try makeScreen(grey: 0.2)
        publish(app)
        let ran = Steps()
        let phone = phone(frames) { step in
            await ran.append(step)
            publish(await ran.steps.count == 1 ? redrawn : homeScreen)
            return .ok
        }
        #expect(try await phone.perform(.home) == .ok)
        #expect(await ran.steps == [ActionPlanner.home, ActionPlanner.home])
        #expect(try await phone.screenshot().jpeg == homeScreen)
    }

    @Test func aHomeThatShowsAnotherScreenIsSentOnce() async throws {
        let frames = try await start()
        defer { server.stop() }
        let homeScreen = try makeScreen(grey: 0.2)
        publish(try makeScreen(grey: 0.8))
        let ran = Steps()
        let phone = phone(frames) { step in
            await ran.append(step)
            publish(homeScreen)
            return .ok
        }
        #expect(try await phone.perform(.home) == .ok)
        #expect(await ran.steps == [ActionPlanner.home])
    }

    /// No frame after the first `home`, and the same screen after the second.
    @Test func aHomeThatNeverChangesTheScreenIsSentTwiceAndIsUnchanged() async throws {
        let frames = try await start()
        defer { server.stop() }
        let redrawn = try makeScreen(grey: 0.8, band: 0.03)
        publish(try makeScreen(grey: 0.8))
        let ran = Steps()
        let phone = phone(frames) { step in
            await ran.append(step)
            if await ran.steps.count == 2 { publish(redrawn) }
            return .ok
        }
        #expect(try await phone.perform(.home) == .unchanged)
        #expect(await ran.steps == [ActionPlanner.home, ActionPlanner.home])
    }

    /// On the Home Screen a `home` changes nothing, and Spotlight still opens from there.
    @Test func anOpenAppGoesOnAfterAHomeThatChangedNothing() async throws {
        let frames = try await start()
        defer { server.stop() }
        publish(try makeScreen(grey: 0.2))
        let ran = Steps()
        let phone = phone(frames) { step in
            await ran.append(step)
            return .ok
        }
        let action = AgentAction.openApp(name: "Notes")
        #expect(try await phone.perform(action) == .unchanged)
        #expect(await ran.steps == [ActionPlanner.home] + ActionPlanner.steps(for: action))
    }

    /// A text cursor blinks in one cell: the wait ends one quiet time after the first change, not at the bound.
    @Test func aCursorBlinkSettlesAfterOneQuietTime() async throws {
        let frames = try await start()
        defer { server.stop() }
        let field = try makeCellScreen(), cursor = try makeCellScreen(cells: [(12, 20)], ink: 0.4)
        publish(field)
        let blink = cycle([cursor, field])
        defer { blink.cancel() }
        let phone = phone(frames, settleBound: .seconds(2), settleQuiet: .milliseconds(200)) { _ in .ok }
        let begin = ContinuousClock.now
        #expect(try await phone.perform(.tap(x: 500, y: 500)) == .ok)
        #expect(ContinuousClock.now - begin < .milliseconds(800))
    }

    /// A placeholder that pulses between two states over many cells is a change that goes on.
    @Test func aLargeChangeBetweenTwoStatesRunsToTheBound() async throws {
        let frames = try await start()
        defer { server.stop() }
        let dim = try makeCellScreen()
        let bright = try makeCellScreen(cells: (8..<24).flatMap { column in (10..<14).map { (column, $0) } }, ink: 0.9)
        publish(dim)
        let pulse = cycle([bright, dim])
        defer { pulse.cancel() }
        let phone = phone(frames, settleBound: .milliseconds(600), settleQuiet: .milliseconds(200)) { _ in .ok }
        let begin = ContinuousClock.now
        #expect(try await phone.perform(.tap(x: 500, y: 500)) == .ok)
        #expect(ContinuousClock.now - begin >= .milliseconds(600))
    }

    /// The capture sends the still screen again during the pause; the wait ends with its pause.
    @Test func aWaitOnAScreenThatOnlyRepeatsEndsAfterThePause() async throws {
        let frames = try await start()
        defer { server.stop() }
        let field = try makeCellScreen()
        publish(field)
        let repeats = cycle([field])
        defer { repeats.cancel() }
        let phone = phone(
            frames, settleBound: .milliseconds(1500), settleQuiet: .milliseconds(500), execute: sleepingThroughPauses)
        let begin = ContinuousClock.now
        #expect(try await phone.perform(.wait(ms: 100)) == .ok)
        #expect(ContinuousClock.now - begin < .milliseconds(500))
    }

    @Test func aWaitWhoseScreenChangedWaitsForTheQuietScreen() async throws {
        let frames = try await start()
        defer { server.stop() }
        publish(try makeCellScreen())
        let changed = try makeCellScreen(cells: [(5, 5), (6, 5), (7, 5)])
        let phone = phone(frames, settleBound: .milliseconds(1500), settleQuiet: .milliseconds(300)) { step in
            _ = try await sleepingThroughPauses(step)
            publish(changed)
            return .ok
        }
        let begin = ContinuousClock.now
        #expect(try await phone.perform(.wait(ms: 100)) == .ok)
        #expect(ContinuousClock.now - begin >= .milliseconds(400))
    }

    @Test func anOpenAppOfAMissingAppGoesHomeInsteadOfPressingReturnAndFails() async throws {
        let frames = try await start()
        defer { server.stop() }
        let ran = Steps(), apps = KnownApps()
        let phone = openAppPhone(frames, check: ScriptedAppCheck(.success(.absent)), apps: apps, ran: ran)
        #expect(try await phone.perform(.openApp(name: "Notes")) == .failed("Spotlight shows no app named \"Notes\""))
        #expect(await ran.steps
            == ActionPlanner.openAppSearch(for: "Notes") + [FramePhone.resultsPause, ActionPlanner.home])
        #expect(await apps.list == AppList(missing: ["Notes"]))
    }

    @Test func anOpenAppOfAnAppThatSpotlightShowsPressesReturnAndRecordsIt() async throws {
        let frames = try await start()
        defer { server.stop() }
        let ran = Steps(), apps = KnownApps(), check = ScriptedAppCheck(.success(.present))
        let phone = openAppPhone(frames, check: check, apps: apps, ran: ran)
        let search = ActionPlanner.openAppSearch(for: "Notes")
        #expect(try await phone.perform(.openApp(name: "Notes")) == .ok)
        #expect(await ran.steps == search + [FramePhone.resultsPause, ActionPlanner.openTopHit])
        #expect(await apps.list == AppList(installed: ["Notes"]))
        // The check reads the screen that the pause after the typed name ended on.
        #expect(await check.screens.map(\.jpeg) == [Data("after-\(search.count + 1)".utf8)])
    }

    /// Without a sure answer `open_app` does what it does without a check.
    @Test(arguments: [Result<AppPresence, ModelClientError>.success(.unsure), .failure(.timeout)])
    func anOpenAppWithoutASureAnswerPressesReturnAndRecordsNothing(answer: Result<AppPresence, ModelClientError>)
        async throws
    {
        let frames = try await start()
        defer { server.stop() }
        let ran = Steps(), apps = KnownApps()
        let phone = openAppPhone(frames, check: ScriptedAppCheck(answer), apps: apps, ran: ran)
        #expect(try await phone.perform(.openApp(name: "Notes")) == .ok)
        #expect(await ran.steps
            == ActionPlanner.openAppSearch(for: "Notes") + [FramePhone.resultsPause, ActionPlanner.openTopHit])
        #expect(await apps.list == AppList())
    }

    /// Stop holds between the commands of one action (AGENTS.md rule 18).
    @Test func aCancelledActionSendsNoFurtherStep() async throws {
        let frames = try await start()
        defer { server.stop() }
        let ran = Steps()
        let phone = phone(frames) { step in
            await ran.append(step)
            cancelCurrentTask()
            return .ok
        }
        let action = AgentAction.type(text: "a\nb")
        let task = Task { try await phone.perform(action) }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await ran.steps == Array(ActionPlanner.steps(for: action).prefix(1)))
    }
}

private actor Steps {
    private(set) var steps: [PlanStep] = []

    func append(_ step: PlanStep) {
        steps.append(step)
    }
}

/// An executor that sleeps through a pause and runs every other step at once.
private func sleepingThroughPauses(_ step: PlanStep) async throws -> ActionResult {
    if case let .pause(milliseconds) = step { try await Task.sleep(for: .milliseconds(milliseconds)) }
    return .ok
}

/// An app check with one fixed answer that records each screen it got.
private actor ScriptedAppCheck: AppCheck {
    private let answer: Result<AppPresence, ModelClientError>
    private(set) var screens: [Screenshot] = []

    init(_ answer: Result<AppPresence, ModelClientError>) {
        self.answer = answer
    }

    func presence(of name: String, in screen: Screenshot) throws -> AppPresence {
        screens.append(screen)
        return try answer.get()
    }
}
