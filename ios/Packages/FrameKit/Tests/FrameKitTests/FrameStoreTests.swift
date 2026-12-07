import Foundation
import Testing
@testable import FrameKit

@Suite struct LazyEncodingTests {
    @Test func noClientMeansNoEncoding() async {
        let store = FrameStore()
        let counters = (1...5).map { _ in Counter() }
        for (n, counter) in counters.enumerated() {
            publish(store, n + 1, counter: counter)
        }
        let status = await makeService(store: store).respond(to: request("/status"))
        #expect(status.jsonBody?["seq"] as? Int == 5)
        #expect(counters.map(\.value) == [0, 0, 0, 0, 0])
    }

    @Test func encodesOncePerSeqWithManyClients() async throws {
        let store = FrameStore()
        let service = makeService(store: store)
        let first = Counter()
        publish(store, 1, counter: first)

        let replies = await withTaskGroup(of: Reply.self) { group in
            for _ in 0..<8 {
                group.addTask { await service.respond(to: request("/frame.jpg")) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(replies.map(\.status) == Array(repeating: 200, count: 8))
        #expect(replies.allSatisfy { $0.response?.body == fakeJPEG(1) })
        #expect(first.value == 1)

        let second = Counter()
        publish(store, 2, counter: second)
        for _ in 0..<3 {
            #expect(await service.respond(to: request("/frame.jpg")).response?.header("X-Frame-Seq") == "2")
        }
        #expect(second.value == 1)
        #expect(first.value == 1)
    }

    @Test func skippedFramesAreNeverEncoded() async throws {
        let store = FrameStore()
        let counters = (1...3).map { _ in Counter() }
        for (n, counter) in counters.enumerated() {
            publish(store, n + 1, counter: counter)
        }
        let frame = try #require(try await store.latestJPEG())
        #expect(frame.seq == 3)
        #expect(counters.map(\.value) == [0, 0, 1])
    }

    @Test func failedEncodingIsRetriedOnTheNextRequest() async throws {
        let store = FrameStore()
        let attempts = Counter()
        store.publish(FrameMeta(width: 1, height: 1)) {
            attempts.increment()
            if attempts.value == 1 { throw CocoaError(.featureUnsupported) }
            return fakeJPEG(1)
        }
        await #expect(throws: CocoaError.self) { try await store.latestJPEG() }
        #expect(try await store.latestJPEG()?.jpeg == fakeJPEG(1))
        #expect(attempts.value == 2)
    }

    @Test func fpsOutCountsSentFrames() {
        let clock = ManualClock()
        let store = FrameStore(now: clock.function)
        for _ in 0..<6 {
            store.noteFrameSent()
            clock.advance(.milliseconds(100))
        }
        #expect(store.status().fpsOut == 3.0)
        clock.advance(.seconds(2))
        #expect(store.status().fpsOut == 0)
    }
}
