import Foundation
import Testing
import ArchonVision

@Suite("ArchonVision frame and model contracts")
struct VisionFrameModelTests {
    private func frame(
        mimeType: String = "image/png",
        data: Data = Data([0x01]),
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) -> VisionFrame {
        VisionFrame(source: .stillImage, mimeType: mimeType, data: data, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
    }

    // MARK: VisionFrameSource

    @Test("VisionFrameSource exposes exactly five stable raw values")
    func frameSourceRawValues() throws {
        let expected: [(VisionFrameSource, String)] = [
            (.camera, "camera"), (.screen, "screen"), (.stillImage, "stillImage"), (.video, "video"), (.other, "other")
        ]
        for (source, raw) in expected {
            #expect(source.rawValue == raw)
            #expect(VisionFrameSource(rawValue: raw) == source)
            let encoded = try JSONEncoder().encode(source)
            #expect(String(decoding: encoded, as: UTF8.self) == "\"\(raw)\"")
            #expect(try JSONDecoder().decode(VisionFrameSource.self, from: encoded) == source)
        }
        #expect(VisionFrameSource(rawValue: "Screen") == nil)
        #expect(VisionFrameSource(rawValue: "") == nil)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(VisionFrameSource.self, from: Data("\"microphone\"".utf8))
        }
        #expect(Set(expected.map(\.0)).count == 5)
        #expect(VisionFrameSource.camera != .screen)
        #expect(VisionFrameSource.screen.hashValue == VisionFrameSource(rawValue: "screen")!.hashValue)
    }

    // MARK: VisionFrame construction

