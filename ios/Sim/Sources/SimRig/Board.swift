/// The board's side of docs/protocol.md section 1 without the gestures: ids, `ping`, `info`, `result`, the error
/// texts of `firmware/src/cmd.c`, and the ring of replies that `result` reads. It handles one line at a time.
struct Board {
    enum Step: Equatable {
        /// The reply line, without its `\n`.
        case reply(String)
        /// A command to run on the simulator; `finish` then gives its reply.
        case run(id: Int, BoardCommand)
    }

    static let lineTooLong = "? err line too long (max 255)"

    private var ring = ReplyRing()

    /// `uptime` goes into the `up=` field of `info`.
    mutating func receive(_ line: String, uptime: Duration) -> Step {
        let (idWord, afterId) = splitWord(line[...])
        let (verb, rest) = splitWord(afterId)
        guard !verb.isEmpty, let id = Int(idWord), Form.result.ranges[0].contains(id) else {
            return .reply("? err usage: <id> <verb> [args]")
        }
        do throws(CommandFailure) {
            switch verb {
            case "ping":
                _ = try Form.ping.integers(rest)
                return .reply(remember(id, "ok"))
            case "info":
                _ = try Form.info.integers(rest)
                let ms = uptime.components.seconds * 1000 + uptime.components.attoseconds / 1_000_000_000_000_000
                return .reply(remember(id, "ok fw=sim ptr=abs ready=1 buttons=0 bonds=1 pair=0 up=\(ms)"))
            case "result":
                let asked = try Form.result.integers(rest)[0]
                guard let stored = ring.text(for: asked) else { throw .unknownId }
                return .reply(remember(id, "ok \(stored)"))
            default:
                guard let command = try BoardCommand.parse(verb: verb, rest: rest) else { throw .unknownCommand }
                return .run(id: id, command)
            }
        } catch {
            return .reply(remember(id, "err \(error.reason)"))
        }
    }

    /// The reply to a command that `receive` gave to run: `ok`, or the failure's reason.
    mutating func finish(id: Int, failure: CommandFailure?) -> String {
        remember(id, failure.map { "err \($0.reason)" } ?? "ok")
    }

    private mutating func remember(_ id: Int, _ text: String) -> String {
        ring.put(id: id, text: text)
        return "\(id) \(text)"
    }
}

/// The last 8 replies that carry an id, as `firmware/src/reply_ring.c`: each without its id and cut at 127 bytes;
/// the newest one wins when several have the same id.
struct ReplyRing {
    static let capacity = 8
    static let maxBytes = 127

    private var entries: [(id: Int, text: String)] = []

    mutating func put(id: Int, text: String) {
        if entries.count == Self.capacity { entries.removeFirst() }
        entries.append((id, String(decoding: text.utf8.prefix(Self.maxBytes), as: UTF8.self)))
    }

    func text(for id: Int) -> String? {
        entries.last { $0.id == id }?.text
    }
}

/// Splits the client's bytes into lines, as `line_buf_put()` in `firmware/src/line.c`: drops `\r`, skips an empty
/// line, and reports a line of more than 255 bytes once, at its `\n`.
struct LineReader {
    enum Event: Equatable {
        case line(String)
        case tooLong
    }

    static let maxBytes = 255

    private var buffer: [UInt8] = []
    private var overflow = false

    mutating func feed(_ bytes: some Sequence<UInt8>) -> [Event] {
        var events: [Event] = []
        for byte in bytes {
            switch byte {
            case UInt8(ascii: "\r"):
                continue
            case UInt8(ascii: "\n"):
                if overflow {
                    events.append(.tooLong)
                } else if !buffer.isEmpty {
                    events.append(.line(String(decoding: buffer, as: UTF8.self)))
                }
                buffer.removeAll(keepingCapacity: true)
                overflow = false
            default:
                if buffer.count < Self.maxBytes {
                    buffer.append(byte)
                } else {
                    overflow = true
                }
            }
        }
        return events
    }
}
