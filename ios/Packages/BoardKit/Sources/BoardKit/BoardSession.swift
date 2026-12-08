import Foundation

/// The state of the link to the board.
public enum LinkState: Equatable, Sendable {
    /// No board found: the iPhone is not connected to it, and no identifier is stored.
    case searching
    /// A connect is pending, or the link discovers the service and subscribes.
    case connecting
    /// Both subscriptions are confirmed. The session writes chunks of `writeLength` bytes.
    case ready(writeLength: Int)
    case poweredOff
    case unauthorized
    case unsupported
    case resetting
    /// The host shows: forget the board on the iPhone and pair again.
    case unavailable(UnavailableReason)

    public var isReady: Bool {
        if case .ready = self { true } else { false }
    }
}

public enum UnavailableReason: Equatable, Sendable {
    /// The command service or a characteristic is missing after a second discovery.
    case gattOutOfDate
    /// The board refused a subscription with this ATT code (nil: a CoreBluetooth error).
    case subscribeRefused(attCode: Int?)
}

/// Everything a transport reports, in the order it happened.
public enum LinkEvent: Sendable {
    /// A state other than `ready` fails every pending write.
    case state(LinkState)
    case writeAcknowledged
    /// The board refused a write with this ATT error code, or CoreBluetooth failed it (nil).
    case writeFailed(attCode: Int?)
    /// A `reply` notification: part of a line, or several lines.
    case reply(Data)
    /// A `status` notification.
    case status(Data)
}

/// The link under a `BoardSession`: `BoardLink` on a device, a fake in tests.
public protocol BoardTransport: Sendable {
    /// Every event, in order. The session reads it once.
    var events: AsyncStream<LinkEvent> { get }
    /// Writes one chunk to `cmd` with response. The result arrives as an event.
    func write(_ chunk: Data)
}

