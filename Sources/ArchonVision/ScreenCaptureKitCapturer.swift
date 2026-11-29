import Foundation

#if os(macOS) && canImport(ScreenCaptureKit)
import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import os
@preconcurrency import ScreenCaptureKit

public enum ScreenCaptureError: Error, LocalizedError, Equatable, Sendable {
    case noDisplay
    case alreadyStarted
    case notStarted
    case frameEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .noDisplay: "No capturable display is available."
        case .alreadyStarted: "Screen capture is already running."
        case .notStarted: "Screen capture is not running."
        case .frameEncodingFailed: "A captured frame could not be encoded as PNG."
        }
    }
}

/// macOS ScreenCaptureKit frame source. The host remains responsible for the
/// Screen Recording permission prompt, user disclosure, and deciding which
/// display/window may be captured. Frames are emitted as bounded PNG payloads.
public final class ScreenCaptureKitFrameCapturer: NSObject, SCStreamOutput, @unchecked Sendable {
    public let frames: AsyncThrowingStream<VisionFrame, Error>

    private let framesContinuation: AsyncThrowingStream<VisionFrame, Error>.Continuation
    private let outputQueue = DispatchQueue(label: "ArchonVision.ScreenCaptureKit", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock<(stream: SCStream?, running: Bool, generation: Int)>(initialState: (nil, false, 0))

    public override init() {
        let (stream, continuation) = AsyncThrowingStream<VisionFrame, Error>.makeStream(bufferingPolicy: .bufferingNewest(3))
        self.frames = stream
        self.framesContinuation = continuation
        super.init()
    }

    deinit {
        framesContinuation.finish()
    }

    /// Starts capture of the first active display at a bounded frame rate.
    /// - Parameters:
    ///   - framesPerSecond: capture cadence, clamped to 1...10.
    ///   - maximumDimension: longest encoded dimension, clamped to 320...4096.
    public func start(framesPerSecond: Int = 1, maximumDimension: Int = 1600) async throws {
        let startup = state.withLock { current -> (alreadyRunning: Bool, generation: Int) in
            if current.running { return (true, current.generation) }
            current.running = true
            current.generation += 1
            return (false, current.generation)
        }
        if startup.alreadyRunning { throw ScreenCaptureError.alreadyStarted }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw ScreenCaptureError.noDisplay }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            let scale = min(1.0, Double(max(320, min(4096, maximumDimension))) / Double(max(display.width, display.height)))
            configuration.width = max(1, Int(Double(display.width) * scale))
            configuration.height = max(1, Int(Double(display.height) * scale))
            configuration.minimumFrameInterval = CMTimeMake(value: 1, timescale: Int32(max(1, min(10, framesPerSecond))))
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.showsCursor = false

            let captureStream = SCStream(filter: filter, configuration: configuration, delegate: nil)
            try captureStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
            try await captureStream.startCapture()

            let shouldActivate = state.withLock { current -> Bool in
                guard current.running, current.generation == startup.generation else { return false }
                current.stream = captureStream
                return true
            }
            guard shouldActivate else {
                try? await captureStream.stopCapture()
                throw CancellationError()
            }
        } catch {
            state.withLock { current in
                guard current.generation == startup.generation else { return }
                current.stream = nil
                current.running = false
            }
            throw error
        }
    }

    public func stop() async {
        let captureStream = state.withLock { current -> SCStream? in
            defer {
                current.stream = nil
                current.running = false
                current.generation += 1
            }
            return current.stream
        }

        if let captureStream {
            try? await captureStream.stopCapture()
        }
    }

    private func yieldIfActive(
        stream: SCStream,
        _ yield: @Sendable (AsyncThrowingStream<VisionFrame, Error>.Continuation) -> Void
    ) {
        state.withLock { current in
            guard current.running, current.stream === stream else { return }
            yield(framesContinuation)
        }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bitmap = NSBitmapImageRep(ciImage: CIImage(cvPixelBuffer: pixelBuffer))
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            yieldIfActive(stream: stream) { continuation in
                continuation.yield(with: .failure(ScreenCaptureError.frameEncodingFailed))
            }
            return
        }
        do {
            let frame = try VisionFrame(
                source: .screen,
                mimeType: "image/png",
                data: png,
                pixelWidth: width,
                pixelHeight: height
            ).validated()
            yieldIfActive(stream: stream) { continuation in
                continuation.yield(frame)
            }
        } catch {
            yieldIfActive(stream: stream) { continuation in
                continuation.yield(with: .failure(error))
            }
        }
    }
}
#endif
