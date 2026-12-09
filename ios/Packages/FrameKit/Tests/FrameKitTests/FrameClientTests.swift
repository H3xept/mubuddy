import Foundation
import Testing
@testable import FrameKit

/// `FrameClient` against the real server on 127.0.0.1: the two sides must agree on the contract.
@Suite(.serialized) struct FrameClientTests {
    private func start(_ store: FrameStore = FrameStore(), auth: FrameAuth = .token(testToken)) async throws -> (FrameServer, FrameClient) {
        let server = FrameServer(store: store, options: .init(port: 0, auth: auth, lanAddress: { nil }))
        try await server.start()
        return (server, FrameClient(port: try #require(server.port), token: testToken))
    }

    @Test func statusDecodesWhatTheServerReports() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        store.publish(FrameMeta(width: 1280, height: 590, orientation: .left)) { fakeJPEG(1) }

        let status = try await client.status()
        #expect(status.live)
        #expect(status.seq == 1)
        #expect(status.width == 1280)
        #expect(status.height == 590)
        #expect(status.orientation == .left)
        #expect(status.lan == false)
    }

    @Test func configureChangesTheServerConfig() async throws {
        let (server, client) = try await start()
        defer { server.stop() }
        let wanted = FrameConfig(fpsCap: 12, maxEdge: 640, quality: 0.5)
        #expect(try await client.configure(wanted) == wanted)
        #expect(server.config == wanted)
    }

    @Test func aRejectedConfigThrowsTheServersReason() async throws {
        let (server, client) = try await start()
        defer { server.stop() }
        await #expect(throws: FrameAPIError(status: 400, message: "lan: no Wi-Fi or hotspot address")) {
            try await client.configure(FrameConfig(lan: true))
        }
    }

