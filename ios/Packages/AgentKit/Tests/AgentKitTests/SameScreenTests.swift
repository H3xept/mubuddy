import CoreGraphics
import Foundation
import ImageIO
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

    /// A dot that moves its cell by 11 levels, as a text cursor blink on the phone (6 to 12), counts.
    @Test func aChangeOfOneCellCounts() throws {
        let field = try thumbnail(makeCellScreen())
        let changed = try thumbnail(makeCellScreen(cells: [(12, 20)], ink: 0.4))
        #expect(SameScreen.changedCells(field, changed) > 0)
    }

    /// The capture encodes the same screen again; that must not count as a change.
    @Test func aScreenEncodedAgainHasNoChangedCell() throws {
        let screen = try makeCellScreen(cells: [(3, 4), (20, 9), (7, 25), (28, 30)], quality: 0.8)
        let image = try #require(CGImageSourceCreateWithData(screen as CFData, nil).flatMap {
            CGImageSourceCreateImageAtIndex($0, 0, nil)
        })
        let again = try Screenshot(encoding: image, quality: 0.5).jpeg
        #expect(SameScreen.changedCells(try thumbnail(screen), try thumbnail(again)) == 0)
    }

    /// The status bar and the Dynamic Island change by themselves, by 6 to 9 levels on the phone: the clock's minute,
    /// the signal bars.
    @Test func aChangeInTheTopTwoRowsDoesNotCount() throws {
        let field = try thumbnail(makeCellScreen())
        let statusBar = try thumbnail(makeCellScreen(cells: (0..<32).flatMap { [($0, 0), ($0, 1)] }, ink: 0.45))
        #expect(SameScreen.changedCells(field, statusBar) == 0)
    }

    private func thumbnail(_ jpeg: Data) throws -> SameScreen.Thumbnail {
        try #require(SameScreen.Thumbnail(jpeg: jpeg))
    }
}

/// A JPEG of a 256 x 512 px screen in one grey, with a dot in the grey `ink` in each cell of `cells`. A cell is
/// (column, row) of the 32 x 32 thumbnail, row 0 at the top, and covers 8 x 16 px. Its dot is the middle 4 x 8 px,
/// so the thumbnail's filtering keeps the change inside the cell: a black dot moves its cell by 33 levels and the
/// cells next to it by at most 4.
func makeCellScreen(grey: Double = 0.6, cells: [(Int, Int)] = [], ink: Double = 0, quality: Double = 0.8) throws
    -> Data
{
    let width = 256, height = 512
    let cellWidth = width / SameScreen.side, cellHeight = height / SameScreen.side
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: ink, green: ink, blue: ink, alpha: 1)
    for (column, row) in cells {
        // The origin of a `CGContext` is the bottom-left corner.
        context.fill(CGRect(
            x: column * cellWidth + cellWidth / 4, y: height - (row + 1) * cellHeight + cellHeight / 4,
            width: cellWidth / 2, height: cellHeight / 2))
    }
    return try Screenshot(encoding: context.makeImage()!, quality: quality).jpeg
}
