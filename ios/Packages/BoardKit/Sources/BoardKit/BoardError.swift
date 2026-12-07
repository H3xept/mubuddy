import Foundation

/// Why `BoardSession.send` failed. Each case says what the caller knows about the command.
public enum BoardError: Error, Equatable, Sendable {
    /// Nothing was written: the command is empty, holds `\n` or `\r`, or is longer than
    /// `BoardSession.maxCommandBytes`.
    case invalidCommand
    /// Nothing was written: the link was not ready.
    case notConnected
    /// The board did not run the command.
    case notRun(NotRunReason)
    /// The board ran or refused the command and said why.
    case board(BoardReason, detail: String?)
    /// The board may have run the command, or may still run it.
    case outcomeUnknown(UnknownReason)
    /// The board answered `? err <reason>` while the command was in flight: the byte stream
    /// to the board is damaged. The board may have run the command.
    case protocolError(String)
    /// `abort()` or task cancellation. A queued command was not written; for a command in
    /// flight the outcome is unknown.
    case cancelled
}

public enum NotRunReason: Equatable, Sendable {
    /// The board's queue stayed full through every retry.
    case busy
    /// The link went down before the board took the whole line.
    case linkLost
    /// The board refused a chunk of the line with this ATT error code (nil: a CoreBluetooth
    /// error without one). The line never completed.
    case writeFailed(attCode: Int?)
}

public enum UnknownReason: Equatable, Sendable {
    /// No reply came before the deadline, with the link up.
    case noReply
    /// The link went down after the board took the line, and `result` could not tell.
    case disconnected
}

/// The reasons of the error table in docs/protocol.md section 1.
public enum BoardReason: Equatable, Sendable {
    /// The form shows the right arguments.
    case usage(String)
    case unknownCommand
    /// No phone is connected and subscribed to mouse reports.
    case notReady
    case notInThisPointerBuild
    case badArgument
    /// Bluetooth refused a report for 1 s, with this errno.
    case reportFailed(Int)
    case busy
    case unknownId
    /// A reason the contract does not list.
    case unlisted(String)

    /// Parses a listed reason; nil for any other text.
    init?(listed text: Substring) {
        switch text {
        case "unknown command": self = .unknownCommand
        case "not ready: pair the board, turn on AssistiveTouch": self = .notReady
        case "not in this pointer build": self = .notInThisPointerBuild
        case "bad argument": self = .badArgument
        case "busy": self = .busy
        case "unknown id": self = .unknownId
        default:
            if text.hasPrefix("usage: ") {
                self = .usage(String(text.dropFirst(7)))
            } else if text.hasPrefix("report failed ("), text.hasSuffix(")"),
                      let errno = Int(text.dropFirst(15).dropLast()) {
                self = .reportFailed(errno)
            } else {
                return nil
            }
        }
    }
}

/// The text of a reply after its id: `ok [detail]` or `err [detail: ]reason`.
/// Returns the detail on `ok` (empty when there is none).
func parseReply(_ text: Substring) -> Result<String, BoardError> {
    if text == "ok" {
        return .success("")
    }
    if text.hasPrefix("ok ") {
        return .success(String(text.dropFirst(3)))
    }
    guard text.hasPrefix("err ") else {
        return .failure(.protocolError(String(text)))
    }
    let failure = text.dropFirst(4)
    if let reason = BoardReason(listed: failure) {
        return .failure(.board(reason, detail: nil))
    }
    // `typed 3 of 5: bad argument`: a detail, a colon, then the reason.
    var rest = failure[...]
    while let colon = rest.range(of: ": ") {
        if let reason = BoardReason(listed: failure[colon.upperBound...]) {
            return .failure(.board(reason, detail: String(failure[..<colon.lowerBound])))
        }
        rest = failure[colon.upperBound...]
    }
    return .failure(.board(.unlisted(String(failure)), detail: nil))
}
