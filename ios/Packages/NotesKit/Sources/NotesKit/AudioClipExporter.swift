import AVFoundation
import Foundation

public enum AudioClipExporter {
    /// AAC recordings can be trimmed without invoking an encoder or losing another generation of quality.
    /// Publish the completed, validated file atomically; failed exports never replace an existing recording.
    @discardableResult
    public static func export(source: URL, destination: URL, start: TimeInterval, end: TimeInterval) async throws -> TimeInterval {
        try Task.checkCancellation()
        guard source.resolvingSymlinksInPath() != destination.resolvingSymlinksInPath(),
              !FileManager.default.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard start.isFinite, end.isFinite, duration.isFinite, start >= 0,
              end <= duration + 0.05, min(end, duration) - start >= 0.1 else { throw NoteError.invalidClip }
        let passthrough = await AVAssetExportSession.compatibility(
            ofExportPreset: AVAssetExportPresetPassthrough, with: asset, outputFileType: .m4a)
        let preset = passthrough ? AVAssetExportPresetPassthrough : AVAssetExportPresetAppleM4A
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw NoteError.invalidClip }
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            end: CMTime(seconds: min(end, duration), preferredTimescale: 600))
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".clip-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await session.export(to: temporary, as: .m4a)
        try Task.checkCancellation()
        let actualDuration = try await AVURLAsset(url: temporary).load(.duration).seconds
        guard actualDuration.isFinite, actualDuration > 0,
              abs(actualDuration - (min(end, duration) - start)) < 0.15 else { throw NoteError.invalidClip }
        try FileManager.default.moveItem(at: temporary, to: destination)
        return actualDuration
    }
}
