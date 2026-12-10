import Foundation

/// An OpenAI-compatible chat completions client that sends one prompt and one screenshot.
/// It posts to `{endpoint.baseURL}/chat/completions`.
public struct ModelClient: Sendable {
    public let endpoint: Endpoint
    /// Request timeout in seconds.
    public var timeout: TimeInterval
    /// Off for the settings screen's check, so that it takes at most one timeout.
    var retries = true
    /// Gets one `chat` event per completion that got a 2xx body: the time with the retries, the request's size and,
    /// when the server sends `usage`, its token counts.
    public var trace: StepTrace?
    private let transport: any HTTPTransport

    public init(endpoint: Endpoint, timeout: TimeInterval = 60, transport: any HTTPTransport = URLSessionTransport()) {
        self.endpoint = endpoint
        self.timeout = timeout
        self.transport = transport
    }

    /// Posts `prompt.system` as the system message and `prompt.user` plus the JPEG as a
    /// `data:image/jpeg;base64,...` image in the user message. Returns the assistant text.
    ///
    /// Throws `ModelClientError`, or `CancellationError` when the task is cancelled.
    /// Retries a transient failure, as `HTTPTransport.send` describes.
    public func complete(prompt: Prompt, jpeg: Data) async throws -> String {
        let request = try makeRequest(prompt: prompt, jpeg: jpeg)
        let start = ContinuousClock.now
        let data = try await retries ? transport.send(request) : transport.send(request, retryDelays: [])
        let decoded = try? JSONDecoder().decode(ChatResponse.self, from: data)
        if let trace {
            var numbers = decoded?.usage?.numbers ?? [:]
            numbers["request_bytes"] = Double(request.httpBody?.count ?? 0)
            trace.add("chat", since: start, numbers: numbers)
        }
        guard let decoded else {
            throw ModelClientError.malformedResponse("no chat completion in body: \(errorMessage(in: data))")
        }
        return try Self.assistantText(in: decoded)
    }

    /// The body carries each option that the endpoint sets and no key for one that it leaves unset, so a server
    /// that does not know an option still gets the request it took before.
    func makeRequest(prompt: Prompt, jpeg: Data) throws -> URLRequest {
        var request = endpoint.jsonPost(path: "chat/completions", timeout: timeout)
        let body = ChatRequest(
            model: endpoint.model,
            messages: [
                .init(role: "system", content: .text(prompt.system)),
                .init(
                    role: "user",
                    content: .parts([
                        .text(prompt.user),
                        .image(url: "data:image/jpeg;base64," + jpeg.base64EncodedString()),
                    ])),
            ],
            reasoning: endpoint.reasoningEffort.map { .init(effort: $0.rawValue) },
            maxTokens: endpoint.maxTokens,
            responseFormat: endpoint.jsonMode ? .init(type: "json_object") : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        request.httpBody = try encoder.encode(body)
        return request
    }

    private static func assistantText(in decoded: ChatResponse) throws -> String {
        guard let choice = decoded.choices.first else {
            throw ModelClientError.malformedResponse("no choices")
        }
        let message = choice.message
        let text = message.content?.text ?? ""
        guard !text.isEmpty else {
            if let refusal = message.refusal, !refusal.isEmpty {
                throw ModelClientError.malformedResponse("the model refused: \(refusal)")
            }
            // `max_tokens` counts thinking tokens: a model that thinks past the limit returns no text at all.
            if choice.finishReason == "length" {
                throw ModelClientError.malformedResponse(
                    "the reply limit ended the reply before its text: raise the reply limit or lower the thinking")
            }
            throw ModelClientError.malformedResponse("the assistant message has no text")
        }
        return text
    }
}

// MARK: Wire types

private struct ChatRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: Content
    }

    enum Content: Encodable {
        case text(String)
        case parts([Part])

        func encode(to encoder: any Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case let .text(s): try c.encode(s)
            case let .parts(p): try c.encode(p)
            }
        }
    }

    enum Part: Encodable {
        case text(String)
        case image(url: String)

        private enum Keys: String, CodingKey { case type, text, image_url }
        private struct ImageURL: Encodable { let url: String }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            switch self {
            case let .text(s):
                try c.encode("text", forKey: .type)
                try c.encode(s, forKey: .text)
            case let .image(url):
                try c.encode("image_url", forKey: .type)
                try c.encode(ImageURL(url: url), forKey: .image_url)
            }
        }
    }

    struct Reasoning: Encodable {
        let effort: String
    }

    struct ResponseFormat: Encodable {
        let type: String
    }

    let model: String
    let messages: [Message]
    /// Each nil option is left out of the body.
    let reasoning: Reasoning?
    let maxTokens: Int?
    let responseFormat: ResponseFormat?

    private enum CodingKeys: String, CodingKey {
        case model, messages, reasoning
        case maxTokens = "max_tokens"
        case responseFormat = "response_format"
    }
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        let message: Message
        /// `"length"` when `max_tokens` ended the reply.
        let finishReason: String?

        private enum CodingKeys: String, CodingKey {
            case message
            case finishReason = "finish_reason"
        }
    }

    struct Message: Decodable {
        let content: Content?
        let refusal: String?
    }

    /// Most servers send a string; some send an array of `{"type": "text", "text": ...}` parts.
    enum Content: Decodable {
        case text(String)
        case parts([Part])

        struct Part: Decodable {
            let type: String
            let text: String?
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) {
                self = .text(s)
            } else {
                self = .parts(try c.decode([Part].self))
            }
        }

        var text: String {
            switch self {
            case let .text(s): s
            case let .parts(parts): parts.filter { $0.type == "text" }.compactMap(\.text).joined()
            }
        }
    }

    /// The token counts, and nil when the server sent none or sent them in a shape that this does not read: the
    /// reply's text does not depend on them.
    struct Usage: Decodable {
        struct Details: Decodable {
            let reasoningTokens: Double?

            private enum CodingKeys: String, CodingKey {
                case reasoningTokens = "reasoning_tokens"
            }
        }

        let promptTokens: Double?
        let completionTokens: Double?
        let completionTokensDetails: Details?

        private enum CodingKeys: String, CodingKey {
            case promptTokens = "prompt_tokens"
            case completionTokens = "completion_tokens"
            case completionTokensDetails = "completion_tokens_details"
        }

        /// The counts that the server sent, by their trace names.
        var numbers: [String: Double] {
            var numbers: [String: Double] = [:]
            numbers["prompt_tokens"] = promptTokens
            numbers["completion_tokens"] = completionTokens
            numbers["reasoning_tokens"] = completionTokensDetails?.reasoningTokens
            return numbers
        }
    }

    let choices: [Choice]
    let usage: Usage?

    private enum CodingKeys: String, CodingKey {
        case choices, usage
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        choices = try c.decode([Choice].self, forKey: .choices)
        usage = try? c.decodeIfPresent(Usage.self, forKey: .usage)
    }
}
