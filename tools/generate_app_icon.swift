import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A code-drawn icon using the waveform already used by the Notes tab. No fonts or external image assets.
let size = 1024
let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(red: 0.29, green: 0.25, blue: 0.82, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))
context.setFillColor(CGColor(gray: 1, alpha: 1))
let heights: [CGFloat] = [130, 240, 350, 460, 580, 460, 350, 240, 130]
for (index, height) in heights.enumerated() {
    let rectangle = CGRect(x: 184 + CGFloat(index) * 76, y: (1024 - height) / 2, width: 48, height: height)
    context.addPath(CGPath(roundedRect: rectangle, cornerWidth: 24, cornerHeight: 24, transform: nil))
    context.fillPath()
}
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let output = root.appendingPathComponent("ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not write the app icon") }
print(output.path)
