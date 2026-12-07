import Foundation
import Testing
@testable import BoardKit

@Suite struct OrderTests {
    @Test func replyBeforeTheAcknowledgementResolves() async {
        let (session, link, _) = await readySession()
        let task = start(session, "ping")
        await link.until(writes: 1)
        link.reply("100 ok")
        link.ack()
        #expect(await outcome(task) == .success(""))
    }

    @Test func secondLineWaitsForTheFirstReply() async {
        let (session, link, _) = await readySession()
        let first = start(session, "ping")
        await link.until(writes: 1)
        let second = start(session, "info")
        link.ack()
        await settle()
        #expect(link.writes.count == 1)
        link.reply("100 ok")
        await link.until(writes: 2)
        #expect(link.lines == ["100 ping", "101 info"])
        link.ack()
        link.reply("101 ok fw=0.3.0")
        #expect(await outcome(first) == .success(""))
        #expect(await outcome(second) == .success("fw=0.3.0"))
    }

    @Test func idsWrapToZero() async {
        let (session, link, _) = await readySession(firstId: BoardSession.maxId)
        let first = start(session, "ping")
        await link.until(writes: 1)
        link.ack()
        link.reply("2147483647 ok")
        #expect(await outcome(first) == .success(""))
        let second = start(session, "ping")
        await link.until(writes: 2)
        #expect(link.lastId == 0)
        link.ack()
        link.reply("0 ok")
        #expect(await outcome(second) == .success(""))
    }
}

@Suite struct MatchingTests {
    @Test func unknownIdIgnored() async {
        let (session, link, _) = await readySession()
        let task = start(session, "info")
        await link.until(writes: 1)
        link.ack()
        link.reply("99 ok stale")
        link.reply("100 ok fresh")
        #expect(await outcome(task) == .success("fresh"))
    }

    @Test func lateReplyDoesNotResolveTheNextCommand() async {
        let (session, link, clock) = await readySession()
        let first = start(session, "ping")
        await link.until(writes: 1)
        link.ack()
        await clock.advance(.seconds(5), afterSleeps: 1)
        #expect(await outcome(first) == .failure(.outcomeUnknown(.noReply)))

        let second = start(session, "info")
        await link.until(writes: 2)
        link.ack()
        link.reply("100 ok late")
        link.reply("101 ok mine")
        #expect(await outcome(second) == .success("mine"))
    }
}

@Suite struct BusyTests {
    @Test func retriesWithFreshIdsThenFails() async {
        let (session, link, clock) = await readySession()
        let task = start(session, "tap 1 1")
        await link.until(writes: 1)
        for (attempt, delay) in [100, 200, 400, 800].enumerated() {
            link.ack()
            link.reply("\(100 + attempt) err busy")
            await clock.advance(.milliseconds(delay - 1), afterSleeps: 2 * attempt + 2)
            await settle()
            #expect(link.writes.count == attempt + 1, "no write before \(delay) ms")
            clock.advance(.milliseconds(1))
            await link.until(writes: attempt + 2)
            #expect(link.lastId == 101 + attempt)
        }
        link.ack()
        link.reply("104 err busy")
        #expect(await outcome(task) == .failure(.notRun(.busy)))
        #expect(link.lines.count == 5)
    }

    @Test func busyThenOk() async {
        let (session, link, clock) = await readySession()
        let task = start(session, "tap 1 1")
        await link.until(writes: 1)
        link.ack()
        link.reply("100 err busy")
        await clock.advance(.milliseconds(100), afterSleeps: 2)
        await link.until(writes: 2)
        link.ack()
        link.reply("101 ok")
        #expect(await outcome(task) == .success(""))
    }
}

@Suite struct ChunkingTests {
    @Test func lineGoesOutInChunksEachAfterTheLastAcknowledgement() async {
        let (session, link, _) = await readySession(writeLength: 20)
        // "100 " and this command make a 210-byte line.
        let command = "type " + String(repeating: "x", count: 201)
        let task = start(session, command)
        for count in 1...11 {
            await link.until(writes: count)
            await settle()
            #expect(link.writes.count == count, "chunk \(count + 1) waits for an acknowledgement")
            link.ack()
        }
        #expect(link.writes.map(\.count) == Array(repeating: 20, count: 10) + [11])
        #expect(link.bytes == Data("100 \(command)\n".utf8))
        link.reply("100 ok")
        #expect(await outcome(task) == .success(""))
    }
}

@Suite struct ValidationTests {
    @Test(arguments: ["tap 1 1\n", "tap\r1 1", "", "   ", String(repeating: "x", count: BoardSession.maxCommandBytes + 1)])
    func invalidCommandWritesNothing(command: String) async {
        let (session, link, _) = await readySession()
        await #expect(throws: BoardError.invalidCommand) { try await session.send(command) }
        await settle()
        #expect(link.writes.isEmpty)
    }

    @Test func longestCommandFitsTheLargestId() async {
        let (session, link, _) = await readySession(writeLength: 512, firstId: BoardSession.maxId)
        let task = start(session, "type " + String(repeating: "x", count: BoardSession.maxCommandBytes - 5))
        await link.until(writes: 1)
        #expect(link.bytes.count == 256)
        task.cancel()
    }

    @Test func notConnectedWritesNothing() async {
        let link = FakeTransport()
        let session = BoardSession(transport: link, sleep: ManualClock().sleep)
        await #expect(throws: BoardError.notConnected) { try await session.send("ping") }
        await settle()
        #expect(link.writes.isEmpty)
    }
}

@Suite struct DeadlineTests {
    /// The command and its budget plus the 2 s margin.
    static let cases: [(String, Duration)] = [
        ("longpress 1 1 1500", .milliseconds(4500)),
        ("drag 1 1 2 2 700", .milliseconds(3700)),
        ("drag 1 1 2 2", .seconds(5)),
        ("drag 1 1 2 2 0", .seconds(5)),
        ("type hello", .milliseconds(3200)),
        ("tap 1 1", .seconds(5)),
    ]

    @Test(arguments: cases)
    func replyJustBeforeTheDeadlineResolves(command: String, deadline: Duration) async {
        let (session, link, clock) = await readySession()
        let task = start(session, command)
        await link.until(writes: 1)
        link.ack()
        await clock.advance(deadline - .milliseconds(1), afterSleeps: 1)
        link.reply("100 ok")
        #expect(await outcome(task) == .success(""))
    }

    @Test(arguments: cases)
    func noReplyAtTheDeadlineFails(command: String, deadline: Duration) async {
        let (session, link, clock) = await readySession()
        let task = start(session, command)
        await link.until(writes: 1)
        link.ack()
        await clock.advance(deadline, afterSleeps: 1)
        #expect(await outcome(task) == .failure(.outcomeUnknown(.noReply)))
    }
}
