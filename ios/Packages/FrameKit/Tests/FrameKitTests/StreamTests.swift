import Foundation
import Testing
@testable import FrameKit

/// An in-memory connection. The test feeds client bytes, reads what the server wrote, and can stall writes
/// to play a client that reads slowly.
final class MemoryTransport: ByteTransport {
    private struct State {
        var incoming: [Data]
        var inputClosed = false
        var receiver: CheckedContinuation<Data?, any Error>?
        var output = Data()
        var writesStalled = false
        var stalledWrite: CheckedContinuation<Void, any Error>?
        var closed = false
    }

    private let state: Locked<State>

    init(_ request: String) {
        state = Locked(State(incoming: [Data(request.utf8)]))
    }

    var output: Data { state.withLock { $0.output } }
    var text: String { String(decoding: output, as: UTF8.self) }
    var isClosed: Bool { state.withLock { $0.closed } }
    var isWriteStalled: Bool { state.withLock { $0.stalledWrite != nil } }

    /// The client closes its side.
    func closeInput() {
        let receiver = state.withLock { s in
            s.inputClosed = true
            defer { s.receiver = nil }
            return s.receiver
        }
        receiver?.resume(returning: nil)
    }

    /// While stalled, a write waits until `stallWrites(false)`, like a socket whose buffer is full.
    func stallWrites(_ stalled: Bool) {
        let write = state.withLock { s in
            s.writesStalled = stalled
            defer { if !stalled { s.stalledWrite = nil } }
            return stalled ? nil : s.stalledWrite
        }
        write?.resume()
    }

    func receive() async throws -> Data? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, any Error>) in
                let ready = state.withLock { s -> Result<Data?, any Error>? in
                    if !s.incoming.isEmpty { return .success(s.incoming.removeFirst()) }
                    if s.inputClosed { return .success(nil) }
                    if Task.isCancelled { return .failure(CancellationError()) }
                    s.receiver = continuation
                    return nil
                }
                if let ready { continuation.resume(with: ready) }
            }
        } onCancel: {
            let receiver = state.withLock { s in
                defer { s.receiver = nil }
                return s.receiver
            }
            receiver?.resume(throwing: CancellationError())
        }
    }

    func send(_ parts: [Data]) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let proceed = state.withLock { s -> Bool in
                    guard s.writesStalled else { return true }
                    s.stalledWrite = continuation
                    return false
                }
                if proceed { continuation.resume() }
            }
        } onCancel: {
            let write = state.withLock { s in
                defer { s.stalledWrite = nil }
                return s.stalledWrite
            }
            write?.resume(throwing: CancellationError())
        }
        state.withLock { s in
            for part in parts { s.output.append(part) }
        }
    }

    func close() async {
        state.withLock { $0.closed = true }
    }
}

/// One multipart part as the client sees it.
struct Part {
    var headers: [String: String]
    var body: Data
}

/// Splits MJPEG output into parts. Checks each part's framing and returns nil if it is broken.
func mjpegParts(_ output: Data) -> [Part]? {
    let text = String(decoding: output, as: UTF8.self)
    guard let headEnd = text.range(of: "\r\n\r\n") else { return [] }
    var parts: [Part] = []
    for chunk in text[headEnd.upperBound...].components(separatedBy: "--frame\r\n").dropFirst() {
        guard let end = chunk.range(of: "\r\n\r\n") else { return nil }
        var headers: [String: String] = [:]
        for line in chunk[..<end.lowerBound].components(separatedBy: "\r\n") {
            let kv = line.split(separator: ":", maxSplits: 1)
            guard kv.count == 2 else { return nil }
            headers[String(kv[0])] = kv[1].trimmingCharacters(in: .whitespaces)
        }
        let rest = chunk[end.upperBound...]
        guard rest.hasSuffix("\r\n") else { return nil }
        // "\r\n" is one Character in Swift, so trim it on the UTF-8 view.
        parts.append(Part(headers: headers, body: Data(rest.utf8.dropLast(2))))
    }
    return parts
}

func partSeqs(_ output: Data) -> [Int] {
    (mjpegParts(output) ?? []).compactMap { $0.headers["X-Frame-Seq"].flatMap(Int.init) }
}

func partSeqs(_ transport: MemoryTransport) -> [Int] {
    partSeqs(transport.output)
}

@Suite struct ConnectionTests {
    private func serve(_ store: FrameStore, _ transport: MemoryTransport, timeout: Duration = .seconds(10)) -> Task<Void, Never> {
        var handler = ConnectionHandler(service: makeService(store: store))
        handler.requestTimeout = timeout
        return Task { await handler.serve(transport) }
    }

