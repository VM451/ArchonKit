import Foundation

/// Origin of a visual frame supplied to perception analyzers.
public enum VisionFrameSource: String, Codable, Sendable, Equatable {
    case camera
    case screen
    case stillImage
    case video
    case other
}

/// A bounded image frame. ArchonVision analyzes host-supplied pixels; capture
/// permissions, lifecycle, and user consent remain host-owned unless a package
/// capturer such as ScreenCaptureKit is explicitly started.
public struct VisionFrame: Codable, Sendable, Equatable, Identifiable {
    public static let maximumByteCount = 20 * 1024 * 1024

    public let id: String
    public let source: VisionFrameSource
    public let mimeType: String
    public let data: Data
    public let capturedAt: Date
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    public let metadata: [String: String]

    public init(
        id: String = UUID().uuidString,
        source: VisionFrameSource,
        mimeType: String,
        data: Data,
        capturedAt: Date = Date(),
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.source = source
        self.mimeType = mimeType
        self.data = data
        self.capturedAt = capturedAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.metadata = metadata
    }

    public func validated() throws -> VisionFrame {
        guard !data.isEmpty else { throw VisionError.invalidFrame(reason: "frame data is empty") }
        guard data.count <= Self.maximumByteCount else { throw VisionError.invalidFrame(reason: "frame data exceeds 20 MiB") }
        guard ["image/png", "image/jpeg", "image/heic", "image/heif"].contains(mimeType.lowercased()) else {
            throw VisionError.invalidFrame(reason: "mimeType must be PNG, JPEG, HEIC, or HEIF")
        }
        if let pixelWidth, pixelWidth <= 0 { throw VisionError.invalidFrame(reason: "pixelWidth must be positive") }
        if let pixelHeight, pixelHeight <= 0 { throw VisionError.invalidFrame(reason: "pixelHeight must be positive") }
        return self
    }
}

public enum VisionError: Error, LocalizedError, Equatable, Sendable {
    case invalidFrame(reason: String)
    case unsupportedImageData
    case analyzerUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFrame(let reason): "Invalid vision frame: \(reason)"
        case .unsupportedImageData: "The frame data could not be decoded as an image."
        case .analyzerUnavailable(let reason): "Vision analyzer unavailable: \(reason)"
        }
    }
}
