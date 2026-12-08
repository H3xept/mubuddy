import Foundation

/// One typed question to Jev. Jev writes no text: it answers each question with a value.
public enum JevQuestion: Sendable, Equatable {
    /// One of `options`, with a confidence 0...1.
    case choice(instructions: String, options: [String])
    /// A probability 0...1 that the answer is yes.
    case noul(instructions: String)
    /// A box on the image, as fractions of its sides.
    case box(instructions: String)

    fileprivate var wire: [String: Any] {
        switch self {
        case let .choice(instructions, options):
            // An option name says enough, so it has no description (null).
            let criteria = Dictionary(options.map { ($0, NSNull()) }, uniquingKeysWith: { first, _ in first })
            return ["type": "choice", "instructions": instructions, "criteria": criteria]
        case let .noul(instructions):
            return ["type": "noul", "instructions": instructions]
        case let .box(instructions):
            return ["type": "box", "instructions": instructions]
        }
    }
}

/// Jev's answers, by question name. Each accessor is nil when the question had no answer of that type.
public struct JevAnswers: Sendable {
    fileprivate let answers: [String: Answer]

    public func choice(_ name: String) -> (option: String, confidence: Double)? {
        guard let answer = answers[name], let option = answer.choice, let confidence = answer.confidence else {
            return nil
        }
        return (option, confidence)
    }

    public func noul(_ name: String) -> Double? {
        answers[name]?.noul
    }

    /// `edges` are left, top, right, bottom as fractions 0...1. The confidence is 0 when Jev gives none: its API
    /// documents `null` there.
    public func box(_ name: String) -> (edges: [Double], confidence: Double)? {
        guard let answer = answers[name], let box = answer.box else { return nil }
        return ([box.left, box.top, box.right, box.bottom], answer.confidence ?? 0)
    }
}

/// A client of TypeSafe's question-answering API: `POST {endpoint.baseURL}/systemone`.
/// `docs/research/jev-system-one.md` describes the API; `tools/spike/jev_box.py` is a working request.
public struct JevClient: Sendable {
    public let endpoint: Endpoint
    /// Request timeout in seconds.
    public var timeout: TimeInterval
    private let transport: any HTTPTransport

    public init(endpoint: Endpoint, timeout: TimeInterval = 30, transport: any HTTPTransport = URLSessionTransport()) {
        self.endpoint = endpoint
        self.timeout = timeout
        self.transport = transport
    }

    /// `state` values name what the questions refer to; `screen`, when given, goes in as the image asset that the
    /// state key "screen" points at. Always sends `TypeSafe-Danger-Zone-Images: true`, which images and Box need.
    /// Jev takes an image of 280 to 1568 px per side and never resizes one.
    ///
    /// Throws `ModelClientError`, or `CancellationError` when the task or request is cancelled.
    /// Retries a transient failure, as `HTTPTransport.send` describes.
    public func ask(state: [String: String], screen: Screenshot?, questions: [String: JevQuestion]) async throws
        -> JevAnswers
    {
        var request = endpoint.jsonPost(path: "systemone", timeout: timeout)
        request.setValue("true", forHTTPHeaderField: "TypeSafe-Danger-Zone-Images")
        var stateObject: [String: Any] = state
        var body: [String: Any] = ["model": endpoint.model, "questions": questions.mapValues(\.wire)]
        if let screen {
            // The API replaces this placeholder, wherever it appears in a state string, with the asset.
            let ref = UUID().uuidString
            stateObject["screen"] = ref
            body["assets"] = [ref: ["type": "image", "format": "jpg", "data_base64": screen.jpeg.base64EncodedString()]]
        }
        body["state"] = stateObject
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)
        let data = try await transport.send(request)
        do {
            return JevAnswers(answers: try JSONDecoder().decode(Response.self, from: data).answers)
        } catch {
            throw ModelClientError.malformedResponse("no answers in body: \(errorMessage(in: data))")
        }
    }
}

// MARK: Wire types

private struct Response: Decodable {
    let answers: [String: Answer]
}

private struct Answer: Decodable {
    struct Box: Decodable {
        let left, top, right, bottom: Double
    }

    let choice: String?
    let confidence: Double?
    let noul: Double?
    let box: Box?
}
