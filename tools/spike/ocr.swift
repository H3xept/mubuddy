// Reads the text lines of screenshots with Apple's Vision framework, the same recognizer an iPhone app gets.
//
//   swiftc -O tools/spike/ocr.swift -o /tmp/spike-ocr
//   /tmp/spike-ocr accurate tools/spike/data/ssv2-ios/images/*.png > tools/spike/data/ssv2-ios/ocr/accurate.jsonl
//
// One JSON line per image: {"image", "level", "ms", "width", "height", "lines": [{"text", "conf", "box"}]}.
// `box` is left, top, right, bottom in pixels of the image, origin top left.
// `ms` is the time of the recognition alone on this Mac. It says nothing about an iPhone.

import AppKit
import Foundation
import Vision

let args = CommandLine.arguments
guard args.count >= 3, let level = ["fast": VNRequestTextRecognitionLevel.fast, "accurate": .accurate][args[1]] else {
    FileHandle.standardError.write(Data("usage: ocr fast|accurate IMAGE...\n".utf8))
    exit(2)
}

for path in args.dropFirst(2) {
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    else {
        FileHandle.standardError.write(Data("cannot read \(path)\n".utf8))
        exit(1)
    }
    let width = Double(cg.width), height = Double(cg.height)

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = level
    request.usesLanguageCorrection = false // UI labels are not sentences; correction rewrites them.

    let start = DispatchTime.now()
    try VNImageRequestHandler(cgImage: cg).perform([request])
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6

    let lines: [[String: Any]] = (request.results ?? []).compactMap { observation in
        guard let best = observation.topCandidates(1).first else { return nil }
        let b = observation.boundingBox // normalised, origin bottom left
        return [
            "text": best.string,
            "conf": Double(best.confidence),
            "box": [b.minX * width, (1 - b.maxY) * height, b.maxX * width, (1 - b.minY) * height].map { ($0 * 10).rounded() / 10 },
        ]
    }
    let record: [String: Any] = [
        "image": (path as NSString).lastPathComponent,
        "level": args[1],
        "ms": (ms * 10).rounded() / 10,
        "width": cg.width,
        "height": cg.height,
        "lines": lines,
    ]
    let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}
