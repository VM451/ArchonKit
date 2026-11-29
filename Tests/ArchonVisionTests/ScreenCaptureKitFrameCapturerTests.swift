#if os(macOS) && canImport(ScreenCaptureKit)
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit
import Testing
import ArchonVision

/// Real ScreenCaptureKit integration. No capture APIs are mocked: these tests
/// drive the system capture stack and need a display plus Screen Recording
/// permission for the test host. When either is missing the frame-producing
/// tests are reported as skipped with an explicit reason (never silently
/// passed); the permission-independent contracts still run.
enum ScreenCaptureEnvironment {
    static func isAvailable() async -> Bool {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return false
        }
        return !content.displays.isEmpty
    }

    static func firstDisplaySize() async throws -> (width: Int, height: Int) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let display = try #require(content.displays.first)
        return (display.width, display.height)
    }
}

func nextFrame(
    from frames: AsyncThrowingStream<VisionFrame, Error>,
    timeout: Duration = .seconds(20)
) async throws -> VisionFrame? {
    try await withThrowingTaskGroup(of: VisionFrame?.self) { group in
        group.addTask {
            var iterator = frames.makeAsyncIterator()
            return try await iterator.next()
        }
        group.addTask {
            try await Task.sleep(for: timeout)
            return nil
        }
        let first = try await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

/// Builds a BGRA sample buffer that did not come from the capturer's own stream.
func foreignSampleBuffer(width: Int = 7, height: Int = 5) throws -> CMSampleBuffer {
    var pixelBuffer: CVPixelBuffer?
    #expect(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pixelBuffer) == kCVReturnSuccess)
    let buffer = try #require(pixelBuffer)
    var format: CMVideoFormatDescription?
    #expect(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format) == noErr)
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    #expect(CMSampleBufferCreateReadyWithImageBuffer(
        allocator: nil, imageBuffer: buffer, formatDescription: try #require(format), sampleTiming: &timing, sampleBufferOut: &sample
    ) == noErr)
    return try #require(sample)
}

@Suite("ArchonVision ScreenCaptureKit capturer", .serialized)
struct ScreenCaptureKitFrameCapturerTests {
    // MARK: Permission-independent contracts

    @Test("stop() on an idle capturer is an idempotent no-op")
    func stopWhenIdle() async {
        let capturer = ScreenCaptureKitFrameCapturer()
        await capturer.stop()
        await capturer.stop()
    }

    @Test("Sample buffers from foreign streams or non-screen outputs are dropped; frames finish on deinit")
    func foreignSamplesAreDroppedAndStreamFinishesOnDeinit() async throws {
        var capturer: ScreenCaptureKitFrameCapturer? = ScreenCaptureKitFrameCapturer()
        let frames = try #require(capturer).frames
        let foreignStream = SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: nil)
        let sample = try foreignSampleBuffer()
        capturer?.stream(foreignStream, didOutputSampleBuffer: sample, of: .screen)
        capturer?.stream(foreignStream, didOutputSampleBuffer: sample, of: .audio)
        capturer?.stream(foreignStream, didOutputSampleBuffer: sample, of: .microphone)
        capturer = nil

