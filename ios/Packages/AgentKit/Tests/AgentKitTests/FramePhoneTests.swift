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

    /// A phone with waits short enough for a test.
    private func phone(_ frames: FrameClient, execute: @escaping FramePhone.Executor) -> FramePhone {
        FramePhone(frames: frames, noFrames: Self.noFrames, settleBound: .milliseconds(300),
                   settleQuiet: .milliseconds(100), execute: execute)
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
}

private actor Steps {
    private(set) var steps: [PlanStep] = []

    func append(_ step: PlanStep) {
        steps.append(step)
    }
}
