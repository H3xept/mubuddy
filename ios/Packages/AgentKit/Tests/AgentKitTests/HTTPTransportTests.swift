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

    @Test func retriesALostConnection() async throws {
        let transport = FakeTransport([.failure(URLError(.networkConnectionLost)), .http(200, "body")])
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
        .failure(URLError(.timedOut)),
    ])
    func doesNotRetryOtherFailures(reply: FakeTransport.Reply) async {
        let transport = FakeTransport([reply, .http(200, "body")])
        await #expect(throws: ModelClientError.self) {
            try await transport.send(request, retryDelays: noDelay)
        }
        #expect(await transport.requests.count == 1)
    }

    @Test func doesNotRetryAfterCancellation() async {
        let transport = FakeTransport([.http(503, "busy"), .http(200, "body")], onRequest: cancelCurrentTask)
        let request = request
        let result = await Task { try await transport.send(request, retryDelays: [.seconds(30), .seconds(30)]) }.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(await transport.requests.count == 1)
    }
}