        var received: [VisionFrame] = []
        for try await frame in frames { received.append(frame) }
        #expect(received.isEmpty)
    }

    // MARK: Live capture (requires display + Screen Recording permission)

    @Test(
        "start() emits validated PNG screen frames bounded by maximumDimension, then stop() halts",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1))
    )
    func capturesBoundedPNGFrames() async throws {
        let display = try await ScreenCaptureEnvironment.firstDisplaySize()
        let capturer = ScreenCaptureKitFrameCapturer()
        try await capturer.start(framesPerSecond: 2, maximumDimension: 640)
        let frame = try #require(try await nextFrame(from: capturer.frames), "no frame within timeout")
        await capturer.stop()

        #expect(frame.source == .screen)
        #expect(frame.mimeType == "image/png")
        #expect(VisionTestFixtures.isPNG(frame.data))
        #expect(try frame.validated() == frame)
        let width = try #require(frame.pixelWidth)
        let height = try #require(frame.pixelHeight)
        let expectedScale = min(1.0, 640.0 / Double(max(display.width, display.height)))
        #expect(width == max(1, Int(Double(display.width) * expectedScale)))
        #expect(height == max(1, Int(Double(display.height) * expectedScale)))
        let decoded = try #require(VisionTestFixtures.decodedSize(frame.data))
        #expect(decoded.width == width && decoded.height == height)
        #expect(frame.metadata.isEmpty)
    }

    @Test(
        "maximumDimension is clamped to 320...4096 and never upscales",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1)),
        arguments: [Int.min, 0, 100, 319, 320, 5000, Int.max]
    )
    func maximumDimensionClamping(requested: Int) async throws {
        let display = try await ScreenCaptureEnvironment.firstDisplaySize()
        let capturer = ScreenCaptureKitFrameCapturer()
        try await capturer.start(framesPerSecond: 10, maximumDimension: requested)
        let frame = try #require(try await nextFrame(from: capturer.frames))
        await capturer.stop()
        let clamped = Double(max(320, min(4096, requested)))
        let scale = min(1.0, clamped / Double(max(display.width, display.height)))
        #expect(frame.pixelWidth == max(1, Int(Double(display.width) * scale)))
        #expect(frame.pixelHeight == max(1, Int(Double(display.height) * scale)))
        #expect(max(frame.pixelWidth ?? 0, frame.pixelHeight ?? 0) <= max(display.width, display.height))
    }

    @Test(
        "Out-of-range framesPerSecond values are clamped instead of failing",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1)),
        arguments: [Int.min, -1, 0, 1, 10, 11, Int.max]
    )
    func framesPerSecondClamping(fps: Int) async throws {
        let capturer = ScreenCaptureKitFrameCapturer()
        try await capturer.start(framesPerSecond: fps, maximumDimension: 320)
        let frame = try await nextFrame(from: capturer.frames)
        await capturer.stop()
        #expect(frame?.source == .screen)
    }

    @Test(
        "A second start() while running throws alreadyStarted and leaves capture running",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1))
    )
    func doubleStartThrows() async throws {
        let capturer = ScreenCaptureKitFrameCapturer()
        try await capturer.start(maximumDimension: 320)
        await #expect(throws: ScreenCaptureError.alreadyStarted) {
            try await capturer.start(maximumDimension: 320)
        }
        let frame = try await nextFrame(from: capturer.frames)
        #expect(frame != nil)
        await capturer.stop()
    }

    @Test(
        "Concurrent start() calls admit exactly one capture session",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1))
    )
    func concurrentStartsAdmitOne() async throws {
        let capturer = ScreenCaptureKitFrameCapturer()
        let outcomes = await withTaskGroup(of: Result<Void, Error>.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    do { try await capturer.start(maximumDimension: 320); return .success(()) } catch { return .failure(error) }
                }
            }
            var all: [Result<Void, Error>] = []
            for await outcome in group { all.append(outcome) }
            return all
        }
        let successes = outcomes.filter { if case .success = $0 { true } else { false } }.count
        let alreadyStarted = outcomes.filter {
            if case .failure(let error) = $0 { (error as? ScreenCaptureError) == .alreadyStarted } else { false }
        }.count
        #expect(successes == 1)
        #expect(alreadyStarted == 3)
        await capturer.stop()
    }

    @Test(
        "Capture can be restarted after stop() on the same frames stream",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1))
    )
    func restartAfterStop() async throws {
        let capturer = ScreenCaptureKitFrameCapturer()
        for _ in 0..<3 {
            try await capturer.start(maximumDimension: 320)
            let frame = try await nextFrame(from: capturer.frames)
            #expect(frame?.source == .screen)
            await capturer.stop()
        }
        await capturer.stop()
    }

    @Test(
        "stop() racing an in-flight start() leaves the capturer consistent and restartable",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1))
    )
    func stopDuringStartup() async throws {
        let capturer = ScreenCaptureKitFrameCapturer()
        for attempt in 0..<5 {
            let starting = Task { try await capturer.start(maximumDimension: 320) }
            if attempt > 0 { try await Task.sleep(for: .milliseconds(attempt * 5)) }
            await capturer.stop()
            switch await starting.result {
            case .success:
                // start() activated either before stop() (stop then tore it
                // down) or after stop() ran on an idle capturer (still live).
                break
            case .failure(let error):
                // stop() superseded an in-flight startup.
                #expect(error is CancellationError, "unexpected startup error \(error)")
            }
            // After a further stop(), the capturer must be idle, restartable,
            // and still delivering frames on the shared stream.
            await capturer.stop()
            try await capturer.start(maximumDimension: 320)
            let frame = try await nextFrame(from: capturer.frames)
            #expect(frame?.source == .screen)
            await capturer.stop()
        }
    }

    @Test(
        "Foreign-stream samples are dropped even while a real capture is running",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1))
    )
    func foreignSamplesDroppedWhileRunning() async throws {
        let capturer = ScreenCaptureKitFrameCapturer()
        try await capturer.start(framesPerSecond: 1, maximumDimension: 320)
        let foreignStream = SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: nil)
        let sample = try foreignSampleBuffer(width: 7, height: 5)
        for _ in 0..<5 { capturer.stream(foreignStream, didOutputSampleBuffer: sample, of: .screen) }
        let frame = try #require(try await nextFrame(from: capturer.frames))
        await capturer.stop()
        #expect(frame.pixelWidth != 7)
        #expect(frame.pixelHeight != 5)
        #expect((frame.pixelWidth ?? 0) >= 240)
    }

    @Test(
        "Integration: a captured screen frame is analyzable by AppleVisionAnalyzer",
        .enabled("requires a display and Screen Recording permission") { await ScreenCaptureEnvironment.isAvailable() },
        .timeLimit(.minutes(1))
    )
    func captureToAnalysis() async throws {
        let capturer = ScreenCaptureKitFrameCapturer()
        try await capturer.start(maximumDimension: 1024)
        let frame = try #require(try await nextFrame(from: capturer.frames))
        await capturer.stop()
        let observation = try await AppleVisionAnalyzer(recognitionLevel: .fast, minimumLabelConfidence: 0).analyze(frame: frame)
        #expect(observation.frameID == frame.id)
        #expect(observation.labels.count <= 8)
        #expect(observation.recognizedText == observation.textBlocks.map(\.text).joined(separator: "\n"))
    }
}
#endif
