import CoreGraphics
import Foundation
import ImageIO

/// Tells whether two frames show the same screen. `FramePhone` asks it after `home`: the same screen means that the
/// swipe did not leave the app.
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

    /// False when one of the two is not an image: nothing then says that the screen stayed.
    static func holds(_ a: Data, _ b: Data) -> Bool {
        guard let difference = difference(a, b) else { return false }
        return difference <= limit
    }

    /// The mean distance of the thumbnails' pixels, 0...1. Nil when one of the two is not an image.
    static func difference(_ a: Data, _ b: Data) -> Double? {
        guard let a = thumbnail(a), let b = thumbnail(b) else { return nil }
        var sum = 0
        for index in a.indices {
            sum += abs(Int(a[index]) - Int(b[index]))
        }
        return Double(sum) / Double(a.count * 255)
    }

    /// `side` x `side` grey pixels. ImageIO shrinks while it decodes, so the full frame is never in memory.
    private static func thumbnail(_ jpeg: Data) -> [UInt8]? {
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
        return drawn ? pixels : nil
    }
}
