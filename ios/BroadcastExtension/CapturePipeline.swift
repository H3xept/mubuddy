import CoreVideo
import FrameKit
import VideoToolbox
import os

/// A scaled, upright copy of one captured frame, on its way to the frame store's encode queue.
/// `@unchecked Sendable`: `CVPixelBuffer` is not `Sendable`, but nothing writes to `pixels` after the pipeline returns it.
struct UprightFrame: @unchecked Sendable {
    let pixels: CVPixelBuffer
    let meta: FrameMeta
}

/// Throttles ReplayKit's frames and copies each kept one, scaled and upright, into a pooled buffer.
/// The copy lets the caller release ReplayKit's own buffer at once; holding that buffer can stall the capture.
/// Not thread-safe: ReplayKit's sample queue is the only caller.
final class CapturePipeline {
    private struct Shape: Equatable {
        let size: CaptureSize
        let format: OSType

        var attributes: CFDictionary {
            [
                kCVPixelBufferWidthKey: size.width,
                kCVPixelBufferHeightKey: size.height,
                kCVPixelBufferPixelFormatTypeKey: format,
                // The hardware JPEG encoder reads IOSurface-backed buffers without a copy.
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ] as CFDictionary
        }
    }

    /// The store holds the latest frame, and a running JPEG encode can still hold the frame before it.
    /// A third buffer is never allocated: the frame is dropped instead.
    private let poolLimit = [kCVPixelBufferPoolAllocationThresholdKey: 2] as CFDictionary
    private static let log = Logger(subsystem: "com.leonardocascianelli.hidphone.broadcast", category: "pipeline")

    private var throttle = CaptureThrottle()
    private let scaler: VTPixelTransferSession
    private let rotator: VTPixelRotationSession
    private var pool: (shape: Shape, buffers: CVPixelBufferPool)?
    /// The scaled frame before its rotation. Exists only while the screen is not upright, because
    /// `VTPixelRotationSession` cannot scale and `VTPixelTransferSession` cannot rotate.
    private var scratch: (shape: Shape, buffer: CVPixelBuffer)?

    init() {
        var scaler: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &scaler)
        var rotator: VTPixelRotationSession?
        VTPixelRotationSessionCreate(nil, &rotator)
        // Creation fails only when memory is exhausted.
        self.scaler = scaler!
        self.rotator = rotator!
    }

    /// Returns the upright copy of `source`, or `nil` when the throttle drops the frame, both pooled buffers are in use, or VideoToolbox fails.
    func process(_ source: CVPixelBuffer, orientation: FrameOrientation, config: FrameConfig) -> UprightFrame? {
        guard throttle.keep(at: .now, fpsCap: config.fpsCap) else { return nil }
        let format = CVPixelBufferGetPixelFormatType(source)
        let scaled = CaptureSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source)).scaled(maxEdge: config.maxEdge)
        let turns = orientation.clockwiseQuarterTurnsToUpright
        let upright = scaled.rotated(quarterTurns: turns)
        guard let output = pooledBuffer(Shape(size: upright, format: format)) else { return nil }

        var status: OSStatus
        if turns == 0 {
            scratch = nil
            status = VTPixelTransferSessionTransferImage(scaler, from: source, to: output)
        } else {
            guard let scratch = scratchBuffer(Shape(size: scaled, format: format)) else { return nil }
            let rotation = [kVTRotation_CW90, kVTRotation_180, kVTRotation_CCW90][turns - 1]
            VTSessionSetProperty(rotator, key: kVTPixelRotationPropertyKey_Rotation, value: rotation)
            status = VTPixelTransferSessionTransferImage(scaler, from: source, to: scratch)
            if status == noErr { status = VTPixelRotationSessionRotateImage(rotator, scratch, output) }
        }
        guard status == noErr else {
            Self.log.error("VideoToolbox could not copy a frame: \(status)")
            return nil
        }
        return UprightFrame(pixels: output, meta: FrameMeta(width: upright.width, height: upright.height, orientation: orientation))
    }

    private func pooledBuffer(_ shape: Shape) -> CVPixelBuffer? {
        if pool?.shape != shape {
            var buffers: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, shape.attributes, &buffers)
            pool = buffers.map { (shape, $0) }
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool.buffers, poolLimit, &buffer)
        return buffer
    }

    private func scratchBuffer(_ shape: Shape) -> CVPixelBuffer? {
        if scratch?.shape != shape {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, shape.size.width, shape.size.height, shape.format, shape.attributes, &buffer)
            scratch = buffer.map { (shape, $0) }
        }
        return scratch?.buffer
    }
}
