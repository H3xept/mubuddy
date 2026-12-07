import CoreMedia
import FrameKit
import VideoToolbox
import os

/// Encodes pixel buffers as JPEG with VideoToolbox's hardware encoder, which reads the 4:2:0 buffers as they are.
/// `@unchecked Sendable`: `FrameStore` runs encoders on one serial queue, so `encode` never runs twice at the same time.
final class JPEGEncoder: @unchecked Sendable {
    struct Failure: Error {
        let status: OSStatus
    }

    private var session: (size: CaptureSize, encoder: VTCompressionSession)?
    private var frameCount: Int64 = 0

    deinit {
        if let session { VTCompressionSessionInvalidate(session.encoder) }
    }

    func encode(_ pixels: CVPixelBuffer, quality: Double) throws -> Data {
        let encoder = try encoder(for: CaptureSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels)))
        try check(VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_Quality, value: quality as CFNumber))
        frameCount += 1
        let output = OSAllocatedUnfairLock<Result<Data, any Error>?>(initialState: nil)
        try check(VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: pixels, presentationTimeStamp: CMTime(value: frameCount, timescale: 30), duration: .invalid,
            frameProperties: nil, infoFlagsOut: nil
        ) { status, _, sample in
            let result = Result<Data, any Error> {
                guard status == noErr, let bytes = sample?.dataBuffer else { throw Failure(status: status) }
                return try bytes.dataBytes()
            }
            output.withLock { $0 = result }
        })
        // Returns after the output handler ran.
        try check(VTCompressionSessionCompleteFrames(encoder, untilPresentationTimeStamp: .invalid))
        guard let result = output.withLock({ $0 }) else { throw Failure(status: kVTVideoEncoderMalfunctionErr) }
        return try result.get()
    }

    /// A session encodes one frame size, so a rotation or a new `maxEdge` replaces it.
    private func encoder(for size: CaptureSize) throws -> VTCompressionSession {
        if let session, session.size == size { return session.encoder }
        if let session { VTCompressionSessionInvalidate(session.encoder) }
        session = nil
        var encoder: VTCompressionSession?
        try check(VTCompressionSessionCreate(
            allocator: nil, width: Int32(size.width), height: Int32(size.height), codecType: kCMVideoCodecType_JPEG,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &encoder
        ))
        session = (size, encoder!)
        return encoder!
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw Failure(status: status) }
    }
}
