import Foundation

/// One typed question to Jev. Jev writes no text: it answers each question with a value.
public enum JevQuestion: Sendable, Equatable {
    /// One of `options`. Jev gets them in this order and leans toward the first one.
    case choice(instructions: String, options: [String])
    /// A probability 0...1 that the answer is yes.
    case noul(instructions: String)
    /// A box on the image, as fractions of its sides.
    case box(instructions: String)

    fileprivate var wire: WireJSON {
        switch self {
        case let .choice(instructions, options):
            // An option name says enough, so it has no description (null).
            var seen = Set<String>()
            let criteria = options.filter { seen.insert($0).inserted }.map { ($0, WireJSON.null) }
            return .object([
                ("type", "choice"), ("instructions", .string(instructions)), ("criteria", .object(criteria)),
            ])
        case let .noul(instructions):
            return .object([("type", "noul"), ("instructions", .string(instructions))])
        case let .box(instructions):
            return .object([("type", "box"), ("instructions", .string(instructions))])
        }
    }
}

/// Jev's answers, by question name. Each accessor is nil when the question had no answer of that type.
public struct JevAnswers: Sendable {
    fileprivate let answers: [String: Answer]

    public func choice(_ name: String) -> String? {
        answers[name]?.choice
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
    /// Off for the settings screen's check, so that it takes at most one timeout.
    var retries = true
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
    /// The state keys go out in alphabetical order, or with "screen" before the others when `screenFirst` is set.
    /// Jev's scores depend on that order: the same Spotlight frame scored 0.97 on one question with "screen" first
    /// and 0.22 to 0.86 with "name" first. So a caller sends the order that its thresholds were measured with.
    ///
    /// Throws `ModelClientError`, or `CancellationError` when the task is cancelled.
    /// Retries a transient failure, as `HTTPTransport.send` describes.
    public func ask(
        state: [String: String], screen: Screenshot?, questions: [String: JevQuestion], screenFirst: Bool = false
    ) async throws -> JevAnswers {
        var request = endpoint.jsonPost(path: "systemone", timeout: timeout)
        request.setValue("true", forHTTPHeaderField: "TypeSafe-Danger-Zone-Images")
        var state = state
        var body: [(String, WireJSON)] = [
            ("model", .string(endpoint.model)),
            ("questions", .object(questions.sorted { $0.key < $1.key }.map { ($0.key, $0.value.wire) })),
        ]
        if let screen {
            // The API replaces this placeholder, wherever it appears in a state string, with the asset.
            let ref = UUID().uuidString
            state["screen"] = ref
            let asset: WireJSON = .object([
                ("type", "image"), ("format", "jpg"), ("data_base64", .string(screen.jpeg.base64EncodedString())),
            ])
            body.append(("assets", .object([(ref, asset)])))
        }
        let ordered = state.sorted {
            screenFirst && ($0.key == "screen") != ($1.key == "screen") ? $0.key == "screen" : $0.key < $1.key
        }
        body.append(("state", .object(ordered.map { ($0.key, .string($0.value)) })))
        request.httpBody = Data(WireJSON.object(body).text.utf8)
        let data = try await retries ? transport.send(request) : transport.send(request, retryDelays: [])
        do {
            return JevAnswers(answers: try JSONDecoder().decode(Response.self, from: data).answers)
        } catch {
            throw ModelClientError.malformedResponse("no answers in body: \(errorMessage(in: data))")
        }
    }
}

// MARK: Wire types

/// The JSON of a request body. An object keeps the order of its keys, which `JSONSerialization` does not: the order
/// of a Choice's options reaches Jev as it was given.
private enum WireJSON: ExpressibleByStringLiteral {
    case null
    case string(String)
    case object([(String, WireJSON)])

    init(stringLiteral value: String) {
        self = .string(value)
    }

    var text: String {
        switch self {
        case .null: "null"
        case let .string(s): Self.quoted(s)
        case let .object(pairs): "{" + pairs.map { Self.quoted($0) + ":" + $1.text }.joined(separator: ",") + "}"
        }
    }

    /// `s` as a JSON string. A string fragment always serializes.
    private static func quoted(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}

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
