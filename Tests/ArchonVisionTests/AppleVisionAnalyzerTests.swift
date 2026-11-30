import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
import ArchonVision

private enum VisionFixtureError: Error {
    case missingFixtureData(String, String)
}

@Suite("ArchonVision AppleVisionAnalyzer", .serialized)
struct AppleVisionAnalyzerTests {
    private func textFrame(_ lines: [String], type: UTType = .png, mimeType: String = "image/png", id: String = UUID().uuidString) throws -> VisionFrame {
        guard let data = VisionTestFixtures.fixtureData(lines: lines, as: type) else {
            throw VisionFixtureError.missingFixtureData(lines.joined(separator: "-"), type.identifier)
        }
        return VisionFrame(id: id, source: .stillImage, mimeType: mimeType, data: data, pixelWidth: 1000, pixelHeight: 140 * max(1, lines.count) + 40)
    }

    private func normalizedLetters(_ text: String) -> String {
        text.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    // MARK: Configuration

    @Test("Default configuration is fast OCR, language correction on, 8 labels, 0.2 confidence floor")
    func defaultConfiguration() {
        let analyzer = AppleVisionAnalyzer()
        #expect(analyzer.recognitionLevel == .fast)
        #expect(analyzer.usesLanguageCorrection == true)
        #expect(analyzer.maximumLabels == 8)
        #expect(analyzer.minimumLabelConfidence == 0.2)
        #expect(AppleVisionAnalyzer.RecognitionLevel.fast != .accurate)
    }

    @Test("Initializer clamps maximumLabels to >= 0 and minimumLabelConfidence to 0...1")
    func initializerClamping() {
        #expect(AppleVisionAnalyzer(maximumLabels: -5).maximumLabels == 0)
        #expect(AppleVisionAnalyzer(maximumLabels: 0).maximumLabels == 0)
        #expect(AppleVisionAnalyzer(maximumLabels: Int.max).maximumLabels == Int.max)
        #expect(AppleVisionAnalyzer(minimumLabelConfidence: -0.1).minimumLabelConfidence == 0)
        #expect(AppleVisionAnalyzer(minimumLabelConfidence: 1.5).minimumLabelConfidence == 1)
        #expect(AppleVisionAnalyzer(minimumLabelConfidence: 0.5).minimumLabelConfidence == 0.5)
        #expect(AppleVisionAnalyzer(minimumLabelConfidence: .infinity).minimumLabelConfidence == 1)
        #expect(AppleVisionAnalyzer(minimumLabelConfidence: -.infinity).minimumLabelConfidence == 0)
        let custom = AppleVisionAnalyzer(recognitionLevel: .accurate, usesLanguageCorrection: false)
        #expect(custom.recognitionLevel == .accurate)
        #expect(custom.usesLanguageCorrection == false)
    }

    @Test("Mutating configuration properties applies the same clamping as the initializer")
    func propertySetterClamping() {
        var analyzer = AppleVisionAnalyzer()
        analyzer.maximumLabels = -1
        #expect(analyzer.maximumLabels == 0)
        analyzer.maximumLabels = 3
        #expect(analyzer.maximumLabels == 3)
        analyzer.minimumLabelConfidence = 2
        #expect(analyzer.minimumLabelConfidence == 1)
        analyzer.minimumLabelConfidence = -2
        #expect(analyzer.minimumLabelConfidence == 0)
        analyzer.minimumLabelConfidence = 0.4
        #expect(analyzer.minimumLabelConfidence == 0.4)
        analyzer.recognitionLevel = .accurate
        analyzer.usesLanguageCorrection = false
        #expect(analyzer.recognitionLevel == .accurate)
        #expect(analyzer.usesLanguageCorrection == false)
    }

    @Test("Regression: a negative maximumLabels assigned after init does not trap during analysis")
    func negativeMaximumLabelsAfterInitDoesNotTrap() async throws {
        var analyzer = AppleVisionAnalyzer()
        analyzer.maximumLabels = -1
        let observation = try await analyzer.analyze(frame: textFrame(["LABELS"]))
        #expect(observation.labels.isEmpty)
    }

    // MARK: Invalid input

    @Test("Analysis validates the frame before decoding and surfaces the exact validation error")
    func analysisValidatesFirst() async {
        let analyzer = AppleVisionAnalyzer()
        await #expect(throws: VisionError.invalidFrame(reason: "frame data is empty")) {
            _ = try await analyzer.analyze(frame: VisionFrame(source: .screen, mimeType: "image/png", data: Data()))
        }
        await #expect(throws: VisionError.invalidFrame(reason: "mimeType must be PNG, JPEG, HEIC, or HEIF")) {
            _ = try await analyzer.analyze(frame: VisionFrame(source: .screen, mimeType: "image/gif", data: VisionTestFixtures.tinyPNG))
        }
        await #expect(throws: VisionError.invalidFrame(reason: "pixelHeight must be positive")) {
            _ = try await analyzer.analyze(frame: VisionFrame(source: .screen, mimeType: "image/png", data: VisionTestFixtures.tinyPNG, pixelHeight: 0))
        }
        await #expect(throws: VisionError.invalidFrame(reason: "frame data exceeds 20 MiB")) {
            _ = try await analyzer.analyze(frame: VisionFrame(source: .screen, mimeType: "image/png", data: Data(count: VisionFrame.maximumByteCount + 1)))
        }
    }

    @Test("Undecodable bytes throw unsupportedImageData", arguments: [
        Data("not an image".utf8),
        Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        Data([0xFF, 0xD8, 0xFF]),
        Data(count: 1024)
    ])
    func undecodableBytes(data: Data) async {
        await #expect(throws: VisionError.unsupportedImageData) {
            _ = try await AppleVisionAnalyzer().analyze(frame: VisionFrame(source: .stillImage, mimeType: "image/png", data: data))
        }
    }

    @Test("A 20 MiB payload at the byte limit passes validation and fails decoding, not validation")
    func maximumSizedGarbage() async {
        let frame = VisionFrame(source: .stillImage, mimeType: "image/jpeg", data: Data(repeating: 0x42, count: VisionFrame.maximumByteCount))
        await #expect(throws: VisionError.unsupportedImageData) {
            _ = try await AppleVisionAnalyzer().analyze(frame: frame)
        }
    }

    // MARK: Normal OCR

    @Test("OCR at each recognition level recognizes rendered text with normalized geometry and confidence", arguments: [
        AppleVisionAnalyzer.RecognitionLevel.accurate, .fast
    ])
    func recognizesRenderedText(level: AppleVisionAnalyzer.RecognitionLevel) async throws {
        let frame = try textFrame(["ARCHON VISION"], id: "ocr-frame")
        let before = Date()
        let observation = try await AppleVisionAnalyzer(recognitionLevel: level).analyze(frame: frame)
        #expect(observation.frameID == "ocr-frame")
        #expect(observation.analyzedAt >= before)
        #expect(UUID(uuidString: observation.id) != nil)
        #expect(normalizedLetters(observation.recognizedText).contains("ARCHONVISION"))
        #expect(!observation.textBlocks.isEmpty)
        for block in observation.textBlocks {
            #expect(block.confidence > 0 && block.confidence <= 1)
            #expect(block.boundingBox.x >= 0 && block.boundingBox.y >= 0)
            #expect(block.boundingBox.width > 0 && block.boundingBox.height > 0)
            #expect(block.boundingBox.x + block.boundingBox.width <= 1.0001)
            #expect(block.boundingBox.y + block.boundingBox.height <= 1.0001)
        }
        #expect(observation.recognizedText == observation.textBlocks.map(\.text).joined(separator: "\n"))
    }

    @Test("Multi-line OCR returns one block per line with bottom-left-origin geometry")
    func multiLineGeometry() async throws {
        let frame = try textFrame(["TOP LINE", "BOTTOM LINE"])
        let observation = try await AppleVisionAnalyzer(recognitionLevel: .accurate).analyze(frame: frame)
        let top = try #require(observation.textBlocks.first { normalizedLetters($0.text).contains("TOPLINE") })
        let bottom = try #require(observation.textBlocks.first { normalizedLetters($0.text).contains("BOTTOMLINE") })
        #expect(top.boundingBox.y > bottom.boundingBox.y)
        #expect(top.id != bottom.id)
    }

    @Test("Language correction can be disabled without breaking recognition")
    func languageCorrectionToggle() async throws {
        let frame = try textFrame(["HELLO WORLD"])
        for correction in [true, false] {
            let observation = try await AppleVisionAnalyzer(recognitionLevel: .accurate, usesLanguageCorrection: correction).analyze(frame: frame)
            #expect(normalizedLetters(observation.recognizedText).contains("HELLOWORLD"))
        }
    }

    @Test("JPEG and HEIC encoded frames are decoded and analyzed", arguments: [
        (UTType.jpeg, "image/jpeg"), (UTType.heic, "image/heic")
    ])
    func analyzesOtherFormats(type: UTType, mimeType: String) async throws {
        let frame = try textFrame(["FORMAT TEST"], type: type, mimeType: mimeType)
        let observation = try await AppleVisionAnalyzer(recognitionLevel: .accurate).analyze(frame: frame)
        #expect(normalizedLetters(observation.recognizedText).contains("FORMATTEST"))
    }

    @Test("Declared MIME type is not used for decoding: PNG bytes labelled image/jpeg still analyze")
    func mimeTypeMismatchIsSniffed() async throws {
        let frame = try textFrame(["SNIFFED"], type: .png, mimeType: "image/jpeg")
        let observation = try await AppleVisionAnalyzer(recognitionLevel: .accurate).analyze(frame: frame)
        #expect(normalizedLetters(observation.recognizedText).contains("SNIFFED"))
    }

    @Test("Blank images of at least 3x3 pixels produce no text and well-formed observations")
    func blankImages() async throws {
        for (width, height) in [(3, 3), (64, 64), (2000, 10)] {
            let png = VisionTestFixtures.png(VisionTestFixtures.solidImage(width: width, height: height, red: 1, green: 1, blue: 1))
            let frame = VisionFrame(source: .stillImage, mimeType: "image/png", data: png)
            let observation = try await AppleVisionAnalyzer().analyze(frame: frame)
            #expect(observation.textBlocks.isEmpty)
            #expect(observation.recognizedText.isEmpty)
            #expect(observation.frameID == frame.id)
        }
    }

    @Test("Images with a dimension of 2 pixels or less surface the underlying Vision framework error", arguments: [
        (1, 1), (2, 2), (2, 100), (100, 2)
    ])
    func tinyImagesSurfaceVisionError(width: Int, height: Int) async throws {
        // Documented behaviour: the modern Vision API rejects such images
        // itself with its Swift VisionError type; ArchonVision passes it through.
        let png = VisionTestFixtures.png(VisionTestFixtures.solidImage(width: width, height: height, red: 0, green: 0, blue: 0))
        let frame = VisionFrame(source: .stillImage, mimeType: "image/png", data: png)
        do {
            _ = try await AppleVisionAnalyzer().analyze(frame: frame)
            Issue.record("expected Vision to reject a \(width)x\(height) image")
        } catch let error as VisionError {
            Issue.record("unexpected VisionError \(error)")
        } catch {
            #expect(String(reflecting: type(of: error)) == "Vision.VisionError")
            #expect(error.localizedDescription.contains("each dimension has to be more than 2 pixels"))
        }
    }

    // MARK: Labels

    @Test("Image labels honour maximumLabels, minimumLabelConfidence, and descending order")
    func labelBounds() async throws {
        let frame = try textFrame(["A DOCUMENT WITH TEXT", "SECOND LINE"])
        let permissive = try await AppleVisionAnalyzer(maximumLabels: 1000, minimumLabelConfidence: 0).analyze(frame: frame)
        #expect(!permissive.labels.isEmpty, "Vision classification produced no labels at threshold 0")
        #expect(permissive.labels.map(\.confidence) == permissive.labels.map(\.confidence).sorted(by: >))
        #expect(Set(permissive.labels.map(\.id)).count == permissive.labels.count)
        for label in permissive.labels {
            #expect(!label.identifier.isEmpty)
            #expect(label.confidence >= 0 && label.confidence <= 1)
        }

        let capped = try await AppleVisionAnalyzer(maximumLabels: 2, minimumLabelConfidence: 0).analyze(frame: frame)
        #expect(capped.labels.count == min(2, permissive.labels.count))
        #expect(capped.labels.map(\.identifier) == Array(permissive.labels.prefix(2)).map(\.identifier))

        let none = try await AppleVisionAnalyzer(maximumLabels: 0).analyze(frame: frame)
        #expect(none.labels.isEmpty)
        #expect(!none.textBlocks.isEmpty)

        let threshold: Float = 0.05
        let filtered = try await AppleVisionAnalyzer(maximumLabels: 1000, minimumLabelConfidence: threshold).analyze(frame: frame)
        #expect(filtered.labels.allSatisfy { $0.confidence >= threshold })
        #expect(filtered.labels.map(\.identifier) == permissive.labels.filter { $0.confidence >= threshold }.map(\.identifier))

        let strict = try await AppleVisionAnalyzer(maximumLabels: 1000, minimumLabelConfidence: 1).analyze(frame: frame)
        #expect(strict.labels.allSatisfy { $0.confidence >= 1 })
    }

    @Test("Analysis is deterministic for the same frame and configuration")
    func deterministic() async throws {
        let frame = try textFrame(["REPEATABLE"])
        let analyzer = AppleVisionAnalyzer(recognitionLevel: .accurate, maximumLabels: 5, minimumLabelConfidence: 0)
        let first = try await analyzer.analyze(frame: frame)
        let second = try await analyzer.analyze(frame: frame)
        #expect(first.recognizedText == second.recognizedText)
        #expect(first.labels.map(\.identifier) == second.labels.map(\.identifier))
        #expect(first.id != second.id)
        #expect(first.frameID == second.frameID)
    }

    // MARK: Concurrency, cancellation, protocol usage

    @Test("Concurrent analyses on one shared analyzer return results bound to their own frames")
    func concurrentAnalyses() async throws {
        let words = ["ALPHA", "BRAVO", "CHARLIE", "DELTA", "FOXTROT", "GOLF"]
        let frames = try words.map { try textFrame([$0], id: "frame-\($0)") }
        let analyzer: any VisionFrameAnalyzer = AppleVisionAnalyzer(recognitionLevel: .accurate)
        let results = try await withThrowingTaskGroup(of: (String, VisionObservation).self) { group in
            for (word, frame) in zip(words, frames) {
                group.addTask { (word, try await analyzer.analyze(frame: frame)) }
            }
            var collected: [(String, VisionObservation)] = []
            for try await result in group { collected.append(result) }
            return collected
        }
        #expect(results.count == words.count)
        for (word, observation) in results {
            #expect(observation.frameID == "frame-\(word)")
            #expect(normalizedLetters(observation.recognizedText).contains(word))
        }
    }

    @Test("Cancelling an in-flight analysis leaves the analyzer reusable")
    func cancellationLeavesAnalyzerUsable() async throws {
        let analyzer = AppleVisionAnalyzer(recognitionLevel: .accurate)
        let frame = try textFrame(["CANCEL ME"])
        let task = Task { try await analyzer.analyze(frame: frame) }
        task.cancel()
        // Vision requests are synchronous and not cancellation-aware: the
        // cancelled task either completes with a full observation or throws.
        switch await task.result {
        case .success(let observation): #expect(observation.frameID == frame.id)
        case .failure(let error):
            if !(error is CancellationError) {
                #expect(String(reflecting: type(of: error)) == "Vision.VisionError")
                #expect(["RecognizeTextRequest was cancelled.", "ClassifyImageRequest was cancelled."].contains(error.localizedDescription))
            }
        }
        let after = try await analyzer.analyze(frame: frame)
        #expect(normalizedLetters(after.recognizedText).contains("CANCELME"))
    }

    @Test("Host-defined VisionFrameAnalyzer conformers compose with AppleVisionAnalyzer")
    func protocolComposition() async throws {
        struct RedactingAnalyzer<Base: VisionFrameAnalyzer>: VisionFrameAnalyzer {
            let base: Base
            func analyze(frame: VisionFrame) async throws -> VisionObservation {
                let observation = try await base.analyze(frame: frame)
                return VisionObservation(
                    id: observation.id,
                    frameID: observation.frameID,
                    analyzedAt: observation.analyzedAt,
                    textBlocks: observation.textBlocks.map {
                        RecognizedTextBlock(id: $0.id, text: String(repeating: "*", count: $0.text.count), confidence: $0.confidence, boundingBox: $0.boundingBox)
                    },
                    labels: observation.labels
                )
            }
        }
        let frame = try textFrame(["SECRET"])
        let analyzers: [any VisionFrameAnalyzer] = [AppleVisionAnalyzer(recognitionLevel: .accurate), RedactingAnalyzer(base: AppleVisionAnalyzer(recognitionLevel: .accurate))]
        let plain = try await analyzers[0].analyze(frame: frame)
        let redacted = try await analyzers[1].analyze(frame: frame)
        #expect(normalizedLetters(plain.recognizedText).contains("SECRET"))
        #expect(!redacted.recognizedText.isEmpty)
        #expect(redacted.recognizedText.allSatisfy { $0 == "*" || $0 == "\n" })
        #expect(redacted.textBlocks.map(\.boundingBox) == plain.textBlocks.map(\.boundingBox))
    }

    @Test("Observations produced by analysis round-trip through Codable")
    func analysisOutputCodable() async throws {
        let observation = try await AppleVisionAnalyzer(recognitionLevel: .accurate, minimumLabelConfidence: 0).analyze(frame: textFrame(["CODABLE"]))
        let decoded = try JSONDecoder().decode(VisionObservation.self, from: JSONEncoder().encode(observation))
        #expect(decoded == observation)
    }
}
