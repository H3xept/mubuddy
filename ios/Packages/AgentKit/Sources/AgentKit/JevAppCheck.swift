/// The app check of `open_app` through Jev: one request with three yes/no questions on the Spotlight frame.
public struct JevAppCheck: AppCheck {
    public let client: JevClient

    /// The long side, in px, and the JPEG quality of the image that is sent, as `JevLocator` sends it.
    static let maxSide = 1024
    static let quality = 0.6
    /// The whole budget of the check. An unreachable Jev must not hold `open_app`: with the client's retries, three
    /// attempts of 30 s held it for 93 s. A check that fails leaves `open_app` as it is without a check.
    static let timeout: Double = 5

    /// Whether the results show the app. Measured on the iPhone 17 simulator, 2 requests per frame: 16 installed apps
    /// and 7 near-miss names scored 0.77 to 1.00; 16 missing apps scored 0.03 to 0.16. Of 11 names that are no app
    /// but have other results, 2 scored as present (Camera, Browser) and 3 between the two thresholds.
    static let app = JevQuestion.noul(instructions: """
        Do the search results in the phone screenshot `screen` have a section headed "Top Hit" or "Apps" that holds \
        the app `name` (the same app, also when `name` is misspelled or shortened)?
        """)
    static let minPresent = 0.70
    static let maxAbsent = 0.25

    /// Whether the frame is Spotlight with the name typed. The key that opens Spotlight sometimes does nothing on the
    /// phone (docs/spikes.md); the frame then shows no search at all, and a low `app` score would read as a missing
    /// app.
    static let search = JevQuestion.noul(instructions: """
        Does the phone screenshot `screen` show the search of the phone with `name` typed in its search field?
        """)
    static let minSearch = 0.7

    /// Whether Return opens the app: Return opens the first result, and an app listed below another top hit is not
    /// that result. The question describes the look of an app result, because a page inside Settings with the app's
    /// name ("Camera") is also a "Top Hit" and Return opens that page.
    static let top = JevQuestion.noul(instructions: """
        Does the phone screenshot `screen` show a section headed "Top Hit" whose item is the app `name` itself (the \
        same app also when `name` is misspelled or shortened): an app icon with the app's name printed under it, not \
        a wide row with a name beside the icon (a page inside Settings), a website or a different app?
        """)
    static let minTop = 0.5

    /// Sends one request without retries, with a timeout of `timeout`.
    public init(client: JevClient) {
        var client = client
        client.retries = false
        client.timeout = Self.timeout
        self.client = client
    }

    /// Throws `ModelClientError` when Jev fails or leaves a question without an answer.
    public func presence(of name: String, in screen: Screenshot) async throws -> AppPresence {
        // The three thresholds were measured with "screen" before "name" in the state.
        let answers = try await client.ask(
            state: ["name": name], screen: screen.fitted(maxSide: Self.maxSide, quality: Self.quality),
            questions: ["app": Self.app, "search": Self.search, "top": Self.top], screenFirst: true)
        guard let app = answers.noul("app"), let search = answers.noul("search"), let top = answers.noul("top") else {
            throw ModelClientError.malformedResponse("no answer to the app, search or top question")
        }
        return Self.presence(app: app, search: search, top: top)
    }

    /// `.unsure` without a search on the screen; `.present` when the app is listed and is the top hit; `.absent` when
    /// the app is surely not listed.
    static func presence(app: Double, search: Double, top: Double) -> AppPresence {
        guard search >= minSearch else { return .unsure }
        if app >= minPresent && top >= minTop { return .present }
        if app <= maxAbsent { return .absent }
        return .unsure
    }
}
