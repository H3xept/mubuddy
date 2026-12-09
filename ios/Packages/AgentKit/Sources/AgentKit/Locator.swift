public enum Location: Sendable, Equatable {
    /// `x`, `y` are 0...1000 on the screenshot.
    case found(x: Int, y: Int, grounding: Grounding)
    case notVisible(confidence: Double)
}

/// Finds the element that a sentence describes, e.g. `the Wi-Fi row`, on a screenshot.
public protocol Locator: Sendable {
    func locate(_ target: String, in screen: Screenshot) async throws -> Location
}

/// A `Locator` over Jev: one request with a Box question (where the element is) and a Noul `visible` (whether it is
/// there at all, because a Box always returns a box). The tap point is the centre of the box.
///
/// The defaults are the verdict of `docs/spike-agent-loop.md`: the tap point was inside the target for 94.5 % of 238
/// iPhone targets at 1024 px and JPEG quality 60; `visible` >= 0.7 accepted 95 % of the present targets and refused
/// 94 % of the absent ones.
public struct JevLocator: Locator {
    public let client: JevClient
    /// Below this `visible` score the answer is `.notVisible`. The threshold lives here and nowhere else.
    public var minVisible: Double
    /// The long side, in px, of the image that is sent.
    public var maxSide: Int
    /// The JPEG quality, 0...1, of the image that is sent.
    public var quality: Double

    public init(client: JevClient, minVisible: Double = 0.7, maxSide: Int = 1024, quality: Double = 0.6) {
        self.client = client
        self.minVisible = minVisible
        self.maxSide = maxSide
        self.quality = quality
    }

    /// The questions as the spike measured them; `task` holds the target sentence.
    private static let questions: [String: JevQuestion] = [
        "box": .box(instructions: "the element in the phone screenshot `screen` that the user must tap to do `task`"),
        "visible": .noul(
            instructions: "Is the element that the user must tap to do `task` visible in the phone screenshot `screen`?"),
    ]

    public func locate(_ target: String, in screen: Screenshot) async throws -> Location {
        try location(of: target, in: await ask(target, in: screen))
    }

    /// One request with the locator's two questions on `target` (state key `task`), plus `questions` on the same
    /// screenshot with `state`. `PlanDecider` asks its own questions in the request that locates its target.
    func ask(
        _ target: String, in screen: Screenshot, with questions: [String: JevQuestion] = [:],
        state: [String: String] = [:]
    ) async throws -> JevAnswers {
        try await client.ask(
            state: state.merging(["task": target]) { $1 }, screen: screen.fitted(maxSide: maxSide, quality: quality),
            questions: questions.merging(Self.questions) { $1 })
    }

    /// What the locator's two questions in `answers` say about `target`.
    func location(of target: String, in answers: JevAnswers) throws -> Location {
        guard let visible = answers.noul("visible"), let box = answers.box("box") else {
            throw ModelClientError.malformedResponse("no answer to the box or visible question")
        }
        guard visible >= minVisible else { return .notVisible(confidence: visible) }
        // Fractions of the fitted image are fractions of the screenshot: fitting keeps the aspect ratio. Jev is an
        // outside model, so a box edge past the image is possible; the tap point stays on the screen.
        let e = box.edges
        let c = ActionLimits.coordinate
        func centre(_ low: Double, _ high: Double) -> Int {
            min(max(Int(((low + high) * 500).rounded()), c.lowerBound), c.upperBound)
        }
        return .found(
            x: centre(e[0], e[2]), y: centre(e[1], e[3]),
            grounding: Grounding(target: target, confidence: visible, box: e.map { Int(($0 * 1000).rounded()) }))
    }
}
