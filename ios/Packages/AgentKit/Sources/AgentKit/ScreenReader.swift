import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Vision

/// One line of text that a `ScreenReader` found on a screenshot.
public struct TextLine: Equatable, Sendable {
    public var text: String
    /// Left, top, right, bottom, 0...1000 on the screenshot, top-left origin.
    public var box: [Int]
    /// How sure the reader is of the text, 0...1.
    public var confidence: Double

    public init(text: String, box: [Int], confidence: Double = 1) {
        self.text = text
        self.box = box
        self.confidence = confidence
    }
}

/// Reads the text of a screenshot on the device, without a model request. `VisionScreenReader` is the real one;
/// tests script their own.
public protocol ScreenReader: Sendable {
    /// The lines of text, top to bottom. Throws `PhoneError` when the screenshot is not an image or cannot be read.
    func lines(in screen: Screenshot) async throws -> [TextLine]
}

/// A `ScreenReader` over Vision's text recognition, which runs on the phone and on the Mac alike.
///
/// Vision builds its model at the first read of each build of a program and keeps it in that program's cache
/// directory. On the Mac that first read took 26 s, and each later one 0.05 to 0.15 s, in a new process too. How
/// long the first read takes on a phone is not measured. So a program calls `warmUp()` at its start, and a read
/// has a time limit.
public struct VisionScreenReader: ScreenReader {
    /// How long one read may take before it throws. Vision cannot stop a read, so a late read runs to its end and
    /// its lines are dropped.
    let limit: Duration

    public init(limit: Duration = .seconds(2)) {
        self.limit = limit
    }

    /// Throws `PhoneError` also when the read is not done after `limit`.
    public func lines(in screen: Screenshot) async throws -> [TextLine] {
        let jpeg = screen.jpeg
        return try await Self.offPool(limit: limit) { try Self.read(jpeg) }
    }

    /// Reads one drawn word, so that Vision builds its model now and not during the first read of a screen.
    /// Returns when that read is done; it has no limit and runs on a thread of its own.
    public static func warmUp() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if let word = drawnWord() { _ = try? read(word) }
                continuation.resume()
            }
        }
    }

    /// The result of `work`, which runs off the callers' pool because Vision blocks its thread for the whole read.
    /// Throws `PhoneError` when `work` is not done after `limit`, and `CancellationError` when the task is
    /// cancelled first; `work` goes on by itself then.
    static func offPool<T: Sendable>(limit: Duration, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: limit)
        let (results, continuation) = AsyncStream.makeStream(of: Result<T, any Error>?.self)
        DispatchQueue.global(qos: .userInitiated).async {
            guard clock.now < deadline else { continuation.yield(nil); return }
            let result = Result { try work() }
            // The timer can be scheduled late under load. A late worker must still lose the deadline race.
            continuation.yield(clock.now < deadline ? result : nil)
        }
        let timer = Task {
            do { try await clock.sleep(until: deadline) }
            catch { return }
            continuation.yield(nil)
        }
        defer { timer.cancel(); continuation.finish() }
        for await result in results {
            try Task.checkCancellation()
            guard let result else { throw PhoneError("the text of the screenshot was not read within \(limit)") }
            return try result.get()
        }
        throw CancellationError()
    }

    /// "Settings" in black on white, 320 x 96 px.
    static func drawnWord() -> CGImage? {
        let context = CGContext(
            data: nil, width: 320, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        guard let context else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 96))
        let font = CTFontCreateWithName("Helvetica" as CFString, 40, nil)
        let word = NSAttributedString(string: "Settings", attributes: [.init(kCTFontAttributeName as String): font])
        context.textPosition = CGPoint(x: 24, y: 32)
        CTLineDraw(CTLineCreateWithAttributedString(word), context)
        return context.makeImage()
    }

    static func read(_ jpeg: Data) throws -> [TextLine] {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw PhoneError("the screenshot is not an image") }
        return try read(image)
    }

    static func read(_ image: CGImage) throws -> [TextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // A label or an app name is no sentence: the correction would turn it into a dictionary word.
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            throw PhoneError("cannot read the text of the screenshot: \(error.localizedDescription)")
        }
        func unit(_ value: Double) -> Int { min(1000, max(0, Int((value * 1000).rounded()))) }
        let lines = (request.results ?? []).compactMap { observation -> TextLine? in
            guard let best = observation.topCandidates(1).first else { return nil }
            // Vision's origin is the bottom-left corner.
            let box = observation.boundingBox
            return TextLine(
                text: best.string,
                box: [unit(box.minX), unit(1 - box.maxY), unit(box.maxX), unit(1 - box.minY)],
                confidence: Double(best.confidence))
        }
        return lines.sorted { ($0.box[1], $0.box[0]) < ($1.box[1], $1.box[0]) }
    }
}
