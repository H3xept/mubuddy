import CoreGraphics
import Foundation

@testable import AgentKit

/// Records each request and answers from a script: one reply per request, the last one repeated.
actor FakeTransport: HTTPTransport {
    enum Reply: Sendable {
        case http(Int, String)
        case failure(any Error & Sendable)
        /// No answer until the task is cancelled, like a server that keeps streaming.
        case stall
    }

    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) {
        self.replies = replies
    }

    init(status: Int, body: String) {
        self.init([.http(status, body)])
    }

    init(error: any Error & Sendable) {
        self.init([.failure(error)])
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        let reply = replies.count > 1 ? replies.removeFirst() : replies[0]
        switch reply {
        case let .http(status, body):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        case let .failure(error):
            throw error
        case .stall:
            try await Task.sleep(for: .seconds(3600))
            throw URLError(.timedOut)
        }
    }
}

extension URLRequest {
    /// The body as a JSON object.
    var jsonBody: [String: Any] {
        try! JSONSerialization.jsonObject(with: httpBody!) as! [String: Any]
    }
}

/// A chat completion whose assistant text is `content`.
func chatBody(_ content: String) -> String {
    let message = String(decoding: try! JSONSerialization.data(withJSONObject: ["content": content]), as: UTF8.self)
    return #"{"choices": [{"message": \#(message)}]}"#
}

/// A phone that records each action. `perform` answers from `results`, then `.ok`.
actor FakePhone: Phone {
    private var results: [ActionResult]
    private let screenshotError: PhoneError?
    private let performError: PhoneError?
    private let onPerform: @Sendable () -> Void
    private(set) var screenshots = 0
    private(set) var performed: [AgentAction] = []

    /// `onPerform` runs inside the loop's task before each action ends, e.g. to cancel it.
    init(
        results: [ActionResult] = [], screenshotError: PhoneError? = nil, performError: PhoneError? = nil,
        onPerform: @escaping @Sendable () -> Void = {}
    ) {
        self.results = results
        self.screenshotError = screenshotError
        self.performError = performError
        self.onPerform = onPerform
    }

    func screenshot() throws -> Screenshot {
        screenshots += 1
        if let screenshotError { throw screenshotError }
        return Screenshot(jpeg: Data([UInt8(screenshots)]), width: 590, height: 1280)
    }

    func perform(_ action: AgentAction) throws -> ActionResult {
        performed.append(action)
        onPerform()
        if let performError { throw performError }
        return results.isEmpty ? .ok : results.removeFirst()
    }
}

/// A decider that answers each step from a script, the last entry repeated, and records what it got.
actor FakeDecider: Decider {
    typealias Step = @Sendable (StepInput) async throws -> StepDecision
    private var steps: [Step]
    private(set) var inputs: [StepInput] = []

    init(_ steps: [Step]) {
        self.steps = steps
    }

    init(_ decisions: StepDecision...) {
        self.init(decisions.map { decision in { _ in decision } })
    }

    func decide(_ input: StepInput) async throws -> StepDecision {
        inputs.append(input)
        let step = steps.count > 1 ? steps.removeFirst() : steps[0]
        return try await step(input)
    }
}

/// A locator with one fixed answer, or one error, that records each target.
actor FakeLocator: Locator {
    private let answer: Result<Location, ModelClientError>
    private let holdsAnswer: Result<Bool, ModelClientError>
    private(set) var targets: [String] = []
    /// The text and the target of each `holds` call.
    private(set) var checks: [[String]] = []

    /// `holds` answers whether the text shows in the target.
    init(_ location: Location, holds: Result<Bool, ModelClientError> = .success(true)) {
        answer = .success(location)
        holdsAnswer = holds
    }

    init(error: ModelClientError) {
        answer = .failure(error)
        holdsAnswer = .failure(error)
    }

    func locate(_ target: String, in screen: Screenshot) throws -> Location {
        targets.append(target)
        return try answer.get()
    }

    func holds(_ text: String, in target: String, on screen: Screenshot) throws -> Bool {
        checks.append([text, target])
        return try holdsAnswer.get()
    }
}

/// A screen reader that answers each read from a script, the last entry repeated, and records each screenshot.
/// An entry is the texts of the lines, or the error that the read throws.
actor FakeReader: ScreenReader {
    private var reads: [Result<[String], PhoneError>]
    private(set) var screens: [Screenshot] = []

    init(_ reads: [Result<[String], PhoneError>]) {
        self.reads = reads
    }

    /// Reads that each find these lines.
    init(lines: [String]...) {
        self.init(lines.map { .success($0) })
    }

    func lines(in screen: Screenshot) throws -> [TextLine] {
        screens.append(screen)
        let read = reads.count > 1 ? reads.removeFirst() : reads[0]
        return try read.get().map { TextLine(text: $0, box: [0, 0, 1000, 50]) }
    }
}

/// Cancels the task that runs the caller.
func cancelCurrentTask() {
    withUnsafeCurrentTask { $0?.cancel() }
}

/// A JPEG of `width` x `height` px with a gradient, so it is not trivially small.
func makeScreenshot(width: Int, height: Int) throws -> Screenshot {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for x in stride(from: 0, to: width, by: 10) {
        context.setFillColor(red: Double(x) / Double(width), green: 0.3, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: x, y: 0, width: 10, height: height))
    }
    return try Screenshot(encoding: context.makeImage()!, quality: 0.9)
}

/// A JPEG of a 590 x 1280 px screen in one grey (0 black, 1 white), with a black band over the top `band` (0...1) of
/// its height.
func makeScreen(grey: Double, band: Double = 0) throws -> Data {
    let width = 590, height = 1280
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
    // The origin of a `CGContext` is the bottom-left corner.
    context.fill(CGRect(x: 0, y: Double(height) * (1 - band), width: Double(width), height: Double(height) * band))
    return try Screenshot(encoding: context.makeImage()!, quality: 0.8).jpeg
}