    @Test func plainRequestGetsOneResponseAndClose() async {
        let store = FrameStore()
        publish(store, 1)
        let transport = MemoryTransport("GET /frame.jpg HTTP/1.1\r\nAuthorization: Bearer \(testToken)\r\n\r\n")
        await serve(store, transport).value
        #expect(transport.text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(transport.text.hasSuffix("\r\n\r\njpeg-1"))
        #expect(transport.isClosed)
        #expect(store.status().fpsOut == 0.5)
    }

    @Test func oversizedHeadGets431() async {
        let transport = MemoryTransport("GET / HTTP/1.1\r\n" + String(repeating: "X-A: b\r\n", count: 1100))
        await serve(FrameStore(), transport).value
        #expect(transport.text.hasPrefix("HTTP/1.1 431 Request Header Fields Too Large\r\n"))
        #expect(transport.isClosed)
    }

    @Test func idleClientIsDisconnected() async {
        let transport = MemoryTransport("GET /sta")
        let start = ContinuousClock.now
        await serve(FrameStore(), transport, timeout: .milliseconds(50)).value
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(transport.output.isEmpty)
        #expect(transport.isClosed)
    }
}

@Suite struct MJPEGTests {
    private func startStream(_ store: FrameStore, fps: Int = 30) -> (MemoryTransport, Task<Void, Never>) {
        let transport = MemoryTransport("GET /stream?fps=\(fps)&t=\(testToken) HTTP/1.1\r\n\r\n")
        let handler = ConnectionHandler(service: makeService(store: store))
        return (transport, Task { await handler.serve(transport) })
    }

    @Test func sendsOnePartPerNewFrame() async throws {
        let store = FrameStore()
        publish(store, 1)
        let (transport, task) = startStream(store)
        #expect(await eventually { partSeqs(transport) == [1] })
        #expect(store.status().clients == 1)
        publish(store, 2)
        #expect(await eventually { partSeqs(transport) == [1, 2] })

        #expect(transport.text.hasPrefix(
            "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\n"))
        let parts = try #require(mjpegParts(transport.output))
        for (index, part) in parts.enumerated() {
            #expect(part.headers["Content-Type"] == "image/jpeg")
            #expect(part.headers["Content-Length"] == "\(part.body.count)")
            #expect(part.body == fakeJPEG(index + 1))
        }

        transport.closeInput()
        await task.value
        #expect(transport.isClosed)
        #expect(store.status().clients == 0)
    }

    @Test func slowClientSkipsToTheLatestFrame() async throws {
        let store = FrameStore()
        let counters = (1...5).map { _ in Counter() }
        publish(store, 1, counter: counters[0])
        let (transport, task) = startStream(store)
        #expect(await eventually { partSeqs(transport) == [1] })

        // Frame 2 goes out but the client stops reading, so its write stalls.
        transport.stallWrites(true)
        publish(store, 2, counter: counters[1])
        #expect(await eventually { transport.isWriteStalled })
        for n in 3...5 {
            publish(store, n, counter: counters[n - 1])
        }
        transport.stallWrites(false)

        #expect(await eventually { partSeqs(transport) == [1, 2, 5] })
        try await Task.sleep(for: .milliseconds(100))
        #expect(partSeqs(transport) == [1, 2, 5])
        #expect(counters.map(\.value) == [1, 1, 0, 0, 1])
        task.cancel()
        await task.value
    }

    @Test func partsAreRateLimitedToFPS() async throws {
        let store = FrameStore()
        publish(store, 1)
        let (transport, task) = startStream(store, fps: 2)
        #expect(await eventually { partSeqs(transport) == [1] })
        let firstPart = ContinuousClock.now
        publish(store, 2)
        try await Task.sleep(for: .milliseconds(250))
        #expect(partSeqs(transport) == [1], "fps=2 allows the next part 500 ms after the first")
        #expect(await eventually { partSeqs(transport) == [1, 2] })
        #expect(ContinuousClock.now - firstPart >= .milliseconds(400))
        task.cancel()
        await task.value
    }

    @Test func cancellingTheConnectionEndsAWaitingStream() async {
        let store = FrameStore()
        let (transport, task) = startStream(store)
        #expect(await eventually { store.status().clients == 1 })
        task.cancel()
        await task.value
        #expect(store.status().clients == 0)
        #expect(transport.isClosed)
    }
}
