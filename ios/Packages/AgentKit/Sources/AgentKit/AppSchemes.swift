import Foundation

/// The URLs that open an app from another app. An `AppLauncher` on the phone looks an `open_app` name up here.
///
/// Each Apple URL was opened on the iPhone 17e simulator (iOS 27.2) and showed the app's first screen, with no
/// question from iOS. Left out on purpose: Settings (`prefs:` is refused), Messages (`sms://` opens a new message)
/// and Safari (a URL loads a page). The URLs of Amazon, Spotify and WhatsApp are widely published and not measured:
/// the simulator has none of these apps. iOS refused the URL of an app that is not installed within 36 ms and
/// showed nothing.
public enum AppSchemes {
    /// The URL for `name`, as the model wrote it: letter case, spaces and punctuation do not count. Nil for every
    /// other name, a misspelled one too: Spotlight corrects a misspelling, and a URL cannot.
    public static func url(for name: String) -> URL? {
        table[SpotlightAppCheck.normal(name)].flatMap { URL(string: $0) }
    }

    static let table = [
        "calendar": "calshow://",
        "files": "shareddocuments://",
        "health": "x-apple-health://",
        "maps": "maps://",
        "applemaps": "maps://",
        "news": "applenews://",
        "applenews": "applenews://",
        "photos": "photos-redirect://",
        "reminders": "x-apple-reminderkit://",
        "shortcuts": "shortcuts://",
        "wallet": "wallet://",
        "amazon": "com.amazon.mobile.shopping://",
        "spotify": "spotify://",
        "whatsapp": "whatsapp://",
    ]
}