    @Test func aWrongTokenThrows401() async throws {
        let (server, client) = try await start()
        defer { server.stop() }
        var stranger = client
        stranger.token = "wrong"
        await #expect(throws: FrameAPIError(status: 401, message: "missing or wrong token")) {
            try await stranger.status()
        }
    }

    @Test func theFirstClaimGetsAWorkingTokenAndTheSecondGets403() async throws {
        let (server, client) = try await start(auth: .claim)
        defer { server.stop() }
        var claimer = client
        claimer.token = try await claimer.claim()
        #expect(try await claimer.status().seq == 0)
        await #expect(throws: FrameAPIError(status: 403, message: "claim window closed")) {
            try await client.claim()
        }
    }

    @Test func aStoppedServerThrowsURLError() async throws {
        let (server, client) = try await start()
        server.stop()
        await #expect(throws: URLError.self) { try await client.status() }
    }

    @Test func frameThrows503BeforeTheFirstFrameAndThenReturnsTheLatestJPEG() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        await #expect(throws: FrameAPIError(status: 503, message: "no frame yet")) { try await client.frame() }
        publish(store, 1)
        publish(store, 2)
        #expect(try await client.frame() == fakeJPEG(2))
    }

    @Test func theLongPollReturnsAFramePublishedAfterTheRequestWithItsSeqAndSize() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        async let polled = client.frame(after: 1, wait: .seconds(5))
        #expect(await eventually { store.status().clients == 1 })
        publish(store, 2, width: 1280, height: 590)
        let frame = try #require(try await polled)
        #expect(frame.seq == 2)
        #expect(frame.width == 1280)
        #expect(frame.height == 590)
        #expect(frame.jpeg == fakeJPEG(2))
    }

    @Test func theLongPollGivesNilWhenNoNewerFrameArrivesWithinTheWait() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        let begin = ContinuousClock.now
        #expect(try await client.frame(after: 1, wait: .milliseconds(200)) == nil)
        #expect(ContinuousClock.now - begin >= .milliseconds(200))
    }

    @Test func framesThatKeepArrivingDelayTheSettleUntilTheQuietTimePasses() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        let settle = Task { try await client.settle(after: 1, bound: .seconds(5)) }
        // Each frame arrives 100 ms after the one before, inside the default quiet time of 300 ms.
        var lastPublish = ContinuousClock.now
        for n in 2...5 {
            try await Task.sleep(for: .milliseconds(100))
            lastPublish = ContinuousClock.now
            publish(store, n)
        }
        let outcome = try await settle.value
        guard case .settled(let frame) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(frame.seq == 5)
        #expect(frame.jpeg == fakeJPEG(5))
        #expect(ContinuousClock.now - lastPublish >= .milliseconds(300))
    }

    @Test func aSettleWhoseFramesNeverStopReturnsTheNewestFrameAtTheBound() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        let publisher = Task {
            for n in 2... {
                try await Task.sleep(for: .milliseconds(50))
                publish(store, n)
            }
        }
        defer { publisher.cancel() }
        let begin = ContinuousClock.now
        let outcome = try await client.settle(after: 1, bound: .milliseconds(600))
        let elapsed = ContinuousClock.now - begin
        let latest = store.status().seq
        guard case .changing(let frame) = outcome else { Issue.record("got \(outcome)"); return }
        // The publisher may have added one frame after the server answered.
        #expect(frame.seq + 1 >= latest)
        #expect(elapsed >= .milliseconds(600))
        #expect(elapsed < .milliseconds(1500))
    }

    @Test func aStillScreenGivesUnchangedAtTheBound() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        let begin = ContinuousClock.now
        #expect(try await client.settle(after: 1, bound: .milliseconds(300)) == .unchanged)
        #expect(ContinuousClock.now - begin >= .milliseconds(300))
    }

    /// The capture sends a still screen again; such frames must neither end the wait as a change nor come back on
    /// every poll.
    @Test func framesThatAreNoChangeGiveUnchangedAndAreEachSeenOnce() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        let publisher = Task {
            for n in 2...4 {
                try await Task.sleep(for: .milliseconds(50))
                publish(store, n)
            }
        }
        defer { publisher.cancel() }
        var seen: [UInt64] = []
        let begin = ContinuousClock.now
        let outcome = try await client.settle(after: 1, bound: .milliseconds(600)) { frame in
            seen.append(frame.seq)
            return false
        }
        #expect(outcome == .unchanged)
        #expect(ContinuousClock.now - begin >= .milliseconds(600))
        #expect(seen == [2, 3, 4])
    }

    @Test func aChangeFollowedByFramesThatAreNoChangeSettlesOneQuietTimeAfterTheChange() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        let publisher = Task {
            for n in 2... {
                try await Task.sleep(for: .milliseconds(30))
                publish(store, n)
            }
        }
        defer { publisher.cancel() }
        let begin = ContinuousClock.now
        let outcome = try await client.settle(after: 1, bound: .seconds(3), quiet: .milliseconds(200)) {
            $0.jpeg == fakeJPEG(2)
        }
        let elapsed = ContinuousClock.now - begin
        guard case .settled(let frame) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(frame.seq == 2)
        #expect(elapsed >= .milliseconds(200))
        #expect(elapsed < .seconds(1))
    }

    @Test func aSettleFromAFrameReturnsItAfterTheQuietTimeWhenNoFrameFollows() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        publish(store, 1)
        let latest = try #require(try await client.frame(after: 0, wait: .zero))
        let begin = ContinuousClock.now
        let outcome = try await client.settle(from: latest, bound: .seconds(3), quiet: .milliseconds(200))
        #expect(outcome == .settled(latest))
        let elapsed = ContinuousClock.now - begin
        #expect(elapsed >= .milliseconds(200))
        #expect(elapsed < .seconds(1))
    }

    @Test func aServerThatStopsDuringTheSettleThrowsInsteadOfGivingUnchanged() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        publish(store, 1)
        let settle = Task { try await client.settle(after: 1, bound: .seconds(10)) }
        #expect(await eventually { store.status().clients == 1 })
        server.stop()
        await #expect(throws: URLError.self) { try await settle.value }
    }

    @Test func theStreamYieldsEachFrameWhenItIsPublished() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        let log = StreamLog(client.stream(fps: 30))
        #expect(await eventually { store.status().clients == 1 })
        // URLSession holds a part shorter than 512 bytes until more bytes arrive. A real JPEG is longer, and so are these frames.
        let frames = [UInt8(1), 2].map { Data(repeating: $0, count: 600) }
        store.publish(FrameMeta(width: 590, height: 1280)) { frames[0] }
        // Frame 1 must arrive while it is the newest frame, not when frame 2 follows it.
        #expect(await eventually { log.frames == [frames[0]] })
        store.publish(FrameMeta(width: 590, height: 1280)) { frames[1] }
        #expect(await eventually { log.frames == frames })
    }

    @Test func aStreamWithAWrongTokenThrows401() async throws {
        let (server, client) = try await start()
        defer { server.stop() }
        var stranger = client
        stranger.token = "wrong"
        let log = StreamLog(stranger.stream())
        #expect(await eventually { log.ended })
        #expect(log.failure as? FrameAPIError == FrameAPIError(status: 401, message: "missing or wrong token"))
    }

    @Test func theStreamEndsWhenTheServerStops() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        let log = StreamLog(client.stream())
        #expect(await eventually { store.status().clients == 1 })
        server.stop()
        #expect(await eventually { log.ended })
    }

    @Test func theConnectionClosesWhenTheReaderStops() async throws {
        let store = FrameStore()
        let (server, client) = try await start(store)
        defer { server.stop() }
        let reader = Task { for try await _ in client.stream() {} }
        #expect(await eventually { store.status().clients == 1 })
        reader.cancel()
        #expect(await eventually { store.status().clients == 0 })
    }
}

@Suite struct BroadcastSignalTests {
    @Test @MainActor func anObserverHearsAPostedSignal() async {
        let heard = Counter()
        BroadcastSignal.started.observe { heard.increment() }
        BroadcastSignal.started.post()
        #expect(await eventually { heard.value == 1 })
    }
}
