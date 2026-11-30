import CoreGraphics
import Foundation
import ImageIO

#if canImport(Vision)
import Vision
#endif

/// Rectangle in Vision's normalized coordinate space.
public struct VisionNormalizedRect: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct RecognizedTextBlock: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let text: String
    public let confidence: Float
    public let boundingBox: VisionNormalizedRect

    public init(id: String = UUID().uuidString, text: String, confidence: Float, boundingBox: VisionNormalizedRect) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
    }
}

public struct ImageLabel: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let identifier: String
    public let confidence: Float

    public init(id: String = UUID().uuidString, identifier: String, confidence: Float) {
        self.id = id
        self.identifier = identifier
        self.confidence = confidence
    }
}


private actor VisionAnalysisGate {
    private var acquired = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !acquired {
            acquired = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            acquired = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// Structured local perception output. No pixels or results leave the device.
public struct VisionObservation: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let frameID: String
    public let analyzedAt: Date
    public let textBlocks: [RecognizedTextBlock]
    public let labels: [ImageLabel]

    public init(
        id: String = UUID().uuidString,
        frameID: String,
        analyzedAt: Date = Date(),
        textBlocks: [RecognizedTextBlock],
        labels: [ImageLabel] = []
    ) {
        self.id = id
        self.frameID = frameID
        self.analyzedAt = analyzedAt
        self.textBlocks = textBlocks
        self.labels = labels
    }

    public var recognizedText: String {
        textBlocks.map(\.text).joined(separator: "\n")
    }
}

public protocol VisionFrameAnalyzer: Sendable {
    func analyze(frame: VisionFrame) async throws -> VisionObservation
}

/// On-device OCR and image-label analyzer backed by Apple's Vision framework.
public struct AppleVisionAnalyzer: VisionFrameAnalyzer {
    public enum RecognitionLevel: Sendable {
        case fast
        case accurate
    }

    public var recognitionLevel: RecognitionLevel
    public var usesLanguageCorrection: Bool
    private static let analysisGate = VisionAnalysisGate()
    /// Clamped to `>= 0` on every assignment, matching the initializer.
    public var maximumLabels: Int {
        didSet { maximumLabels = max(0, maximumLabels) }
    }
    /// Clamped to `0...1` on every assignment, matching the initializer.
    public var minimumLabelConfidence: Float {
        didSet { minimumLabelConfidence = max(0, min(1, minimumLabelConfidence)) }
    }

    public init(
        recognitionLevel: RecognitionLevel = .fast,
        usesLanguageCorrection: Bool = true,
        maximumLabels: Int = 8,
        minimumLabelConfidence: Float = 0.2
    ) {
        self.recognitionLevel = recognitionLevel
        self.usesLanguageCorrection = usesLanguageCorrection
        self.maximumLabels = max(0, maximumLabels)
        self.minimumLabelConfidence = max(0, min(1, minimumLabelConfidence))
    }

    public func analyze(frame: VisionFrame) async throws -> VisionObservation {
        #if os(macOS) && canImport(Vision)
        await Self.analysisGate.acquire()
        do {
            let observation = try await analyzeUncoordinated(frame: frame)
            await Self.analysisGate.release()
            return observation
        } catch {
            await Self.analysisGate.release()
            throw error
        }
        #else
        return try await analyzeUncoordinated(frame: frame)
        #endif
    }

    private func analyzeUncoordinated(frame: VisionFrame) async throws -> VisionObservation {
        let validFrame = try frame.validated()
        #if canImport(Vision)
        guard let image = Self.cgImage(from: validFrame.data) else {
            throw VisionError.unsupportedImageData
        }

        let classifyRequest = ClassifyImageRequest()
        async let classifications = classifyRequest.perform(on: image)

        let textBlocks = try await Self.recognizeTextModern(image: image, level: recognitionLevel, usesLanguageCorrection: usesLanguageCorrection)
        let classificationResults = try await classifications

        let labels = classificationResults
            .filter { $0.confidence >= minimumLabelConfidence }
            .sorted { $0.confidence > $1.confidence }
            .prefix(maximumLabels)
            .map { ImageLabel(identifier: $0.identifier, confidence: $0.confidence) }

        return VisionObservation(frameID: validFrame.id, textBlocks: textBlocks, labels: Array(labels))
        #else
        throw VisionError.analyzerUnavailable("Apple Vision framework is unavailable on this platform")
        #endif
    }

    #if canImport(Vision)
    private static func recognizeTextModern(
        image: CGImage,
        level: RecognitionLevel,
        usesLanguageCorrection: Bool
    ) async throws -> [RecognizedTextBlock] {
        #if os(macOS)
        if level == .accurate {
            let accurateBlocks = try? await performTextRecognition(image: image, level: .accurate, usesLanguageCorrection: usesLanguageCorrection)
            if let accurateBlocks, !accurateBlocks.isEmpty { return accurateBlocks }
            return try await performTextRecognition(image: image, level: .fast, usesLanguageCorrection: usesLanguageCorrection)
        }
        #endif
        return try await performTextRecognition(image: image, level: level, usesLanguageCorrection: usesLanguageCorrection)
    }


    private static func performTextRecognition(
        image: CGImage,
        level: RecognitionLevel,
        usesLanguageCorrection: Bool
    ) async throws -> [RecognizedTextBlock] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = level == .accurate ? .accurate : .fast
        request.usesLanguageCorrection = usesLanguageCorrection
        let observations = try await request.perform(on: image)
        return observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedTextBlock(
                text: candidate.string,
                confidence: candidate.confidence,
                boundingBox: rect(observation.boundingBox)
            )
        }
    }

    private static func rect(_ rect: NormalizedRect) -> VisionNormalizedRect {
        VisionNormalizedRect(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
    }

    private static func rect(_ rect: CGRect) -> VisionNormalizedRect {
        VisionNormalizedRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
    }
    #endif

    private static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
