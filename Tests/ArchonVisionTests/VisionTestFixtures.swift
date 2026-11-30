import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Deterministic, in-process image fixtures. Images are rendered with
/// CoreGraphics/CoreText. PNG bytes are encoded locally so parallel test
/// execution does not depend on ImageIO encoder behavior; JPEG/HEIC coverage
/// uses ImageIO only for those format-specific cases.
enum VisionTestFixtures {
    /// 4x4 PNG used by the original suite.
    static let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAD0lEQVR4nGP4jwQYiOMAANuQL9FuRbCyAAAAAElFTkSuQmCC")!

    static func renderText(_ lines: [String], width: Int = 1000, lineHeight: Int = 140, fontSize: CGFloat = 72) -> CGImage {
        let height = lineHeight * max(1, lines.count) + 40
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        for (index, line) in lines.enumerated() {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            ]
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes))
            // CoreGraphics origin is bottom-left: first line is drawn highest.
            context.textPosition = CGPoint(x: 40, y: CGFloat(height - 20 - lineHeight * (index + 1)) + 30)
            CTLineDraw(ctLine, context)
        }
        return context.makeImage()!
    }

    static func solidImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }


    /// Loads a pre-rendered OCR fixture when one exists. Static bytes remove
    /// platform font/encoder variance from tests; the rendered fallback keeps
    /// the helper usable for ad hoc local cases.
    static func fixtureData(lines: [String], as type: UTType) -> Data? {
        let name = lines.joined(separator: "-").lowercased().replacingOccurrences(of: " ", with: "-")
        let fileExtension = type == .jpeg ? "jpg" : (type == .heic ? "heic" : "png")
        if let url = Bundle.module.url(forResource: name, withExtension: fileExtension),
           let data = try? Data(contentsOf: url) {
            return data
        }
        return encode(renderText(lines), as: type)
    }

    static func encode(_ image: CGImage, as type: UTType) -> Data? {
        if type == .png {
            return encodePNG(image)
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func png(_ image: CGImage) -> Data {
        guard let data = encodePNG(image) else {
            preconditionFailure("deterministic PNG encoding failed")
        }
        return data
    }

    static func decodedSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return (image.width, image.height)
    }

    static func isPNG(_ data: Data) -> Bool {
        data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data else { return nil }

        let rowByteCount = width * 4
        var scanlines = Data()
        scanlines.reserveCapacity((rowByteCount + 1) * height)
        for row in 0..<height {
            scanlines.append(0)
            let rowPointer = pixels.advanced(by: row * context.bytesPerRow).assumingMemoryBound(to: UInt8.self)
            scanlines.append(rowPointer, count: rowByteCount)
        }

        guard let compressed = zlibCompress(scanlines) else { return nil }
        var ihdr = Data()
        appendBigEndian(UInt32(width), to: &ihdr)
        appendBigEndian(UInt32(height), to: &ihdr)
        ihdr.append(contentsOf: [8, 6, 0, 0, 0])

        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        png.append(pngChunk(type: "IHDR", payload: ihdr))
        png.append(pngChunk(type: "IDAT", payload: compressed))
        png.append(pngChunk(type: "IEND", payload: Data()))
        return png
    }

    private static func zlibCompress(_ input: Data) -> Data? {
        var output = Data([0x78, 0x01])
        var offset = 0
        repeat {
            let blockCount = min(65_535, input.count - offset)
            let isFinal = offset + blockCount == input.count
            output.append(isFinal ? 1 : 0)
            let length = UInt16(blockCount)
            output.append(UInt8(length & 0xff))
            output.append(UInt8(length >> 8))
            let complement = ~length
            output.append(UInt8(complement & 0xff))
            output.append(UInt8(complement >> 8))
            output.append(contentsOf: input[offset..<(offset + blockCount)])
            offset += blockCount
        } while offset < input.count
        appendBigEndian(adler32(input), to: &output)
        return output
    }

    private static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        return (b << 16) | a
    }

    private static func pngChunk(type: String, payload: Data) -> Data {
        var output = Data()
        appendBigEndian(UInt32(payload.count), to: &output)
        let typeData = Data(type.utf8)
        output.append(typeData)
        output.append(payload)
        var crcInput = typeData
        crcInput.append(payload)
        appendBigEndian(crc32(crcInput), to: &output)
        return output
    }

    private static func appendBigEndian(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1
            }
        }
        return crc ^ 0xffff_ffff
    }
}
