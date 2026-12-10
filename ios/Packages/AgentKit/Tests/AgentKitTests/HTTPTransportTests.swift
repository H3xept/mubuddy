import Foundation
import FrameKit
import Testing

@testable import AgentKit

struct HTTPTransportTests {
    let request = URLRequest(url: URL(string: "https://api.example.com/v1/systemone")!)
    let noDelay: [Duration] = [.zero, .zero]

    @Test(arguments: [429, 502, 503, 529])
    func retriesATransientStatus(status: Int) async throws {
        let transport = FakeTransport([.http(status, "busy"), .http(200, "body")])
        let data = try await transport.send(request, retryDelays: noDelay)
        #expect(String(decoding: data, as: UTF8.self) == "body")
        #expect(await transport.requests.count == 2)
    }

    @Test(arguments: [URLError.Code.networkConnectionLost, .timedOut])
    func retriesALostConnectionAndATimeout(code: URLError.Code) async throws {
        let transport = FakeTransport([.failure(URLError(code)), .http(200, "body")])
        _ = try await transport.send(request, retryDelays: noDelay)
        #expect(await transport.requests.count == 2)
    }

    @Test func givesUpAfterTwoRetries() async {
        let transport = FakeTransport([.http(503, "busy")])
        await #expect(throws: ModelClientError.http(status: 503, message: "busy")) {
            try await transport.send(request, retryDelays: noDelay)
        }
        #expect(await transport.requests.count == 3)
    }

    @Test(arguments: [
        FakeTransport.Reply.http(500, "broken"), .http(401, "bad key"), .failure(URLError(.notConnectedToInternet)),
    ])
    func doesNotRetryOtherFailures(reply: FakeTransport.Reply) async {
        let transport = FakeTransport([reply, .http(200, "body")])
        await #expect(throws: ModelClientError.self) {
            try await transport.send(request, retryDelays: noDelay)
        }
        #expect(await transport.requests.count == 1)
    }

    @Test func doesNotRetryAfterCancellation() async {
        let transport = FakeTransport([.http(503, "busy"), .http(200, "body")])
        let request = request
        let task = Task { try await transport.send(request, retryDelays: [.seconds(30), .seconds(30)]) }
        while await transport.requests.isEmpty { await Task.yield() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await transport.requests.count == 1)
    }

    /// URLSession's timeout limits only the time between bytes; a request that never ends must still end.
    @Test func aRequestEndsAtItsTimeoutInTotal() async {
        let transport = FakeTransport([.stall])
        var request = request
        request.timeoutInterval = 0.1
        let start = ContinuousClock.now
        await #expect(throws: ModelClientError.timeout) {
            try await transport.send(request, retryDelays: noDelay)
        }
        #expect(start.duration(to: .now) < .seconds(5))
        #expect(await transport.requests.count == 3)
    }

    @Test func mapsURLSessionsTimeout() async {
        let transport = FakeTransport([.failure(URLError(.timedOut))])
        await #expect(throws: ModelClientError.timeout) {
            try await transport.send(request, retryDelays: noDelay)
        }
    }

    @Test func sendsAStalledRequestAgain() async throws {
        let transport = FakeTransport([.stall, .http(200, "body")])
        var request = request
        request.timeoutInterval = 0.1
        let data = try await transport.send(request, retryDelays: noDelay)
        #expect(String(decoding: data, as: UTF8.self) == "body")
    }

    /// A provider can echo the key that it refused; the error text reaches run.json and the screen (AGENTS.md rule 16).
    /// The plain body puts the key across the cut at 300 characters.
    @Test(arguments: [
        #"{"error": {"message": "Invalid key sk-sentinel-4711, x-api-key xk-sentinel-0815"}}"#,
        String(repeating: "x", count: 290) + "sk-sentinel-4711 xk-sentinel-0815",
    ])
    func anErrorTextHidesTheKeysOfItsRequest(body: String) async {
        var request = request
        request.setValue("Bearer sk-sentinel-4711", forHTTPHeaderField: "Authorization")
        request.setValue("xk-sentinel-0815", forHTTPHeaderField: "x-api-key")
        do {
            _ = try await FakeTransport(status: 401, body: body).send(request, retryDelays: noDelay)
            Issue.record("a 401 did not throw")
        } catch {
            let text = String(describing: error)
            #expect(text.contains("<key>"))
            #expect(!text.contains("sk-sen") && !text.contains("xk-sen"))
        }
    }

    /// A real `URLSessionTransport` against `FrameServer` on loopback, because only a real task has metrics.
    @Test func aTracedRequestAddsOneHTTPEventWithoutItsKeyOrItsQuery() async throws {
        let token = "trace-test-token", query = "query-secret"
        let server = FrameServer(
            store: FrameStore(), options: .init(port: 0, auth: .token(token), lanAddress: { nil }))
        try await server.start()
        defer { server.stop() }
        _ = server.store.publish(FrameMeta(width: 590, height: 1280)) { Data("jpeg".utf8) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let trace = StepTrace()
        let port = try #require(server.port)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/frame.jpg?note=\(query)")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (_, response) = try await URLSessionTransport(session: session, trace: trace).data(for: request)

        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        // URLSession can deliver the metrics after the data, so wait for them, then for any second event.
        var events = trace.drain()
        let deadline = ContinuousClock.now + .seconds(2)
        while events.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            events = trace.drain()
        }
        try await Task.sleep(for: .milliseconds(100))
        events += trace.drain()
        #expect(events.count == 1)
        let event = try #require(events.first)
        #expect(event.name == "http")
        #expect(event.labels["status"] == "200")
        #expect(event.labels["host"] == "127.0.0.1")
        #expect(event.labels["path"] == "/frame.jpg")
        #expect(event.labels["connection"] == "new")
        #expect(event.numbers["sent_bytes", default: 0] > 0)
        let texts = Array(event.labels.keys) + Array(event.labels.values) + Array(event.numbers.keys) + [event.text]
        #expect(!texts.contains { $0.contains(token) || $0.contains(query) })
    }
}