    @Test("VisionFrame stores every initializer argument verbatim")
    func frameStoresArguments() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let frame = VisionFrame(
            id: "frame-1",
            source: .camera,
            mimeType: "image/jpeg",
            data: Data([1, 2, 3]),
            capturedAt: date,
            pixelWidth: 640,
            pixelHeight: 480,
            metadata: ["device": "front"]
        )
        #expect(frame.id == "frame-1")
        #expect(frame.source == .camera)
        #expect(frame.mimeType == "image/jpeg")
        #expect(frame.data == Data([1, 2, 3]))
        #expect(frame.capturedAt == date)
        #expect(frame.pixelWidth == 640)
        #expect(frame.pixelHeight == 480)
        #expect(frame.metadata == ["device": "front"])
    }

    @Test("VisionFrame defaults generate unique IDs, current timestamps, nil dimensions, empty metadata")
    func frameDefaults() {
        let before = Date()
        let a = VisionFrame(source: .screen, mimeType: "image/png", data: Data([1]))
        let b = VisionFrame(source: .screen, mimeType: "image/png", data: Data([1]))
        let after = Date()
        #expect(a.id != b.id)
        #expect(UUID(uuidString: a.id) != nil)
        #expect(a.capturedAt >= before && a.capturedAt <= after)
        #expect(a.pixelWidth == nil)
        #expect(a.pixelHeight == nil)
        #expect(a.metadata.isEmpty)
        #expect(a != b)
    }

    @Test("VisionFrame Codable round-trip preserves all fields and equality")
    func frameCodableRoundTrip() throws {
        let original = VisionFrame(
            id: "x",
            source: .video,
            mimeType: "image/heic",
            data: Data([0, 255, 7]),
            capturedAt: Date(timeIntervalSince1970: 12345),
            pixelWidth: 1,
            pixelHeight: 2,
            metadata: ["k": "v"]
        )
        let decoded = try JSONDecoder().decode(VisionFrame.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
    }

    @Test("Decoding a VisionFrame does not validate; validated() must still be called")
    func frameDecodingDoesNotValidate() throws {
        let invalid = VisionFrame(id: "bad", source: .other, mimeType: "text/plain", data: Data(), pixelWidth: -1)
        let decoded = try JSONDecoder().decode(VisionFrame.self, from: JSONEncoder().encode(invalid))
        #expect(decoded == invalid)
        #expect(throws: VisionError.invalidFrame(reason: "frame data is empty")) { try decoded.validated() }
    }

    // MARK: VisionFrame.validated()

    @Test("validated() returns the identical frame for every supported MIME type, case-insensitively")
    func validatedAcceptsSupportedMimeTypes() throws {
        for mime in ["image/png", "image/jpeg", "image/heic", "image/heif", "IMAGE/PNG", "Image/Jpeg", "image/HEIC"] {
            let original = frame(mimeType: mime)
            let validated = try original.validated()
            #expect(validated == original)
            #expect(validated.mimeType == mime)
        }
    }

    @Test(
        "validated() rejects unsupported MIME types with the exact reason",
        arguments: ["", "image/gif", "image/jpg", "image/webp", "image/tiff", "text/html", "image/png ", " image/png", "image/png;charset=binary", "png"]
    )
    func validatedRejectsUnsupportedMimeTypes(mime: String) {
        #expect(throws: VisionError.invalidFrame(reason: "mimeType must be PNG, JPEG, HEIC, or HEIF")) {
            try frame(mimeType: mime).validated()
        }
    }

    @Test("validated() enforces the 20 MiB byte limit at the exact boundary")
    func validatedByteBoundary() throws {
        #expect(VisionFrame.maximumByteCount == 20 * 1024 * 1024)
        let atLimit = frame(data: Data(count: VisionFrame.maximumByteCount))
        #expect(try atLimit.validated() == atLimit)
        #expect(try frame(data: Data([0])).validated().data.count == 1)
        #expect(throws: VisionError.invalidFrame(reason: "frame data exceeds 20 MiB")) {
            try frame(data: Data(count: VisionFrame.maximumByteCount + 1)).validated()
        }
        #expect(throws: VisionError.invalidFrame(reason: "frame data is empty")) {
            try frame(data: Data()).validated()
        }
    }

    @Test("validated() checks emptiness before size and MIME type")
    func validatedOrdering() {
        #expect(throws: VisionError.invalidFrame(reason: "frame data is empty")) {
            try frame(mimeType: "text/html", data: Data(), pixelWidth: 0).validated()
        }
        #expect(throws: VisionError.invalidFrame(reason: "frame data exceeds 20 MiB")) {
            try frame(mimeType: "text/html", data: Data(count: VisionFrame.maximumByteCount + 1)).validated()
        }
        #expect(throws: VisionError.invalidFrame(reason: "mimeType must be PNG, JPEG, HEIC, or HEIF")) {
            try frame(mimeType: "text/html", pixelWidth: 0, pixelHeight: 0).validated()
        }
        #expect(throws: VisionError.invalidFrame(reason: "pixelWidth must be positive")) {
            try frame(pixelWidth: 0, pixelHeight: 0).validated()
        }
    }

    @Test("validated() rejects non-positive dimensions and accepts nil or positive ones")
    func validatedDimensions() throws {
        for value in [0, -1, Int.min] {
            #expect(throws: VisionError.invalidFrame(reason: "pixelWidth must be positive")) {
                try frame(pixelWidth: value).validated()
            }
            #expect(throws: VisionError.invalidFrame(reason: "pixelHeight must be positive")) {
                try frame(pixelWidth: 1, pixelHeight: value).validated()
            }
        }
        for (width, height) in [(nil, nil), (1, nil), (nil, 1), (1, 1), (Int.max, Int.max)] as [(Int?, Int?)] {
            _ = try frame(pixelWidth: width, pixelHeight: height).validated()
        }
    }

    @Test("validated() does not cross-check declared dimensions or MIME type against the bytes")
    func validatedIsMetadataOnly() throws {
        // Documented limitation: validation is a cheap bound check, not a decode.
        let mismatched = frame(mimeType: "image/jpeg", data: VisionTestFixtures.tinyPNG, pixelWidth: 9999, pixelHeight: 1)
        #expect(try mismatched.validated() == mismatched)
        let invalidBytes = frame(mimeType: "image/png", data: Data("not an image".utf8))
        #expect(try invalidBytes.validated() == invalidBytes)
    }

    // MARK: Errors

    @Test("VisionError cases have exact LocalizedError descriptions and value equality")
    func visionErrorDescriptions() {
        #expect(VisionError.invalidFrame(reason: "r").errorDescription == "Invalid vision frame: r")
        #expect(VisionError.unsupportedImageData.errorDescription == "The frame data could not be decoded as an image.")
        #expect(VisionError.analyzerUnavailable("x").errorDescription == "Vision analyzer unavailable: x")
        #expect(VisionError.invalidFrame(reason: "r").localizedDescription == "Invalid vision frame: r")
        #expect(VisionError.unsupportedImageData.failureReason == nil)
        #expect(VisionError.unsupportedImageData.recoverySuggestion == nil)
        #expect(VisionError.unsupportedImageData.helpAnchor == nil)
        #expect(VisionError.invalidFrame(reason: "a") == .invalidFrame(reason: "a"))
        #expect(VisionError.invalidFrame(reason: "a") != .invalidFrame(reason: "b"))
        #expect(VisionError.analyzerUnavailable("a") != .unsupportedImageData)
        #expect(VisionError.analyzerUnavailable("a") == .analyzerUnavailable("a"))
    }

    #if os(macOS)
    @Test("ScreenCaptureError cases have exact LocalizedError descriptions and value equality")
    func screenCaptureErrorDescriptions() {
        let expected: [(ScreenCaptureError, String)] = [
            (.noDisplay, "No capturable display is available."),
            (.alreadyStarted, "Screen capture is already running."),
            (.notStarted, "Screen capture is not running."),
            (.frameEncodingFailed, "A captured frame could not be encoded as PNG.")
        ]
        for (error, description) in expected {
            #expect(error.errorDescription == description)
            #expect(error.localizedDescription == description)
            #expect(error.failureReason == nil)
            #expect(error.recoverySuggestion == nil)
            #expect(error.helpAnchor == nil)
        }
        #expect(ScreenCaptureError.noDisplay != .alreadyStarted)
        #expect(ScreenCaptureError.notStarted != .frameEncodingFailed)
    }
    #endif

    // MARK: Observation value types

    @Test("VisionNormalizedRect stores coordinates verbatim, including out-of-range values")
    func normalizedRect() throws {
        let rect = VisionNormalizedRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        #expect(rect.x == 0.1)
        #expect(rect.y == 0.2)
        #expect(rect.width == 0.3)
        #expect(rect.height == 0.4)
        #expect(rect == VisionNormalizedRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        #expect(rect != VisionNormalizedRect(x: 0.1, y: 0.2, width: 0.3, height: 0.5))
        #expect(try JSONDecoder().decode(VisionNormalizedRect.self, from: JSONEncoder().encode(rect)) == rect)
        let unclamped = VisionNormalizedRect(x: -1, y: 2, width: 0, height: -0.5)
        #expect(unclamped.x == -1 && unclamped.y == 2 && unclamped.width == 0 && unclamped.height == -0.5)
        let json = #"{"x":1,"y":0,"width":0.5,"height":0.25}"#
        #expect(try JSONDecoder().decode(VisionNormalizedRect.self, from: Data(json.utf8)) == VisionNormalizedRect(x: 1, y: 0, width: 0.5, height: 0.25))
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(VisionNormalizedRect.self, from: Data(#"{"x":1,"y":0,"width":0.5}"#.utf8))
        }
    }

    @Test("RecognizedTextBlock stores fields, defaults unique IDs, and round-trips through Codable")
    func recognizedTextBlock() throws {
        let rect = VisionNormalizedRect(x: 0, y: 0, width: 1, height: 1)
        let block = RecognizedTextBlock(id: "b", text: "hi", confidence: 0.5, boundingBox: rect)
        #expect(block.id == "b")
        #expect(block.text == "hi")
        #expect(block.confidence == 0.5)
        #expect(block.boundingBox == rect)
        let a = RecognizedTextBlock(text: "hi", confidence: 0.5, boundingBox: rect)
        let b = RecognizedTextBlock(text: "hi", confidence: 0.5, boundingBox: rect)
        #expect(a.id != b.id)
        #expect(a != b)
        #expect(try JSONDecoder().decode(RecognizedTextBlock.self, from: JSONEncoder().encode(block)) == block)
    }

    @Test("ImageLabel stores fields, defaults unique IDs, and round-trips through Codable")
    func imageLabel() throws {
        let label = ImageLabel(id: "l", identifier: "document", confidence: 0.75)
        #expect(label.id == "l")
        #expect(label.identifier == "document")
        #expect(label.confidence == 0.75)
        #expect(ImageLabel(identifier: "a", confidence: 1).id != ImageLabel(identifier: "a", confidence: 1).id)
        #expect(label != ImageLabel(id: "l", identifier: "document", confidence: 0.7))
        #expect(try JSONDecoder().decode(ImageLabel.self, from: JSONEncoder().encode(label)) == label)
    }

    @Test("VisionObservation stores fields, defaults, and round-trips through Codable")
    func observation() throws {
        let date = Date(timeIntervalSince1970: 99)
        let rect = VisionNormalizedRect(x: 0, y: 0, width: 1, height: 1)
        let blocks = [RecognizedTextBlock(id: "1", text: "a", confidence: 1, boundingBox: rect)]
        let labels = [ImageLabel(id: "2", identifier: "text", confidence: 0.9)]
        let observation = VisionObservation(id: "o", frameID: "f", analyzedAt: date, textBlocks: blocks, labels: labels)
        #expect(observation.id == "o")
        #expect(observation.frameID == "f")
        #expect(observation.analyzedAt == date)
        #expect(observation.textBlocks == blocks)
        #expect(observation.labels == labels)
        #expect(try JSONDecoder().decode(VisionObservation.self, from: JSONEncoder().encode(observation)) == observation)
        #expect(observation != VisionObservation(id: "o", frameID: "other", analyzedAt: date, textBlocks: blocks, labels: labels))

        let before = Date()
        let defaulted = VisionObservation(frameID: "f", textBlocks: [])
        #expect(defaulted.labels.isEmpty)
        #expect(defaulted.analyzedAt >= before)
        #expect(UUID(uuidString: defaulted.id) != nil)
        #expect(defaulted.id != VisionObservation(frameID: "f", textBlocks: []).id)
    }

    @Test("recognizedText is empty for no blocks, verbatim for one, newline-joined in array order for many")
    func recognizedTextJoining() {
        let rect = VisionNormalizedRect(x: 0, y: 0, width: 1, height: 1)
        func obs(_ texts: [String]) -> VisionObservation {
            VisionObservation(frameID: "f", textBlocks: texts.map { RecognizedTextBlock(text: $0, confidence: 1, boundingBox: rect) })
        }
        #expect(obs([]).recognizedText == "")
        #expect(obs(["only"]).recognizedText == "only")
        #expect(obs(["b", "a", "c"]).recognizedText == "b\na\nc")
        #expect(obs(["", ""]).recognizedText == "\n")
        #expect(obs(["line\nbreak", "x"]).recognizedText == "line\nbreak\nx")
    }
}
