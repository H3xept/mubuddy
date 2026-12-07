import Foundation

/// Joins the `reply` notifications into lines: splits at `\n`, drops `\r`, and discards a line
/// longer than `maxBytes` whole, so that the next line still parses.
struct LineSplitter {
    static let maxBytes = 512

    private var buffer: [UInt8] = []
    private var overflow = false

    mutating func feed(_ data: Data) -> [String] {
        var lines: [String] = []
        for byte in data {
            switch byte {
            case UInt8(ascii: "\r"):
                continue
            case UInt8(ascii: "\n"):
                if !overflow, !buffer.isEmpty {
                    lines.append(String(decoding: buffer, as: UTF8.self))
                }
                reset()
            default:
                if buffer.count < Self.maxBytes {
                    buffer.append(byte)
                } else {
                    overflow = true
                }
            }
        }
        return lines
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
        overflow = false
    }
}

/// A reply line, split as the firmware's `line_id()` does.
enum ReplyLine: Equatable {
    /// `<id> <text>`.
    case reply(id: Int, text: Substring)
    /// `? err <reason>`: the board found no valid id in a line.
    case noId(reason: Substring)
    /// Anything else.
    case other

    init(_ line: String) {
        let trimmed = line.drop { $0 == " " }
        if trimmed.hasPrefix("? err ") {
            self = .noId(reason: trimmed.dropFirst(6))
            return
        }
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
        let rest = trimmed[digits.endIndex...]
        guard !digits.isEmpty, digits.count <= 10, let id = Int(digits), id <= BoardSession.maxId,
              rest.isEmpty || rest.first == " "
        else {
            self = .other
            return
        }
        self = .reply(id: id, text: rest.drop { $0 == " " })
    }
}

/// The 12-byte value of the `status` characteristic (docs/protocol.md section 1).
public struct BoardStatus: Equatable, Sendable {
    public var hidReady: Bool
    public var buttonHeld: Bool
    public var pairingOpen: Bool
    public var absolutePointer: Bool
    /// Commands waiting in the board's queue, without the running one.
    public var queued: Int
    public var bonds: Int
    public var uptimeSeconds: UInt32
    /// The id of the last command that ran to its reply; nil before the first.
    public var lastId: UInt32?

    /// Nil for a value of the wrong length or an unknown version.
    public init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count == 12, b[0] == 1 else { return nil }
        func le32(_ at: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(b[at + $1]) << (8 * $1) }
        }
        hidReady = b[1] & 1 != 0
        buttonHeld = b[1] & 2 != 0
        pairingOpen = b[1] & 4 != 0
        absolutePointer = b[1] & 8 != 0
        queued = Int(b[2])
        bonds = Int(b[3])
        uptimeSeconds = le32(4)
        let last = le32(8)
        lastId = last == 0xFFFF_FFFF ? nil : last
    }
}

/// An upper bound of the board's run time for a command, from firmware/src/actions.c.
/// A report normally leaves at once: the board has 10 transmit buffers for an 8 ms step.
func runBudget(for command: String) -> Duration {
    let words = command.split(separator: " ")
    // Every MS argument is at most 60000; the clamp keeps a bad one from overflowing.
    func ms(_ index: Int) -> Int {
        index < words.count ? min(max(Int(words[index]) ?? 0, 0), 60_000) : 0
    }
    switch words.first {
    case "longpress":
        // Settle 60 ms, then hold MS.
        return .milliseconds(ms(3)) + .seconds(1)
    case "drag":
        // Settle 60 ms, a glide of MS (or at most 250 steps of 8 ms), 120 ms of rest.
        let glide = ms(5)
        return glide > 0 ? .milliseconds(glide) + .seconds(1) : .seconds(3)
    case "type":
        // 16 ms per character; the whole command counts, as an upper bound.
        return .milliseconds(20 * command.utf8.count) + .seconds(1)
    default:
        // The longest is a glide while the button is held: 250 steps of 8 ms.
        return .seconds(3)
    }
}
