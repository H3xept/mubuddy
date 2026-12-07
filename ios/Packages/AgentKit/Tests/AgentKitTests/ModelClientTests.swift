import Foundation
import Testing

@testable import AgentKit

/// Records each request and answers with a canned result.
actor FakeTransport: HTTPTransport {
    private let respond: @Sendable (URLRequest) throws -> (Data, URLResponse)
    private(set) var requests: [URLRequest] = []

    init(respond: @escaping @Sendable (URLRequest) throws -> (Data, URLResponse)) {
        self.respond = respond
    }

    init(status: Int, body: String) {
        self.init { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    init(error: any Error & Sendable) {
        self.init { _ in throw error }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        return try respond(request)
    }
}

struct ModelClientTests {
    let prompt = Prompt(system: "SYSTEM TEXT", user: "USER TEXT")
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFB, 0xFF, 0xD9])
    let okBody = #"{"choices": [{"index": 0, "message": {"role": "assistant", "content": "{\"action\": \"home\"}"}}]}"#

    func client(
        _ transport: FakeTransport, baseURL: String = "https://api.example.com/v1", apiKey: String = "sk-test",
        requestJSONObject: Bool = false
    ) -> ModelClient {
        ModelClient(
            config: ModelClientConfig(
                baseURL: URL(string: baseURL)!, model: "gpt-test", apiKey: apiKey, timeout: 42,
                requestJSONObject: requestJSONObject),
            transport: transport)
    }

    func sentBody(_ transport: FakeTransport) async throws -> [String: Any] {
        let request = try #require(await transport.requests.first)
        let body = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    @Test func sendsChatCompletionRequest() async throws {
        let transport = FakeTransport(status: 200, body: okBody)

        let text = try await client(transport).complete(prompt: prompt, jpeg: jpeg)

        #expect(text == #"{"action": "home"}"#)
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.timeoutInterval == 42)

        let body = try await sentBody(transport)
        #expect(body["model"] as? String == "gpt-test")
        #expect(body["response_format"] == nil)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        #expect(messages[0]["content"] as? String == "SYSTEM TEXT")
        #expect(messages[1]["role"] as? String == "user")
        let parts = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(parts.count == 2)
        #expect(parts[0]["type"] as? String == "text")
        #expect(parts[0]["text"] as? String == "USER TEXT")
        #expect(parts[1]["type"] as? String == "image_url")
        let imageURL = try #require(parts[1]["image_url"] as? [String: Any])
        #expect(imageURL["url"] as? String == "data:image/jpeg;base64,/9j/4AAQ+//Z")
    }

    @Test func joinsBaseURLWithTrailingSlash() async throws {
        let transport = FakeTransport(status: 200, body: okBody)
        _ = try await client(transport, baseURL: "http://192.168.1.5:8080/v1/").complete(prompt: prompt, jpeg: jpeg)
        #expect(await transport.requests.first?.url?.absoluteString == "http://192.168.1.5:8080/v1/chat/completions")
    }

    @Test func omitsAuthorizationWithoutKey() async throws {
        let transport = FakeTransport(status: 200, body: okBody)
        _ = try await client(transport, apiKey: "").complete(prompt: prompt, jpeg: jpeg)
        #expect(await transport.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func requestsJSONObjectWhenEnabled() async throws {
        let transport = FakeTransport(status: 200, body: okBody)
        _ = try await client(transport, requestJSONObject: true).complete(prompt: prompt, jpeg: jpeg)
        let format = try await sentBody(transport)["response_format"] as? [String: Any]
        #expect(format?["type"] as? String == "json_object")
    }

    @Test func joinsContentParts() async throws {
        let body = #"{"choices": [{"message": {"content": [{"type": "text", "text": "{\"action\":"}, {"type": "text", "text": " \"home\"}"}]}}]}"#
        let text = try await client(FakeTransport(status: 200, body: body)).complete(prompt: prompt, jpeg: jpeg)
        #expect(text == #"{"action": "home"}"#)
    }

    @Test(arguments: [
        (401, #"{"error": {"message": "Incorrect API key provided", "type": "invalid_request_error"}}"#,
         ModelClientError.http(status: 401, message: "Incorrect API key provided")),
        (429, #"{"error": "rate limited"}"#, .http(status: 429, message: "rate limited")),
        (502, "  Bad Gateway\n", .http(status: 502, message: "Bad Gateway")),
        (500, "", .http(status: 500, message: "empty body")),
    ])
    func mapsHTTPErrors(status: Int, body: String, expected: ModelClientError) async {
        await #expect(throws: expected) {
            try await client(FakeTransport(status: status, body: body)).complete(prompt: prompt, jpeg: jpeg)
        }
    }

    @Test func mapsTimeout() async {
        await #expect(throws: ModelClientError.timeout) {
            try await client(FakeTransport(error: URLError(.timedOut))).complete(prompt: prompt, jpeg: jpeg)
        }
    }

    @Test func mapsNetworkFailure() async {
        let error = await #expect(throws: ModelClientError.self) {
            try await client(FakeTransport(error: URLError(.notConnectedToInternet))).complete(prompt: prompt, jpeg: jpeg)
        }
        guard case .network = error else {
            Issue.record("expected .network, got \(String(describing: error))")
            return
        }
    }

    @Test func passesCancellationThrough() async {
        await #expect(throws: CancellationError.self) {
            try await client(FakeTransport(error: URLError(.cancelled))).complete(prompt: prompt, jpeg: jpeg)
        }
    }

    @Test(arguments: [
        ("<html>gateway</html>", "no chat completion in body: <html>gateway</html>"),
        (#"{"choices": []}"#, "no choices"),
        (#"{"choices": [{"message": {"content": null, "refusal": "I can't help with that."}}]}"#,
         "the model refused: I can't help with that."),
        (#"{"choices": [{"message": {"content": ""}}]}"#, "the assistant message has no text"),
    ])
    func mapsMalformedResponses(body: String, message: String) async {
        await #expect(throws: ModelClientError.malformedResponse(message)) {
            try await client(FakeTransport(status: 200, body: body)).complete(prompt: prompt, jpeg: jpeg)
        }
    }
}
