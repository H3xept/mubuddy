import Foundation
import Testing
@testable import BoardKit

/// "100 type" and 40 characters: a 50-byte line, 3 chunks at a write length of 20.
let threeChunkCommand = "type " + String(repeating: "x", count: 40)

/// Sends `ping` as id 100, lets the board acknowledge it (or not), takes the link down, and
/// brings it back once the session waits for it (its second sleep after the reply deadline).
func pingThenReconnect(acknowledged: Bool = true, writeLength: Int = 62)
    async -> (BoardSession, FakeTransport, ManualClock, Task<String, any Error>)
{
    let (session, link, clock) = await readySession(writeLength: writeLength)
    let task = start(session, "ping")
    await link.until(writes: 1)
    if acknowledged {
        link.ack()
        await clock.until(sleeps: 1)
    }
    link.down()
    await clock.until(sleeps: acknowledged ? 2 : 1)
    link.ready(writeLength)
    await link.until(writes: 2)
    return (session, link, clock, task)
}

@Suite struct DisconnectTests {
    @Test func lastChunkNotWrittenFailsAtOnce() async {
        let (session, link, _) = await readySession(writeLength: 20)
        let task = start(session, threeChunkCommand)
        await link.until(writes: 1)
        link.ack()
        await link.until(writes: 2)
        link.down()
        #expect(await outcome(task) == .failure(.notRun(.linkLost)))
        #expect(link.writes.count == 2)
    }

    @Test func recoveredOkWithDetail() async {
        let (_, link, _, task) = await pingThenReconnect()
        #expect(link.lines.last == "101 result 100")
        link.ack()
        link.reply("101 ok ok fw=0.3.0")
        #expect(await outcome(task) == .success("fw=0.3.0"))
    }

    @Test func recoveredBusyFails() async {
        let (_, link, _, task) = await pingThenReconnect()
        link.ack()
        link.reply("101 ok err busy")
        #expect(await outcome(task) == .failure(.board(.busy, detail: nil)))
    }

    @Test func unknownIdAfterTheAcknowledgementIsUnknown() async {
        let (_, link, _, task) = await pingThenReconnect()
        link.ack()
        link.reply("101 err unknown id")
        #expect(await outcome(task) == .failure(.outcomeUnknown(.disconnected)))
    }

    @Test func unknownIdWithoutTheAcknowledgementDidNotRun() async {
        let (_, link, _, task) = await pingThenReconnect(acknowledged: false, writeLength: 512)
        #expect(link.lines.last == "101 result 100")
        link.ack()
        link.reply("101 err unknown id")
        #expect(await outcome(task) == .failure(.notRun(.linkLost)))
    }

    @Test func noLinkWithinEightSeconds() async {
        let (session, link, clock) = await readySession()
        let task = start(session, "ping")
        await link.until(writes: 1)
        link.ack()
        link.down()
        await clock.advance(.seconds(8) - .milliseconds(1), afterSleeps: 2)
        await settle()
        clock.advance(.milliseconds(1))
        #expect(await outcome(task) == .failure(.outcomeUnknown(.disconnected)))
        #expect(link.writes.count == 1)
    }

    @Test func secondDisconnectDuringRecovery() async {
        let (_, link, _, task) = await pingThenReconnect()
        link.down()
        #expect(await outcome(task) == .failure(.outcomeUnknown(.disconnected)))
    }

    @Test func resultWithoutReply() async {
        let (_, link, clock, task) = await pingThenReconnect()
        link.ack()
        await clock.advance(.seconds(5), afterSleeps: 3)
        #expect(await outcome(task) == .failure(.outcomeUnknown(.disconnected)))
    }
}

@Suite struct AbortTests {
    @Test func queuedAndInFlightFailWithCancelled() async {
        let (session, link, _) = await readySession()
        let inFlight = start(session, "tap 1 1")
        await link.until(writes: 1)
        let queued = start(session, "tap 2 2")
        await settle()
        link.ack()
        let abort = Task { await session.abort() }
        #expect(await outcome(inFlight) == .failure(.cancelled))
        #expect(await outcome(queued) == .failure(.cancelled))
        await link.until(writes: 2)
        #expect(link.lines == ["100 tap 1 1", "101 reset"])
        link.ack()
        link.reply("101 ok")
        await abort.value
    }

