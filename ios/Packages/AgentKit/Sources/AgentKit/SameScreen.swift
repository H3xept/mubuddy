import CoreGraphics
import Foundation
import ImageIO

/// Tells whether two frames show the same screen, by two measures on a grey thumbnail. The mean measure (`holds`)
/// is for `FramePhone`'s check after `home`: the same screen means that the swipe did not leave the app. The local
/// measure (`changedCells`) is for the settle wait: it tells a frame that changed some part of the screen from a
/// frame that the capture sent again.
enum SameScreen {
    /// A frame is compared as a grey thumbnail of this side, in pixels. At this size a row of text that changed, or
    /// a JPEG that was encoded again, moves the difference by a few thousandths.
    static let side = 32

    /// The largest difference between two frames of the same screen: the mean distance of their thumbnails' pixels,
    /// 0 for equal frames and 1 for black against white. The value lies between the two groups that the iPhone 16
    /// gave on 9 December 2026 (docs/spikes.md). HIDPhone in front, redrawing its step list: 0.000 to 0.023 from one
    /// step's frame to the next, in 17 pairs. Safari opening, its address bar opening, and a text typed into the
    /// bar: 0.63, 0.69 and 0.12.
    static let limit = 0.05

    /// A thumbnail pixel (a cell) changed when it differs by more than this many grey levels (0...255). Measured on
    /// recorded iPhone frames of 590 x 1280 px: two captures of one screen differ by at most 1 level in any cell, and
    /// a JPEG that was encoded again by at most 3. The smallest real content changes gave 5, 6, 16 and 30; a text
    /// cursor blink gave 6 to 12 in 1 or 2 cells, and the mouse pointer, which every tap moves, gave 12 to 21.
    static let cellLimit = 4

    /// The thumbnail rows that `changedCells` leaves out. Rows 0 and 1 hold the status bar and the Dynamic Island,
    /// which change by themselves (the signal bars, the clock's minute) by 6 to 9 levels.
    static let skippedRows = 2

    /// `side` x `side` grey pixels of a frame, row 0 at the top. ImageIO shrinks while it decodes, so the full frame
    /// is never in memory.
    struct Thumbnail: Equatable {
        let pixels: [UInt8]

        /// Nil when `jpeg` is not an image.
        init?(jpeg: Data) {
            let side = SameScreen.side
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: side * 2,
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
            else { return nil }
            var pixels = [UInt8](repeating: 0, count: side * side)
            let drawn = pixels.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            guard drawn else { return nil }
            self.pixels = pixels
        }
    }

    /// False when one of the two is not an image: nothing then says that the screen stayed.
    static func holds(_ a: Data, _ b: Data) -> Bool {
        guard let difference = difference(a, b) else { return false }
        return difference <= limit
    }

    /// The mean distance of the thumbnails' pixels, 0...1. Nil when one of the two is not an image.
    static func difference(_ a: Data, _ b: Data) -> Double? {
        guard let a = Thumbnail(jpeg: a), let b = Thumbnail(jpeg: b) else { return nil }
        var sum = 0
        for index in a.pixels.indices {
            sum += abs(Int(a.pixels[index]) - Int(b.pixels[index]))
        }
        return Double(sum) / Double(a.pixels.count * 255)
    }

    /// The cells around a point of the screen: the cell of the point and its 8 neighbours, so a mouse pointer that
    /// lies across a cell border stays inside. A cell of a 590 x 1280 px frame is 18 x 40 px.
    struct Spot: Equatable {
        let columns: ClosedRange<Int>
        let rows: ClosedRange<Int>

        init(_ point: ScreenPoint) {
            func cells(_ value: Int) -> ClosedRange<Int> {
                let cell = min(side - 1, max(0, value * side / 1000))
                return max(0, cell - 1)...min(side - 1, cell + 1)
            }
            columns = cells(point.x)
            rows = cells(point.y)
        }

        func holds(cell index: Int) -> Bool {
            columns.contains(index % side) && rows.contains(index / side)
        }
    }

    /// The number of cells that differ by more than `cellLimit`, without the `skippedRows` top rows and without the
    /// cells of `spots`.
    static func changedCells(_ a: Thumbnail, _ b: Thumbnail, outside spots: [Spot] = []) -> Int {
        (skippedRows * side..<a.pixels.count).count { index in
            abs(Int(a.pixels[index]) - Int(b.pixels[index])) > cellLimit && !spots.contains { $0.holds(cell: index) }
        }
    }
}
