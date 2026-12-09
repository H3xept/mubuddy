import Foundation
import Testing

@testable import AgentKit

@Suite struct SameScreenTests {
    /// A band over 3 % of a light screen differs by 0.024, the most that HIDPhone in front gave on the phone.
    @Test func aScreenThatRedrewASmallPartIsTheSameScreen() throws {
        #expect(SameScreen.holds(try makeScreen(grey: 0.8), try makeScreen(grey: 0.8, band: 0.03)))
    }

    /// A band over 15 % differs by 0.12; the smallest change of app on the phone gave 0.11.
    @Test func aScreenThatChangedOverASeventhIsAnotherScreen() throws {
        #expect(!SameScreen.holds(try makeScreen(grey: 0.8), try makeScreen(grey: 0.8, band: 0.15)))
    }

    @Test func theDifferenceIsTheMeanDistanceOfThePixels() throws {
        let difference = try #require(SameScreen.difference(try makeScreen(grey: 1), try makeScreen(grey: 1, band: 0.5)))
        #expect(abs(difference - 0.5) < 0.02)
    }

    @Test func dataThatIsNoImageIsNotTheSameScreen() throws {
        let screen = try makeScreen(grey: 0.8)
        #expect(!SameScreen.holds(screen, Data("jpeg-1".utf8)))
        #expect(!SameScreen.holds(Data("jpeg-1".utf8), Data("jpeg-1".utf8)))
    }
}