/// Sends command lines to the board, one at a time, and returns each reply.
/// docs/protocol.md section 1, "Client rules", is the specification.
public actor BoardSession {
    /// The longest command: a line holds 255 bytes, and an id with its space takes up to 11.
    public static let maxCommandBytes = 244
    /// The largest command id.
    public static let maxId = 2_147_483_647
    static let busyRetries: [Duration] = [.milliseconds(100), .milliseconds(200), .milliseconds(400), .milliseconds(800)]
    static let replyMargin = Duration.seconds(2)
    static let reconnectWait = Duration.seconds(8)
    /// Overflows the board's line buffer, so that the board drops a partial line that a failed
    /// write left. The board answers `? err line too long (max 255)`, which the session ignores.
    static let flush = Data(repeating: UInt8(ascii: " "), count: 256) + Data("\n".utf8)

    private let transport: any BoardTransport
    private let sleep: @Sendable (Duration) async throws -> Void
    private let states = Broadcast(LinkState.searching)
    private let statuses = Broadcast<BoardStatus?>(nil)
    private var link = LinkState.searching
    private var splitter = LineSplitter()
    private var nextId: Int
    /// The board may hold a partial line from this session.
    private var dirty = false

    private var queue: [Job] = []
    private var current: Job?
    private var draining = false
    private var jobCount = 0
    private var signals: [Signal] = []
    private var waiter: CheckedContinuation<Signal, Never>?
    private var timer: Task<Void, Never>?
    private var timerToken = 0

    /// - Parameters:
    ///   - firstId: the first command id; random by default.
    ///   - sleep: the time source of every deadline and retry.
    public init(
        transport: some BoardTransport,
        firstId: Int = .random(in: 0...BoardSession.maxId),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.transport = transport
        self.sleep = sleep
        nextId = firstId
        let events = transport.events
        Task { [weak self] in
            for await event in events {
                guard let self else { return }
                await self.handle(event)
            }
        }
    }

    /// Sends one command line, without id and `\n`, and returns the reply detail on `ok`.
    /// A task that is cancelled already writes nothing and gets `cancelled`.
    public func send(_ command: String) async throws(BoardError) -> String {
        let bytes = command.utf8
        guard !bytes.contains(10), !bytes.contains(13), bytes.count <= Self.maxCommandBytes,
              bytes.contains(where: { $0 != UInt8(ascii: " ") })
        else {
            throw .invalidCommand
        }
        guard link.isReady else {
            throw .notConnected
        }
        return try await run(command, budget: runBudget(for: command), first: false).get()
    }

    /// Fails every queued command and the one in flight with `cancelled`. With the link ready,
    /// writes `reset` after the current line's chunks, and returns at its reply or deadline.
    public func abort() async {
        for job in queue {
            job.finish(.failure(.cancelled))
        }
        queue.removeAll()
        var budget = runBudget(for: "reset")
        if let current {
            current.finish(.failure(.cancelled))
            current.interrupted = true
            post(.interrupt)
            // The board runs reset after the current command.
            budget += current.budget
        }
        guard link.isReady else { return }
        _ = await run("reset", budget: budget, first: true)
    }

    /// A new stream of link states; it starts with the current one.
    public nonisolated func stateUpdates() -> AsyncStream<LinkState> {
        states.stream()
    }

    /// A new stream of board status values; it starts with the current one. Nil while the
    /// link is not ready.
    public nonisolated func statusUpdates() -> AsyncStream<BoardStatus?> {
        statuses.stream()
    }

    // MARK: - Queue

    private final class Job {
        let number: Int
        let command: String
        let budget: Duration
        var caller: CheckedContinuation<Result<String, BoardError>, Never>?
        var interrupted = false

        init(number: Int, command: String, budget: Duration) {
            self.number = number
            self.command = command
            self.budget = budget
        }

        func finish(_ result: Result<String, BoardError>) {
            caller?.resume(returning: result)
            caller = nil
        }
    }

    private func run(_ command: String, budget: Duration, first: Bool) async -> Result<String, BoardError> {
        jobCount += 1
        let job = Job(number: jobCount, command: command, budget: budget)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { caller in
                // For a task cancelled already, `onCancel` reaches the actor later, possibly after the drain wrote the line.
                guard !Task.isCancelled else {
                    return caller.resume(returning: .failure(.cancelled))
                }
                job.caller = caller
                queue.insert(job, at: first ? 0 : queue.count)
                if !draining {
                    draining = true
                    Task { await drain() }
                }
            }
        } onCancel: { [number = job.number] in
            Task { await self.cancel(number) }
        }
    }

    /// The caller is gone at once; a job in flight runs on, so that its late reply is dropped.
    private func cancel(_ number: Int) {
        if let index = queue.firstIndex(where: { $0.number == number }) {
            queue.remove(at: index).finish(.failure(.cancelled))
        } else if current?.number == number {
            current?.finish(.failure(.cancelled))
        }
    }

    private func drain() async {
        while !queue.isEmpty {
            let job = queue.removeFirst()
            current = job
            job.finish(await execute(job))
            current = nil
        }
        draining = false
    }

    private func execute(_ job: Job) async -> Result<String, BoardError> {
        for (index, delay) in ([.zero] + Self.busyRetries).enumerated() {
            if index > 0, await wait(delay, untilReady: false) == .interrupted {
                return .failure(.cancelled)
            }
            guard link.isReady else {
                return .failure(index == 0 ? .notConnected : .notRun(.linkLost))
            }
            let (id, end) = await attempt(job.command, budget: job.budget)
            switch end {
            case .reply(let text):
                let result = parseReply(text)
                // A busy command did not run: retry it, unless nobody waits for it.
                if result != .failure(.board(.busy, detail: nil)) || job.caller == nil || job.interrupted {
                    return result
                }
            case .damaged(let reason):
                return .failure(.protocolError(reason))
            case .noReply:
                return .failure(.outcomeUnknown(.noReply))
            case .cutOff:
                return .failure(.notRun(.linkLost))
            case .writeFailed(let code):
                return .failure(.notRun(.writeFailed(attCode: code)))
            case .interrupted:
                return .failure(.cancelled)
            case .down(let acked):
                return await recover(id, budget: job.budget, acked: acked)
            }
        }
        return .failure(.notRun(.busy))
    }

    /// The link went down after the last chunk was written: ask the board once with `result`.
    private func recover(_ id: Int, budget: Duration, acked: Bool) async -> Result<String, BoardError> {
        let unknown = BoardError.outcomeUnknown(.disconnected)
        switch await wait(Self.reconnectWait, untilReady: true) {
        case .interrupted: return .failure(.cancelled)
        case .timeout: return .failure(unknown)
        case .ready: break
        }
        switch await attempt("result \(id)", budget: budget).end {
        case .reply(let text) where text.hasPrefix("ok "):
            return parseReply(text.dropFirst(3))
        case .reply("err unknown id"):
            // Without the acknowledgement the line may never have reached the board.
            return .failure(acked ? unknown : .notRun(.linkLost))
        case .interrupted:
            return .failure(.cancelled)
        default:
            return .failure(unknown)
        }
    }

    // MARK: - One line

    private enum End {
        case reply(Substring)
        case damaged(String)
        case noReply
        /// The link went down before the last chunk was written.
        case cutOff
        case writeFailed(Int?)
        /// The link went down after the last chunk was written.
        case down(acked: Bool)
        case interrupted
    }

    /// Writes one line with a fresh id and waits for its reply, deadline, or the link going down.
    private func attempt(_ command: String, budget: Duration) async -> (id: Int, end: End) {
        let id = nextId
        nextId = id == Self.maxId ? 0 : id + 1
        guard case .ready(let length) = link else { return (id, .cutOff) }
        signals.removeAll()
        defer { disarm() }

        var bytes = dirty ? Self.flush : Data()
        bytes.append(contentsOf: "\(id) \(command)\n".utf8)
        let chunks = stride(from: 0, to: bytes.count, by: length).map {
            bytes.subdata(in: $0..<min($0 + length, bytes.count))
        }
        var written = 1
        var acked = 0
        // A reply can arrive before the last acknowledgement.
        var answer: End?
        transport.write(chunks[0])
        while true {
            switch await next() {
            case .acked:
                acked += 1
                if written < chunks.count {
                    transport.write(chunks[written])
                    written += 1
                    continue
                }
                dirty = false
                if let answer { return (id, answer) }
                if current?.interrupted == true { return (id, .interrupted) }
                arm(budget + Self.replyMargin)
            case .writeFailed(let code):
                dirty = true
                return (id, answer ?? .writeFailed(code))
            case .reply(let replyId, let text) where replyId == id:
                answer = .reply(text)
                if acked == chunks.count { return (id, .reply(text)) }
            case .damaged(let reason):
                answer = answer ?? .damaged(reason)
                if acked == chunks.count { return (id, .damaged(reason)) }
            case .link(let state) where !state.isReady:
                if let answer { return (id, answer) }
                dirty = dirty || acked < chunks.count
                return (id, written < chunks.count ? .cutOff : .down(acked: acked == chunks.count))
            case .interrupt where acked == chunks.count:
                return (id, .interrupted)
            case .timeout(let token) where token == timerToken:
                return (id, .noReply)
            default:
                continue
            }
        }
    }

    // MARK: - Events and timers

    private enum Signal {
        case acked
        case writeFailed(Int?)
        case reply(id: Int, text: Substring)
        case damaged(String)
        case link(LinkState)
        case timeout(Int)
        case interrupt
    }

    private enum Wake {
        case ready, timeout, interrupted
    }

    private func handle(_ event: LinkEvent) {
        switch event {
        case .state(let state):
            link = state
            if !state.isReady {
                splitter.reset()
                statuses.send(nil)
            }
            states.send(state)
            post(.link(state))
        case .writeAcknowledged:
            post(.acked)
        case .writeFailed(let code):
            post(.writeFailed(code))
        case .reply(let data):
            for line in splitter.feed(data) {
                switch ReplyLine(line) {
                case .reply(let id, let text):
                    post(.reply(id: id, text: text))
                case .noId(let reason) where !reason.hasPrefix("line too long"):
                    post(.damaged(String(reason)))
                default:
                    break
                }
            }
        case .status(let data):
            if let status = BoardStatus(data) {
                statuses.send(status)
            }
        }
    }

    /// Signals reach only a running job.
    private func post(_ signal: Signal) {
        guard current != nil else { return }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: signal)
        } else {
            signals.append(signal)
        }
    }

    private func next() async -> Signal {
        if !signals.isEmpty {
            return signals.removeFirst()
        }
        return await withCheckedContinuation { waiter = $0 }
    }

    /// Waits for `limit`, or with `untilReady` until the link is ready.
    private func wait(_ limit: Duration, untilReady: Bool) async -> Wake {
        if current?.interrupted == true { return .interrupted }
        if untilReady, link.isReady { return .ready }
        signals.removeAll()
        arm(limit)
        defer { disarm() }
        while true {
            switch await next() {
            case .timeout(let token) where token == timerToken: return .timeout
            case .interrupt: return .interrupted
            case .link(let state) where untilReady && state.isReady: return .ready
            default: continue
            }
        }
    }

    private func arm(_ duration: Duration) {
        disarm()
        let token = timerToken
        timer = Task { [sleep] in
            do { try await sleep(duration) } catch { return }
            post(.timeout(token))
        }
    }

    private func disarm() {
        timerToken += 1
        timer?.cancel()
        timer = nil
    }
}
