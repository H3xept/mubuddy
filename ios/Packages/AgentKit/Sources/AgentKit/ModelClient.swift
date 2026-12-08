import Foundation

/// An OpenAI-compatible chat completions client that sends one prompt and one screenshot.
/// It posts to `{endpoint.baseURL}/chat/completions`.
public struct ModelClient: Sendable {
    public let endpoint: Endpoint
    /// Request timeout in seconds.
    public var timeout: TimeInterval
    /// Adds `"response_format": {"type": "json_object"}` to the body. Off by default,
    /// because not every OpenAI-compatible server accepts it.
    public var requestJSONObject: Bool
    private let transport: any HTTPTransport

    public init(
        endpoint: Endpoint, timeout: TimeInterval = 60, requestJSONObject: Bool = false,
        transport: any HTTPTransport = URLSessionTransport()
    ) {
        self.endpoint = endpoint
        self.timeout = timeout
        self.requestJSONObject = requestJSONObject
        self.transport = transport
    }

    /// Posts `prompt.system` as the system message and `prompt.user` plus the JPEG as a
    /// `data:image/jpeg;base64,...` image in the user message. Returns the assistant text.
    ///
    /// Throws `ModelClientError`, or `CancellationError` when the task or request is cancelled.
    /// Retries a transient failure, as `HTTPTransport.send` describes.
    public func complete(prompt: Prompt, jpeg: Data) async throws -> String {
        try Self.assistantText(in: await transport.send(makeRequest(prompt: prompt, jpeg: jpeg)))
    }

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
            responseFormat: requestJSONObject ? .init(type: "json_object") : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        request.httpBody = try encoder.encode(body)
        return request
    }

    static func assistantText(in data: Data) throws -> String {
        let decoded: ChatResponse
        do {
            decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        } catch {
            throw ModelClientError.malformedResponse("no chat completion in body: \(errorMessage(in: data))")
        }
        guard let message = decoded.choices.first?.message else {
            throw ModelClientError.malformedResponse("no choices")
        }
        let text = message.content?.text ?? ""
        guard !text.isEmpty else {
            if let refusal = message.refusal, !refusal.isEmpty {
                throw ModelClientError.malformedResponse("the model refused: \(refusal)")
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

    struct ResponseFormat: Encodable {
        let type: String
    }

    let model: String
    let messages: [Message]
    let responseFormat: ResponseFormat?

    private enum CodingKeys: String, CodingKey {
        case model, messages
        case responseFormat = "response_format"
    }
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        let message: Message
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

    let choices: [Choice]
}
