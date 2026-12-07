import Foundation

/// Sends HTTP requests. `URLSessionTransport` is the real one; tests inject a fake.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

public struct ModelClientConfig: Equatable, Sendable {
    /// The API root, e.g. `https://api.openai.com/v1`. The client posts to `{baseURL}/chat/completions`.
    public var baseURL: URL
    public var model: String
    /// Sent as `Authorization: Bearer <apiKey>`. An empty key sends no `Authorization` header.
    public var apiKey: String
    /// Request timeout in seconds.
    public var timeout: TimeInterval
    /// Adds `"response_format": {"type": "json_object"}` to the body. Off by default,
    /// because not every OpenAI-compatible server accepts it.
    public var requestJSONObject: Bool

    public init(
        baseURL: URL, model: String, apiKey: String, timeout: TimeInterval = 60,
        requestJSONObject: Bool = false
    ) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.timeout = timeout
        self.requestJSONObject = requestJSONObject
    }
}

public enum ModelClientError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The server answered with a non-2xx status. `message` is the API error message,
    /// or the start of the body when it has none.
    case http(status: Int, message: String)
    /// The request took longer than `ModelClientConfig.timeout`.
    case timeout
    /// The request did not complete, e.g. no connection or a TLS failure.
    case network(String)
    /// A 2xx response that is not a chat completion with assistant text.
    case malformedResponse(String)

    public var description: String {
        switch self {
        case let .http(status, message): "Model server error \(status): \(message)"
        case .timeout: "The model server did not answer in time."
        case let .network(message): "Cannot reach the model server: \(message)"
        case let .malformedResponse(message): "Unexpected model server response: \(message)"
        }
    }
}

/// An OpenAI-compatible chat completions client that sends one prompt and one screenshot.
public struct ModelClient: Sendable {
    public let config: ModelClientConfig
    private let transport: any HTTPTransport

    public init(config: ModelClientConfig, transport: any HTTPTransport = URLSessionTransport()) {
        self.config = config
        self.transport = transport
    }

    /// Posts `prompt.system` as the system message and `prompt.user` plus the JPEG as a
    /// `data:image/jpeg;base64,...` image in the user message. Returns the assistant text.
    ///
    /// Throws `ModelClientError`, or `CancellationError` when the task or request is cancelled.
    public func complete(prompt: Prompt, jpeg: Data) async throws -> String {
        let request = try makeRequest(prompt: prompt, jpeg: jpeg)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw ModelClientError.timeout
            case .cancelled: throw CancellationError()
            default: throw ModelClientError.network(error.localizedDescription)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ModelClientError.network(String(describing: error))
        }
        guard let http = response as? HTTPURLResponse else {
            throw ModelClientError.malformedResponse("not an HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ModelClientError.http(status: http.statusCode, message: Self.errorMessage(in: data))
        }
        return try Self.assistantText(in: data)
    }

    func makeRequest(prompt: Prompt, jpeg: Data) throws -> URLRequest {
        var request = URLRequest(
            url: config.baseURL.appending(path: "chat/completions"), timeoutInterval: config.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.apiKey.isEmpty {
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body = ChatRequest(
            model: config.model,
            messages: [
                .init(role: "system", content: .text(prompt.system)),
                .init(
                    role: "user",
                    content: .parts([
                        .text(prompt.user),
                        .image(url: "data:image/jpeg;base64," + jpeg.base64EncodedString()),
                    ])),
            ],
            responseFormat: config.requestJSONObject ? .init(type: "json_object") : nil)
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

    /// The `error.message` (or `error` / `message` string) of a JSON error body,
    /// else the body text cut to 300 characters.
    static func errorMessage(in data: Data) -> String {
        if let body = try? JSONDecoder().decode(ErrorBody.self, from: data),
            let message = body.error?.message ?? body.message
        {
            return message
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "empty body" }
        return text.count > 300 ? String(text.prefix(300)) + "..." : text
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

private struct ErrorBody: Decodable {
    struct Detail: Decodable {
        let message: String?

        init(from decoder: any Decoder) throws {
            // `error` is an object with `message` (OpenAI) or a plain string (some proxies).
            if let s = try? decoder.singleValueContainer().decode(String.self) {
                message = s
            } else {
                message = try decoder.container(keyedBy: Keys.self).decodeIfPresent(String.self, forKey: .message)
            }
        }

        private enum Keys: String, CodingKey { case message }
    }

    let error: Detail?
    let message: String?
}
