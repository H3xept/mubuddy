import Foundation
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
}
