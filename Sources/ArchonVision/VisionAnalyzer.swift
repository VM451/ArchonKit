import CoreGraphics
import Foundation
import ImageIO

#if canImport(Vision)
import Vision
import CoreML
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
        let validFrame = try frame.validated()
        #if canImport(Vision)
        guard let image = Self.cgImage(from: validFrame.data) else {
            throw VisionError.unsupportedImageData
        }

        var textRequest = RecognizeTextRequest()
        textRequest.recognitionLevel = recognitionLevel == .accurate ? .accurate : .fast
        textRequest.usesLanguageCorrection = usesLanguageCorrection
        if recognitionLevel == .accurate {
            Self.preferCPUComputeDevices(for: &textRequest)
        }
        let configuredTextRequest = textRequest
        let classifyRequest = ClassifyImageRequest()

        async let textObservations = configuredTextRequest.perform(on: image)
        async let classifications = classifyRequest.perform(on: image)
        let (textResults, classificationResults) = try await (textObservations, classifications)

        let textBlocks = textResults.compactMap { observation -> RecognizedTextBlock? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedTextBlock(
                text: candidate.string,
                confidence: candidate.confidence,
                boundingBox: Self.rect(observation.boundingBox)
            )
        }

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
    private static func preferCPUComputeDevices(for request: inout RecognizeTextRequest) {
        for (stage, devices) in request.supportedComputeStageDevices {
            guard let cpuDevice = devices.first(where: {
                if case .cpu = $0 { return true }
                return false
            }) else { continue }
            request.setComputeDevice(cpuDevice, for: stage)
        }
    }

    private static func rect(_ rect: NormalizedRect) -> VisionNormalizedRect {
        VisionNormalizedRect(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
    }
    #endif

    private static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
