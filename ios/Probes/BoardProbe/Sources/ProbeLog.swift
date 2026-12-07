import Foundation
import Observation

/// Every probe result goes to stdout (`devicectl device process launch --console`),
/// to `Documents/probe.log` (`devicectl device copy from`), and to the screen.
@MainActor @Observable
final class ProbeLog {
    static let shared = ProbeLog()

    private(set) var lines: [String] = []

    nonisolated static let start = ContinuousClock.now
    nonisolated static let file: URL = {
        let url = URL.documentsDirectory.appending(path: "probe.log")
        try? Data().write(to: url)
        return url
    }()

    /// Callable from any thread.
    nonisolated static func add(_ text: String) {
        let ms = (ContinuousClock.now - start).components
        let stamp = String(format: "%7.3f", Double(ms.seconds) + Double(ms.attoseconds) / 1e18)
        let line = "[\(stamp)] \(text)"
        print(line)
        fflush(stdout)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            try? handle.close()
        }
        Task { @MainActor in shared.lines.append(line) }
    }
}
