import Foundation

/// One client connection as a byte pipe. `NWTransport` wraps an `NWConnection`; tests use an in-memory pipe.
protocol ByteTransport: Sendable {
    /// The next bytes from the client, or `nil` once the client has closed its side.
    func receive() async throws -> Data?
    /// Writes `parts` in order and returns once the last one has been handed to the network stack.
    /// The MJPEG loop relies on this to hold at most the frame being written.
    func send(_ parts: [Data]) async throws
    /// Closes the connection after pending writes.
    func close() async
}

/// Serves one connection: read one request, reply, close. `/stream` keeps the connection until the client leaves.
struct ConnectionHandler: Sendable {
    let service: FrameService
    /// A client that has not sent a complete request by then is disconnected.
    var requestTimeout: Duration = .seconds(10)

    private static let crlf = Data("\r\n".utf8)

    private enum ReadOutcome: Sendable {
        case request(HTTPRequest)
        case failure(status: Int)
        case closed
    }

    func serve<T: ByteTransport>(_ transport: T) async {
        switch await readRequest(transport) {
        case .request(let request):
            switch await service.respond(to: request) {
            case .response(let response):
                try? await transport.send(response.wireParts)
            case .frame(let response):
                if (try? await transport.send(response.wireParts)) != nil {
                    service.store.noteFrameSent()
                }
            case .stream(let fps):
                await stream(fps: fps, to: transport)
            }
        case .failure(let status):
            try? await transport.send(HTTPResponse.error(status, HTTPResponse.reason(status).lowercased()).wireParts)
        case .closed:
            break
        }
        await transport.close()
    }

    private func readRequest<T: ByteTransport>(_ transport: T) async -> ReadOutcome {
        await withTaskGroup(of: ReadOutcome.self) { group in
            group.addTask {
                var parser = HTTPRequestParser()
                while let bytes = try? await transport.receive() {
                    switch parser.feed(bytes) {
                    case .needMore: continue
                    case .request(let request): return .request(request)
                    case .failure(let status): return .failure(status: status)
                    }
                }
                return .closed
            }
            group.addTask { [requestTimeout] in
                try? await Task.sleep(for: requestTimeout)
                return .closed
            }
            let first = await group.next() ?? .closed
            group.cancelAll()
            return first
        }
    }

    /// Sends the multipart head, then pumps frames until the client closes, a write fails, or the task is cancelled.
    private func stream<T: ByteTransport>(fps: Int, to transport: T) async {
        let store = service.store
        guard (try? await transport.send([HTTPResponse.streamHead])) != nil else { return }
        store.clientBegan()
        defer { store.clientEnded() }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await Self.pumpFrames(store, fps: fps, to: transport) }
            group.addTask {
                // The client sends nothing more; a nil or an error here means it went away.
                while (try? await transport.receive()) != nil {}
            }
            await group.next()
            group.cancelAll()
        }
    }

    /// Waits for a frame newer than the last one sent, waits out the fps interval, then sends whatever is latest
    /// at that moment. A client that reads slowly makes `send` return late, so it skips every frame published
    /// in between instead of queueing them.
    static func pumpFrames<T: ByteTransport>(_ store: FrameStore, fps: Int, to transport: T) async {
        let clock = ContinuousClock()
        let interval = Duration.seconds(1) / fps
        var lastSent: UInt64 = 0
        var notBefore = clock.now
        while await store.waitForFrame(after: lastSent) {
            if clock.now < notBefore {
                do { try await clock.sleep(until: notBefore) } catch { return }
            }
            let frame: EncodedFrame
            do {
                guard let latest = try await store.latestJPEG() else { return }
                frame = latest
            } catch {
                // Skip a frame that fails to encode and wait for the next one.
                lastSent = store.seq
                continue
            }
            notBefore = clock.now + interval
            let partHead = "--frame\r\nContent-Type: image/jpeg\r\nContent-Length: \(frame.jpeg.count)\r\n"
                + "X-Frame-Seq: \(frame.seq)\r\n\r\n"
            do {
                try await transport.send([Data(partHead.utf8), frame.jpeg, crlf])
            } catch {
                return
            }
            store.noteFrameSent()
            lastSent = frame.seq
        }
    }
}
