/// The app check of `open_app` on the device: a `ScreenReader` reads the Spotlight frame, and `answer` decides from
/// the place of each line. No model request, so the check costs the time of one read.
///
/// The rule knows the English names of Spotlight's sections ("Top Hit", "Suggestions", "Apps"). On a phone in
/// another language it finds no section that it knows and answers `.unsure`, and `open_app` presses Return.
///
/// Every constant is in the units of `TextLine.box`, 0...1000 of the frame. They were measured on Spotlight frames
/// of the iPhone 17 simulator (iOS 27.2, 588 x 1279 px, the on-screen keyboard shown). On 109 frames with a known
/// answer, the rule gave no wrong `.present` and no wrong `.absent`; 3 frames with a sure answer read as `.unsure`.
/// A read took 68 ms on the Mac (median). Nothing of this is measured on a phone.
public struct SpotlightAppCheck: AppCheck {
    private let reader: any ScreenReader
    /// Gets a `spotlight` event per read: how long the read took, the answer and its reason. Nil: nothing is traced.
    public var trace: StepTrace?

    public init(reader: any ScreenReader = VisionScreenReader(), trace: StepTrace? = nil) {
        self.reader = reader
        self.trace = trace
    }

    /// Throws what the reader throws: `PhoneError` when the screenshot is not an image.
    public func presence(of name: String, in screen: Screenshot) async throws -> AppPresence {
        let start = ContinuousClock.now
        let lines = try await reader.lines(in: screen)
        let answer = Self.answer(name, lines)
        trace?.add(
            "spotlight", since: start, numbers: ["lines": Double(lines.count)],
            labels: ["presence": "\(answer.presence)", "reason": answer.reason])
        return answer.presence
    }

    /// What the lines say, and why.
    struct Answer: Equatable {
        var presence: AppPresence
        var reason: String
    }

    /// The search field's line had top 597...612 and left 49...116, right above the on-screen keyboard; with a
    /// hardware keyboard the field is lower. The lowest result line had top 586. 400 leaves the upper results out,
    /// so a row that repeats the name cannot pass as the field.
    static let fieldMinTop = 400
    static let fieldMaxLeft = 200
    /// A section header ("Top Hit", "Suggestions", "Apps", "Search in Apps") starts at left 36...43, and a row's
    /// title at 135 or more. The status bar's clock has top 26...31.
    static let headerMaxLeft = 60
    static let headerMinTop = 60
    /// The Top Hit, below the bottom of its header. An app tile's label, the name under the icon: top 104...107
    /// below, height 12...16, centre x 145...170 for the first tile and 386 for the second. The title of a wide
    /// row, such as a page inside Settings or a switch: top 57...72 below, left 279...282.
    static let tileLabelTop = 95...118
    static let tileLabelMaxHeight = 18
    static let firstTileMaxCentreX = 290
    static let rowTitleTop = 40..<95
    static let rowTitleMinLeft = 250
    /// A right-aligned item in the card ("Utilities", the folder of Shortcuts) had left 782.
    static let rowTitleMaxCentreX = 700
    /// The Top Hit's card ends before 150 below its header: the next header was 164 below or lower.
    static let topHitBand = 150
    /// The first header had top 84...89 on every frame. A lower first header means that the header above it was
    /// not read.
    static let firstHeaderMaxTop = 130
    /// The Suggestions section holds one row, so the next header was 110...114 below its header. A larger gap means
    /// that a header between them, such as "Apps", was not read.
    static let suggestionsMaxGap = 160

