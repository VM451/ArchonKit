import Foundation
import Testing
import ArchonVision

@Suite("ArchonVision")
struct ArchonVisionTests {
    @Test("Frame validation rejects empty or unsupported payloads")
    func validatesFrames() {
        #expect(throws: VisionError.self) {
            _ = try VisionFrame(source: .screen, mimeType: "image/png", data: Data()).validated()
        }
        #expect(throws: VisionError.self) {
            _ = try VisionFrame(source: .screen, mimeType: "text/html", data: Data("x".utf8)).validated()
        }
    }

    @Test("Apple Vision analyzer rejects malformed image bytes")
    func rejectsMalformedImage() async {
        let frame = VisionFrame(source: .stillImage, mimeType: "image/png", data: Data("not an image".utf8))
        await #expect(throws: VisionError.self) {
            _ = try await AppleVisionAnalyzer().analyze(frame: frame)
        }
    }

    @Test("Apple Vision analyzer produces structured observation for valid image data")
    func analyzesValidImage() async throws {
        guard let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAD0lEQVR4nGP4jwQYiOMAANuQL9FuRbCyAAAAAElFTkSuQmCC") else {
            Issue.record("Fixture PNG did not decode")
            return
        }
        let frame = VisionFrame(
            source: .stillImage,
            mimeType: "image/png",
            data: png,
            pixelWidth: 4,
            pixelHeight: 4
        )
        let observation = try await AppleVisionAnalyzer().analyze(frame: frame)
        #expect(observation.frameID == frame.id)
        #expect(observation.recognizedText.isEmpty)
    }

    @Test("Observation text joins OCR blocks in reading order")
    func joinsRecognizedText() {
        let rect = VisionNormalizedRect(x: 0, y: 0, width: 1, height: 0.5)
        let observation = VisionObservation(
            frameID: "frame",
            textBlocks: [
                RecognizedTextBlock(text: "hello", confidence: 0.9, boundingBox: rect),
                RecognizedTextBlock(text: "world", confidence: 0.8, boundingBox: rect)
            ]
        )
        #expect(observation.recognizedText == "hello\nworld")
    }
}
