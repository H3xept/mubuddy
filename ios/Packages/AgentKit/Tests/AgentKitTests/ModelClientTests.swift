import Foundation
import Testing

@testable import AgentKit

struct ModelClientTests {
    let prompt = Prompt(system: "SYSTEM TEXT", user: "USER TEXT")
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFB, 0xFF, 0xD9])
    let okBody = #"{"choices": [{"index": 0, "message": {"role": "assistant", "content": "{\"action\": \"home\"}"}}]}"#

    func client(
        _ transport: FakeTransport, baseURL: String = "https://api.example.com/v1", apiKey: String = "sk-test"
    ) -> ModelClient {
        ModelClient(
            endpoint: Endpoint(baseURL: URL(string: baseURL)!, model: "gpt-test", apiKey: apiKey), timeout: 42,
            transport: transport)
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

        let body = request.jsonBody
        #expect(body["model"] as? String == "gpt-test")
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

    @Test func sendsTheOptionsThatTheEndpointSets() async throws {
        let transport = FakeTransport(status: 200, body: okBody)
        let endpoint = Endpoint(
            baseURL: URL(string: "https://api.example.com/v1")!, model: "gpt-test", reasoningEffort: .off,
            maxTokens: 900, jsonMode: true)
        _ = try await ModelClient(endpoint: endpoint, transport: transport).complete(prompt: prompt, jpeg: jpeg)

        let body = try #require(await transport.requests.first).jsonBody
        #expect((body["reasoning"] as? [String: Any])?["effort"] as? String == "none")
        #expect(body["max_tokens"] as? Int == 900)
        #expect((body["response_format"] as? [String: Any])?["type"] as? String == "json_object")
    }

    /// A server that does not know an option may refuse the request, so an unset option sends no key at all.
    @Test func omitsTheOptionsThatTheEndpointLeavesUnset() async throws {
        let transport = FakeTransport(status: 200, body: okBody)
        _ = try await client(transport).complete(prompt: prompt, jpeg: jpeg)

        let body = try #require(await transport.requests.first).jsonBody
        #expect(Set(body.keys) == ["model", "messages"])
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

    @Test func joinsContentParts() async throws {
        let body = #"{"choices": [{"message": {"content": [{"type": "text", "text": "{\"action\":"}, {"type": "text", "text": " \"home\"}"}]}}]}"#
        let text = try await client(FakeTransport(status: 200, body: body)).complete(prompt: prompt, jpeg: jpeg)
        #expect(text == #"{"action": "home"}"#)
    }

    @Test(arguments: [
        (401, #"{"error": {"message": "Incorrect API key provided", "type": "invalid_request_error"}}"#,
         ModelClientError.http(status: 401, message: "Incorrect API key provided")),
        (403, #"{"error": "forbidden"}"#, .http(status: 403, message: "forbidden")),
        (401, #"{"detail": "Invalid API key"}"#, .http(status: 401, message: "Invalid API key")),
        (400, #"{"detail": {"error_type": "api_usage_error", "message": "Unknown model: jev-x"}}"#,
         .http(status: 400, message: "Unknown model: jev-x")),
        (404, "  Not Found\n", .http(status: 404, message: "Not Found")),
        (500, "", .http(status: 500, message: "empty body")),
    ])
    func mapsHTTPErrors(status: Int, body: String, expected: ModelClientError) async {
        await #expect(throws: expected) {
            try await client(FakeTransport(status: status, body: body)).complete(prompt: prompt, jpeg: jpeg)
        }
    }

    /// URLSession cancels a request itself too, e.g. when its session is invalidated: without a cancelled task that is
    /// a network error, which tells the user more than a cancellation.
    @Test(arguments: [URLError.Code.notConnectedToInternet, .cancelled])
    func mapsNetworkFailure(code: URLError.Code) async {
        let error = await #expect(throws: ModelClientError.self) {
            try await client(FakeTransport(error: URLError(code))).complete(prompt: prompt, jpeg: jpeg)
        }
        guard case .network = error else {
            Issue.record("expected .network, got \(String(describing: error))")
            return
        }
    }

    @Test func aCancelledTaskThrowsCancellation() async {
        let client = client(FakeTransport(error: URLError(.cancelled)))
        let (prompt, jpeg) = (prompt, jpeg)
        let task = Task {
            cancelCurrentTask()
            return try await client.complete(prompt: prompt, jpeg: jpeg)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test(arguments: [
        ("<html>gateway</html>", "no chat completion in body: <html>gateway</html>"),
        (#"{"choices": []}"#, "no choices"),
        (#"{"choices": [{"message": {"content": null, "refusal": "I can't help with that."}}]}"#,
         "the model refused: I can't help with that."),
        (#"{"choices": [{"message": {"content": ""}}]}"#, "the assistant message has no text"),
        (#"{"choices": [{"message": {"content": ""}, "finish_reason": "length"}]}"#,
         "the reply limit ended the reply before its text: raise the reply limit or lower the thinking"),
        (#"{"choices": [{"message": {"content": null}, "finish_reason": "length"}]}"#,
         "the reply limit ended the reply before its text: raise the reply limit or lower the thinking"),
    ])
    func mapsMalformedResponses(body: String, message: String) async {
        await #expect(throws: ModelClientError.malformedResponse(message)) {
            try await client(FakeTransport(status: 200, body: body)).complete(prompt: prompt, jpeg: jpeg)
        }
    }

    @Test func aCompletionAddsAChatEventWithTheTokenCountsOfUsage() async throws {
        let body = #"""
            {"choices": [{"message": {"content": "hi"}}], "usage": {"prompt_tokens": 1200, "completion_tokens": 80,
             "completion_tokens_details": {"reasoning_tokens": 50}}}
            """#
        let transport = FakeTransport(status: 200, body: body)
        var traced = client(transport)
        traced.trace = StepTrace()

        #expect(try await traced.complete(prompt: prompt, jpeg: jpeg) == "hi")
        let sent = try #require(await transport.requests.first?.httpBody)
        let events = try #require(traced.trace).drain()
        #expect(events.map(\.name) == ["chat"])
        #expect(events.first?.numbers == [
            "request_bytes": Double(sent.count), "prompt_tokens": 1200, "completion_tokens": 80,
            "reasoning_tokens": 50,
        ])
    }

    @Test(arguments: [
        #"{"choices": [{"message": {"content": "hi"}}]}"#,
        // A server's own shape of `usage` must not cost the reply.
        #"{"choices": [{"message": {"content": "hi"}}], "usage": {"prompt_tokens": "many"}}"#,
    ])
    func aCompletionWithoutReadableUsageStillAddsItsChatEvent(body: String) async throws {
        let transport = FakeTransport(status: 200, body: body)
        var traced = client(transport)
        traced.trace = StepTrace()

        #expect(try await traced.complete(prompt: prompt, jpeg: jpeg) == "hi")
        let sent = try #require(await transport.requests.first?.httpBody)
        let events = try #require(traced.trace).drain()
        #expect(events.map(\.name) == ["chat"])
        #expect(events.first?.numbers == ["request_bytes": Double(sent.count)])
    }
}
