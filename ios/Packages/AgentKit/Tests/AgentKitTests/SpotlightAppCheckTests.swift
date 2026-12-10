import Foundation
import Testing

@testable import AgentKit

/// The rule of `SpotlightAppCheck` on line sets that Vision read from Spotlight frames of the iPhone 17 simulator,
/// and the whole check on two of those frames.
struct SpotlightAppCheckTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let expected: AppPresence
        let lines: [TextLine]

        init(name: String, expected: AppPresence, lines: [(String, [Int])]) {
            self.name = name
            self.expected = expected
            self.lines = lines.map { TextLine(text: $0.0, box: $0.1) }
        }

        var testDescription: String { "\(name): \(expected)" }
    }

    @Test(arguments: cases)
    func theLinesOfASpotlightFrameGiveTheAnswer(_ example: Case) {
        #expect(SpotlightAppCheck.answer(example.name, example.lines).presence == example.expected)
    }

    /// The reader's boxes and the rule's places must agree: a box that is upside down reads every header as a result.
    @Test(arguments: [
        ("spotlight-settings", "Settings", AppPresence.present), ("spotlight-spotify", "Spotify", .absent),
    ])
    func theCheckReadsARealFrame(file: String, name: String, expected: AppPresence) async throws {
        let url = try #require(Bundle.module.url(forResource: file, withExtension: "jpg", subdirectory: "Fixtures"))
        let screen = Screenshot(jpeg: try Data(contentsOf: url), width: 588, height: 1279)
        let trace = StepTrace()
        // The first read of a new test program builds Vision's model, which took 26 s on the Mac.
        let check = SpotlightAppCheck(reader: VisionScreenReader(limit: .seconds(120)), trace: trace)
        #expect(try await check.presence(of: name, in: screen) == expected)
        #expect(trace.drain().map(\.labels["presence"]) == ["\(expected)"])
    }

    @Test func aScreenshotThatIsNoImageThrows() async {
        let screen = Screenshot(jpeg: Data("no image".utf8), width: 588, height: 1279)
        await #expect(throws: PhoneError.self) { try await SpotlightAppCheck().presence(of: "Notes", in: screen) }
    }

    @Test(arguments: [
        ("settings", "settings", true), ("remind", "reminders", true), ("calendarapp", "calendar", true),
        ("setings", "settings", true), ("calender", "calendar", true), ("browser", "safari", false),
        ("map", "maps", true), ("ma", "maps", false), ("mail", "maps", false),
        ("notes", "notability", false),
    ])
    func aTypedNameNamesTheAppShown(typed: String, shown: String, same: Bool) {
        #expect(SpotlightAppCheck.sameApp(typed, shown) == same)
    }

    static let cases: [Case] = [
        // Top Hit is the app tile
        Case(name: "Settings", expected: .present, lines: [
            ("18:13", [129, 28, 245, 47]),
            ("Top Hit", [37, 89, 170, 106]),
            ("Settings", [95, 212, 222, 226]),
            ("Suggestions", [37, 273, 262, 291]),
            ("Settings", [138, 321, 314, 343]),
            ("Apps", [37, 386, 133, 403]),
            ("Watch", [234, 456, 364, 475]),
            ("Settings", [37, 542, 191, 560]),
            ("Search in App •", [663, 542, 959, 561]),
            ("Q Settings Open", [54, 609, 450, 633]),
        ]),
        // Spotlight completed the field to "reminders — Open"; two tiles, the first is the app
        Case(name: "remind", expected: .present, lines: [
            ("18:15", [129, 28, 241, 47]),
            ("Top Hit", [37, 89, 170, 106]),
            ("Reminders", [78, 212, 239, 226]),
            ("Reminders", [306, 212, 466, 225]),
            ("Suggestions", [37, 272, 262, 291]),
            ("remind", [135, 322, 280, 341]),
            ("Reminders", [37, 384, 232, 402]),
            ("Search in App ø", [667, 386, 956, 403]),
            ("New Reminder", [211, 459, 524, 475]),
            ("Reminders", [231, 566, 446, 585]),
            ("reminders - Open", [98, 611, 483, 630]),
        ]),
        // tile with a right-aligned folder name "Utilities" in the card
        Case(name: "Shortcuts", expected: .present, lines: [
            ("18:14", [129, 28, 245, 47]),
            ("Top Hit", [37, 89, 170, 106]),
            ("Shortcuts", [85, 211, 231, 225]),
            ("Suggestions", [37, 273, 262, 291]),
            ("Shortcuts", [136, 322, 340, 341]),
            ("Settings", [37, 385, 191, 402]),
            ("Shortcuts", [231, 447, 429, 464]),
            ("Apps", [231, 472, 323, 489]),
            ("Excluded Apps", [234, 555, 531, 578]),
            ("Siri", [231, 581, 293, 594]),
            ("Q Shortcuts", [54, 609, 334, 630]),
            ("Open", [367, 614, 476, 630]),
            ("Utilities", [782, 163, 926, 183]),
            ("Search in App ø", [667, 386, 959, 403]),
        ]),
        // near-miss: web suggestion first, app only under "Apps"
        Case(name: "Setings", expected: .unsure, lines: [
            ("18:15", [129, 28, 245, 47]),
            ("Suggestions", [37, 89, 265, 106]),
            ("Setings", [139, 137, 294, 159]),
            ("Apps", [37, 202, 133, 219]),
            ("Settings", [231, 273, 406, 293]),
            ("Search in Apps", [37, 357, 310, 377]),
            ("Search Maps", [136, 407, 402, 429]),
            ("Q Setings", [54, 608, 276, 631]),
        ]),
        // Top Hit is the tile of another app (Safari)
        Case(name: "Browser", expected: .unsure, lines: [
            ("18:19", [129, 26, 242, 49]),
            ("Top Hit", [37, 88, 171, 107]),
            ("Safari", [112, 211, 204, 225]),
            ("Q Browser - Safari", [54, 609, 452, 630]),
        ]),
        // Top Hit is a wide row: a page inside Settings
        Case(name: "Camera", expected: .absent, lines: [
            ("18:18", [129, 28, 245, 47]),
            ("Top Hit", [37, 89, 170, 106]),
            ("Camera", [282, 177, 439, 196]),
            ("Suggestions", [37, 270, 266, 290]),
            ("Camera", [139, 320, 299, 339]),
            ("Settings", [37, 382, 191, 400]),
            ("Search in App", [667, 383, 915, 400]),
            ("Mirror Front Camera", [234, 444, 636, 463]),
            ("Camera", [231, 470, 367, 484]),
            ("Camera", [98, 612, 286, 629]),
            ("Macro Control", [235, 555, 520, 572]),
            ("Camera", [231, 579, 368, 594]),
            ("Open", [333, 612, 439, 630]),
        ]),
        // Top Hit is a wide row with a switch
        Case(name: "Bluetooth", expected: .absent, lines: [
            ("18:19", [129, 28, 242, 47]),
            ("Top Hit", [37, 89, 170, 106]),
            ("*", [133, 164, 207, 205]),
            ("Bluetooth", [282, 176, 483, 196]),
            ("Suggestions", [37, 270, 265, 289]),
            ("Bluetooth", [139, 320, 337, 340]),
            ("Search in Apps", [37, 380, 310, 401]),
            ("Search Maps", [138, 432, 399, 454]),
            ("Bluetooth - Open", [92, 611, 477, 630]),
        ]),
        // missing app: Suggestions + Search in Apps
        Case(name: "Spotify", expected: .absent, lines: [
            ("18:16", [129, 28, 242, 47]),
            ("Suggestions", [37, 89, 265, 106]),
            ("Spotify", [136, 137, 286, 159]),
            ("Search in Apps", [37, 198, 311, 220]),
            ("Search Maps", [139, 250, 399, 271]),
            ("Q Spotify", [51, 608, 269, 631]),
        ]),
        // missing app with a website and Settings rows
        Case(name: "Weather", expected: .absent, lines: [
            ("18:18", [129, 28, 245, 47]),
            ("Suggestions", [37, 89, 265, 106]),
            ("Weather", [139, 139, 310, 156]),
            ("Websites", [41, 202, 207, 217]),
            ("weather in Verona - Google Search", [231, 262, 919, 283]),
            ("© google.com • Visited 12 hours ago", [231, 287, 854, 306]),
            ("Settings", [37, 359, 191, 376]),
            ("Search in App D", [663, 356, 960, 379]),
            ("Weather Conditions", [235, 420, 626, 437]),
            ("Apps → Maps", [231, 445, 469, 462]),
            ("Search in Apps", [37, 514, 310, 535]),
            ("Search Maps", [139, 566, 399, 586]),
            ("Q Weather", [54, 608, 293, 630]),
        ]),
        // an Apps section (Watch) is visible
        Case(name: "Notifications", expected: .unsure, lines: [
            ("18:20", [126, 28, 245, 47]),
            ("Top Hit", [37, 89, 170, 106]),
            ("Notifications", [282, 177, 541, 195]),
            ("Suggestions", [37, 270, 265, 289]),
            ("Notifications", [135, 317, 399, 341]),
            ("Apps", [37, 384, 133, 400]),
            ("Watch", [211, 456, 361, 474]),
            ("Settings", [36, 539, 195, 559]),
            ("Q Notifications - Open", [57, 609, 534, 631]),
            ("Search in App •", [663, 541, 959, 558]),
        ]),
        // Spotlight open with the earlier query "Notifications" in the field
        Case(name: "Maps", expected: .unsure, lines: [
            ("18:20", [126, 28, 245, 47]),
            ("Top Hit", [37, 89, 170, 106]),
            ("Notifications", [282, 177, 541, 195]),
            ("Suggestions", [37, 270, 262, 289]),
            ("Notifications", [136, 320, 398, 339]),
            ("Apps", [37, 384, 133, 400]),
            ("Watch", [211, 456, 361, 474]),
            ("Settings", [36, 539, 195, 559]),
            ("Q Notificationsi", [54, 607, 381, 632]),
            ("Search in App •", [663, 541, 959, 558]),
        ]),
        // earlier query "Spotify" in the field: without the field check the rule would say absent
        Case(name: "Maps", expected: .unsure, lines: [
            ("18:24", [126, 28, 245, 47]),
            ("Suggestions", [37, 89, 265, 106]),
            ("Spotify", [136, 137, 286, 159]),
            ("Search in Apps", [37, 198, 311, 220]),
            ("Search Maps", [139, 250, 399, 271]),
            ("a Spotifyl", [45, 599, 275, 637]),
        ]),
        // Home Screen
        Case(name: "Maps", expected: .unsure, lines: [
            ("18:20", [126, 30, 245, 47]),
            ("Maps", [224, 300, 310, 314]),
            ("Wed", [119, 344, 190, 358]),
            ("9", [126, 359, 187, 395]),
            ("Calendar", [88, 414, 225, 428]),
            ("Health", [105, 528, 204, 542]),
            ("Photos", [333, 414, 435, 427]),
            ("Wallet", [337, 528, 435, 542]),
            ("WEDNESDAY", [571, 127, 748, 137]),
            ("9", [571, 145, 622, 175]),
            ("No Events Today", [571, 217, 858, 238]),
            ("Calendar", [663, 300, 799, 314]),
            ("Maps", [571, 414, 656, 428]),
            ("News", [799, 414, 888, 428]),
            ("Siri", [588, 528, 643, 542]),
            ("Settings®", [782, 528, 909, 543]),
        ]),
        // Settings app in front
        Case(name: "Settings", expected: .unsure, lines: [
            ("18:20", [126, 28, 245, 48]),
            ("Settings", [39, 146, 375, 181]),
            ("Apple Account", [259, 214, 609, 236]),
            ("Sign in to access your iCloud data, the", [255, 240, 837, 260]),
            ("App Store, Apple services, and more.", [255, 264, 823, 283]),
            ("Optimizing Search and Siri", [190, 356, 694, 378]),
            ("General", [190, 456, 344, 475]),
            ("Accessibility", [190, 514, 430, 537]),
            ("Action Button", [187, 575, 452, 594]),
            ("Appearance", [186, 635, 426, 658]),
        ]),
        // first search after boot: "Siri Suggestions" still shown 0.97 s after the last character (the Top Hit came at
        // 1.74 s)
        Case(name: "Settings", expected: .unsure, lines: [
            ("18:12", [129, 28, 241, 47]),
            ("Siri Suggestions", [37, 89, 330, 106]),
            ("Reminders", [78, 212, 238, 225]),
            ("News", [343, 212, 429, 226]),
            ("Q Settings", [51, 605, 289, 630]),
            ("Show More", [759, 89, 963, 105]),
            ("Wed", [575, 142, 650, 156]),
            ("9", [582, 161, 643, 194]),
            ("Calendar", [548, 212, 680, 225]),
            ("Shortcuts", [765, 212, 912, 225]),
        ]),
        // field holds the name, results of the earlier query not replaced yet
        Case(name: "Camera", expected: .unsure, lines: [
            ("18:12", [129, 28, 241, 47]),
            ("Top Hit", [37, 89, 170, 107]),
            ("Camera", [282, 178, 439, 196]),
            ("Q Camera - Open", [54, 609, 439, 630]),
        ]),
        // name partly typed ("Mus")
        Case(name: "Music", expected: .unsure, lines: [
            ("18:18", [126, 25, 248, 48]),
            ("Q Mus", [51, 606, 214, 630]),
        ]),
    ]
}

struct AppSchemesTests {
    /// A misspelled name gets no URL: only Spotlight can correct it.
    @Test(arguments: [
        ("Calendar", "calshow://"), ("  apple news ", "applenews://"), ("MAPS", "maps://"),
        ("Calender", nil), ("Settings", nil), ("", nil),
    ] as [(String, String?)])
    func aNameGetsItsURL(name: String, url: String?) {
        #expect(AppSchemes.url(for: name)?.absoluteString == url)
    }
}