    /// - `.unsure` unless the search field holds `name` and the results are there: the key that opens Spotlight
    ///   sometimes does nothing, the field can hold an earlier search, and the first search after a start shows
    ///   "Siri Suggestions" for more than a second.
    /// - `.present` when the Top Hit is an app tile and the first tile's label names the app: Return opens that
    ///   tile.
    /// - `.absent` when no app is among the results: the Top Hit is a wide row or missing, no "Apps" section shows,
    ///   and the header after "Suggestions" was read.
    /// - `.unsure` otherwise: the Top Hit is another app, or the app can be in the "Apps" section, which can run
    ///   under the keyboard.
    static func answer(_ name: String, _ lines: [TextLine]) -> Answer {
        let typed = normal(name)
        guard !typed.isEmpty, let field = field(typed, lines) else {
            return Answer(presence: .unsure, reason: "no search field that holds the name")
        }
        let headers = lines.filter { $0.left < headerMaxLeft && $0.top > headerMinTop && $0.top < field.top }
            .sorted { $0.top < $1.top }
        guard let first = headers.first else { return Answer(presence: .unsure, reason: "no results yet") }
        let names = headers.map { normal($0.text) }
        if names.contains("sirisuggestions") {
            return Answer(presence: .unsure, reason: "Siri Suggestions: the results are not there yet")
        }
        guard first.top <= firstHeaderMaxTop else {
            return Answer(presence: .unsure, reason: "the first section header was not read")
        }
        switch names[0] {
        case "tophit":
            let below = first.bottom
            let card = lines.filter { $0 != field && $0.top > below && $0.top < below + topHitBand }
            let rows = card.filter {
                $0.left >= rowTitleMinLeft && rowTitleTop.contains($0.top - below) && $0.centreX < rowTitleMaxCentreX
            }
            let tiles = card.filter {
                tileLabelTop.contains($0.top - below) && $0.bottom - $0.top <= tileLabelMaxHeight
            }.sorted { $0.left < $1.left }
            if let tile = tiles.first, rows.isEmpty {
                if tile.centreX < firstTileMaxCentreX && sameApp(typed, normal(tile.text)) {
                    return Answer(presence: .present, reason: "the Top Hit is the app tile \"\(tile.text)\"")
                }
                return Answer(presence: .unsure, reason: "the Top Hit is the tile \"\(tile.text)\"")
            }
            guard tiles.isEmpty, !rows.isEmpty else {
                return Answer(presence: .unsure, reason: "the Top Hit is neither a tile nor a row")
            }
        // A wide row is never an app: the "Apps" section decides.
        case "suggestions":
            break
        default:
            return Answer(presence: .unsure, reason: "the first section is \"\(first.text)\"")
        }
        if names.contains("apps") { return Answer(presence: .unsure, reason: "an Apps section") }
        guard let suggestions = names.firstIndex(of: "suggestions"), suggestions + 1 < headers.count,
            headers[suggestions + 1].top - headers[suggestions].top <= suggestionsMaxGap
        else { return Answer(presence: .unsure, reason: "a section after Suggestions was not read") }
        return Answer(presence: .absent, reason: "no app among the results")
    }

    /// The line of the search field: low on the screen, at the left, and its text starts with the typed name after
    /// the magnifier glyph, which reads as "Q". Spotlight completes the name in the field ("remind" shows
    /// "reminders — Open"), so the field only has to start with it. A partly typed name, or the text of an earlier
    /// search, does not start with it.
    static func field(_ typed: String, _ lines: [TextLine]) -> TextLine? {
        lines.first { line in
            guard line.top >= fieldMinTop && line.left <= fieldMaxLeft else { return false }
            return normal(withoutGlyph(line.text)).hasPrefix(typed)
        }
    }

    static func withoutGlyph(_ text: String) -> Substring {
        let text = text.drop { $0 == " " }
        guard let first = text.first, first == "Q" || first == "q", let second = text.dropFirst().first,
            " ,.:;".contains(second)
        else { return text }
        return text.dropFirst(2)
    }

    /// Lower case letters and digits only: "Wi-Fi" is "wifi", "Calendar app" is "calendarapp".
    static func normal(_ text: some StringProtocol) -> String {
        String(String.UnicodeScalarView(
            text.lowercased().unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }))
    }

    /// Whether the typed name names the app shown: equal; shortened ("remind" for "reminders", 3 letters at least);
    /// with a word too many ("calendarapp" for "calendar", at most 4 letters); or misspelled (edit distance 1 below
    /// 7 letters, 2 from 7).
    static func sameApp(_ typed: String, _ shown: String) -> Bool {
        guard !typed.isEmpty, !shown.isEmpty else { return false }
        if typed == shown { return true }
        if typed.count >= 3 && shown.hasPrefix(typed) { return true }
        if shown.count >= 3 && typed.hasPrefix(shown) && typed.count - shown.count <= 4 { return true }
        return typed.count >= 4 && distance(typed, shown) <= (typed.count < 7 ? 1 : 2)
    }

    /// The edit distance of two texts.
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return previous[b.count]
    }
}

private extension TextLine {
    var left: Int { box[0] }
    var top: Int { box[1] }
    var bottom: Int { box[3] }
    var centreX: Int { (box[0] + box[2]) / 2 }
}
