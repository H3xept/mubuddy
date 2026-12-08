import Foundation
import Testing
@testable import BoardKit

@Suite struct ReassemblyTests {
    @Test func replySplitOverThreeNotifications() {
        var splitter = LineSplitter()
        #expect(splitter.feed(Data("42 ok fw=0.3.0 ptr=abs".utf8)).isEmpty)
        #expect(splitter.feed(Data(" ready=1 buttons=0 bonds=2".utf8)).isEmpty)
        #expect(splitter.feed(Data(" pair=0 up=1\n".utf8)) == ["42 ok fw=0.3.0 ptr=abs ready=1 buttons=0 bonds=2 pair=0 up=1"])
    }

    @Test func twoRepliesInOneNotification() {
        var splitter = LineSplitter()
        #expect(splitter.feed(Data("1 ok\n2 err busy\n3".utf8)) == ["1 ok", "2 err busy"])
        #expect(splitter.feed(Data(" ok\n".utf8)) == ["3 ok"])
    }

    @Test func carriageReturnDropped() {
        var splitter = LineSplitter()
        #expect(splitter.feed(Data("7 ok\r\n".utf8)) == ["7 ok"])
    }

    @Test func overlongLineDiscardedAndNextParsed() {
        var splitter = LineSplitter()
        let long = String(repeating: "x", count: LineSplitter.maxBytes + 1)
        #expect(splitter.feed(Data(long.utf8)).isEmpty)
        #expect(splitter.feed(Data("tail\n8 ok\n".utf8)) == ["8 ok"])
    }

    @Test func lineAtTheLimitKept() {
        var splitter = LineSplitter()
        let line = String(repeating: "x", count: LineSplitter.maxBytes)
        #expect(splitter.feed(Data((line + "\n").utf8)) == [line])
    }
}

@Suite struct ReplyLineTests {
    @Test(arguments: [
        ("42 ok", ReplyLine.reply(id: 42, text: "ok")),
        ("2147483647 err busy", .reply(id: 2_147_483_647, text: "err busy")),
        ("2147483648 ok", .other),
        ("? err line too long (max 255)", .noId(reason: "line too long (max 255)")),
        ("42ok", .other),
        ("log hid ready", .other),
    ])
    func splitsId(line: String, expected: ReplyLine) {
        #expect(ReplyLine(line) == expected)
    }
}

@Suite struct StatusTests {
    @Test func fieldLayout() throws {
        let value = Data([1, 0b1011, 3, 2, 0x10, 0x27, 0, 0, 0x2A, 0, 0, 0x80])
        let status = try #require(BoardStatus(value))
        #expect(status.hidReady)
        #expect(status.buttonHeld)
        #expect(!status.pairingOpen)
        #expect(status.absolutePointer)
        #expect(status.queued == 3)
        #expect(status.bonds == 2)
        #expect(status.uptimeSeconds == 10000)
        #expect(status.lastId == 0x8000_002A)
    }

    @Test func noLastIdBeforeTheFirstCommand() throws {
        let value = Data([1, 0, 0, 1, 5, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF])
        #expect(try #require(BoardStatus(value)).lastId == nil)
    }

    @Test func wrongLengthRejected() {
        #expect(BoardStatus(Data([1, 0, 0, 1, 5, 0, 0, 0, 0, 0, 0])) == nil)
        #expect(BoardStatus(Data([1, 0, 0, 1, 5, 0, 0, 0, 0, 0, 0, 0, 0])) == nil)
    }

    @Test func wrongVersionRejected() {
        #expect(BoardStatus(Data([2, 0, 0, 1, 5, 0, 0, 0, 0, 0, 0, 0])) == nil)
    }
}

@Suite struct ReplyErrorTests {
    @Test(arguments: [
        ("err usage: tap X Y (0-32767)", BoardReason.usage("tap X Y (0-32767)")),
        ("err unknown command", .unknownCommand),
        ("err not ready: pair the board, turn on AssistiveTouch", .notReady),
        ("err not in this pointer build", .notInThisPointerBuild),
        ("err bad argument", .badArgument),
        ("err report failed (-128)", .reportFailed(-128)),
        ("err busy", .busy),
        ("err unknown id", .unknownId),
        ("err flash on fire", .unlisted("flash on fire")),
    ])
    func everyReasonOfTheTable(text: String, reason: BoardReason) {
        #expect(parseReply(text[...]) == .failure(.board(reason, detail: nil)))
        #expect(BoardError.board(reason, detail: nil).description == text.dropFirst(4), "the board's own text")
    }

    @Test func detailBeforeTheReason() {
        #expect(parseReply("err typed 3 of 5: bad argument") == .failure(.board(.badArgument, detail: "typed 3 of 5")))
        #expect(parseReply("err typed 0 of 2: not ready: pair the board, turn on AssistiveTouch")
            == .failure(.board(.notReady, detail: "typed 0 of 2")))
        #expect(BoardError.board(.badArgument, detail: "typed 3 of 5").description == "typed 3 of 5: bad argument")
    }

    @Test func okDetail() {
        #expect(parseReply("ok") == .success(""))
        #expect(parseReply("ok fw=0.3.0 ptr=abs") == .success("fw=0.3.0 ptr=abs"))
    }

    @Test func neitherOkNorErr() {
        #expect(parseReply("maybe") == .failure(.protocolError("maybe")))
    }
}

@Suite struct BudgetTests {
    /// The board refuses it with `usage`; the budget must not overflow `Duration`.
    @Test func hugeDurationArgumentIsClamped() {
        #expect(runBudget(for: "longpress 1 1 9223372036854775807") == .seconds(61))
    }
}