    @Test func resetFollowsTheUnfinishedChunks() async {
        let (session, link, _) = await readySession(writeLength: 20)
        let task = start(session, threeChunkCommand)
        await link.until(writes: 1)
        link.ack()
        await link.until(writes: 2)
        let abort = Task { await session.abort() }
        #expect(await outcome(task) == .failure(.cancelled))
        link.ack()
        await link.until(writes: 3)
        link.ack()
        await link.until(writes: 4)
        #expect(link.bytes == Data("100 \(threeChunkCommand)\n101 reset\n".utf8))
        link.ack()
        link.reply("101 ok")
        await abort.value
    }

    @Test func abortDuringRecoveryWritesResetAfterTheResultLine() async {
        let (session, link, _, task) = await pingThenReconnect()
        let abort = Task { await session.abort() }
        #expect(await outcome(task) == .failure(.cancelled))
        link.ack()
        await link.until(writes: 3)
        #expect(link.lines == ["100 ping", "101 result 100", "102 reset"])
        link.ack()
        link.reply("102 ok")
        await abort.value
    }

    @Test func abortWithTheLinkDownWritesNothing() async {
        let (session, link, _) = await readySession()
        let task = start(session, "tap 1 1")
        await link.until(writes: 1)
        link.ack()
        link.down()
        await settle()
        await session.abort()
        #expect(await outcome(task) == .failure(.cancelled))
        link.ready()
        await settle()
        #expect(link.writes.count == 1)
    }
}

@Suite struct CancellationTests {
    @Test func cancelledSendThrowsAtOnceAndItsLateReplyIsDropped() async {
        let (session, link, _) = await readySession()
        let first = start(session, "tap 1 1")
        await link.until(writes: 1)
        link.ack()
        first.cancel()
        #expect(await outcome(first) == .failure(.cancelled))

        let second = start(session, "info")
        await settle()
        #expect(link.writes.count == 1, "the cancelled command keeps the line until its reply")
        link.reply("100 ok")
        await link.until(writes: 2)
        link.ack()
        link.reply("101 ok mine")
        #expect(await outcome(second) == .success("mine"))
    }

    @Test func sendFromACancelledTaskWritesNothing() async {
        let (session, link, _) = await readySession()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await session.send("tap 1 1")
        }
        #expect(await outcome(task) == .failure(.cancelled))
        await settle()
        #expect(link.writes.isEmpty)
    }
}

@Suite struct DamagedStreamTests {
    @Test func noIdErrorFailsTheCommandInFlight() async {
        let (session, link, _) = await readySession()
        let task = start(session, "ping")
        await link.until(writes: 1)
        link.ack()
        link.reply("? err usage: <id> <verb> [args]")
        #expect(await outcome(task) == .failure(.protocolError("usage: <id> <verb> [args]")))
    }

    @Test func noIdErrorWhileIdleIsDropped() async {
        let (session, link, _) = await readySession()
        link.reply("? err busy")
        await settle()
        let task = start(session, "ping")
        await link.until(writes: 1)
        link.ack()
        link.reply("100 ok")
        #expect(await outcome(task) == .success(""))
    }

    @Test func failedWriteIsReportedAndTheNextLineFlushesThePartialLine() async {
        let (session, link, _) = await readySession(writeLength: 20)
        let first = start(session, threeChunkCommand)
        await link.until(writes: 1)
        link.ack()
        await link.until(writes: 2)
        link.emit(.writeFailed(attCode: 15))
        #expect(await outcome(first) == .failure(.notRun(.writeFailed(attCode: 15))))

        let second = start(session, "ping")
        var written = 2
        while link.lines.count < 2 {
            await link.until(writes: written + 1)
            written += 1
            link.ack()
        }
        let flush = String(repeating: " ", count: 256) + "\n"
        #expect(Data(link.writes.dropFirst(2).joined()) == Data((flush + "101 ping\n").utf8))
        link.reply("? err line too long (max 255)")
        link.reply("101 ok")
        #expect(await outcome(second) == .success(""))
    }
}

@Suite struct UpdateStreamTests {
    @Test func twoConsumersEachStartWithTheCurrentValue() async throws {
        let (session, link, _) = await readySession()
        var first = session.statusUpdates().makeAsyncIterator()
        var second = session.statusUpdates().makeAsyncIterator()
        #expect(await first.next() == .some(nil))
        #expect(await second.next() == .some(nil))

        let value = Data([1, 1, 0, 2, 9, 0, 0, 0, 7, 0, 0, 0])
        link.emit(.status(value))
        let status = try #require(BoardStatus(value))
        #expect(await first.next() == status)
        #expect(await second.next() == status)

        var late = session.statusUpdates().makeAsyncIterator()
        #expect(await late.next() == status)
        link.down()
        #expect(await first.next() == .some(nil))
    }
}
