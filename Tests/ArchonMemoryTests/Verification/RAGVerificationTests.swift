import Compression
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ArchonMemory

private typealias F = VerificationFixtures

private enum RenderFixtures {
    /// Renders each string onto its own PDF page with CoreText (a real PDF, not a mock).
    static func pdf(pages: [String]) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for text in pages {
            context.beginPDFPage(nil)
            let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
            let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Renders black text on a white bitmap and returns PNG data.
    static func png(text: String?, width: Int, height: Int) -> Data {
        if text == "ARCHON 2026", width == 900, height == 240,
           let url = Bundle.module.url(forResource: "archon-2026", withExtension: "png"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return Data() }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let text {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 72, nil)
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            ])
            context.textPosition = CGPoint(x: 40, y: CGFloat(height) / 2 - 24)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        guard let image = context.makeImage() else { return Data() }
        return pngEncoded(image) ?? Data()
    }

    /// Encodes RGBA scanlines as a PNG without ImageIO. This keeps the OCR
    /// input deterministic when many test suites execute in parallel.
    private static func pngEncoded(_ image: CGImage) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.data else { return nil }
        let rowCount = image.width * 4
        var scanlines = Data()
        scanlines.reserveCapacity((rowCount + 1) * image.height)
        for row in 0..<image.height {
            scanlines.append(0)
            scanlines.append(pixels.advanced(by: row * context.bytesPerRow).assumingMemoryBound(to: UInt8.self), count: rowCount)
        }
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = Data()
        appendUInt32(UInt32(image.width), to: &ihdr)
        appendUInt32(UInt32(image.height), to: &ihdr)
        ihdr.append(contentsOf: [8, 6, 0, 0, 0])
        png.append(pngChunk("IHDR", ihdr))
        png.append(pngChunk("IDAT", zlibStored(scanlines)))
        png.append(pngChunk("IEND", Data()))
        return png
    }

    private static func zlibStored(_ input: Data) -> Data {
        let capacity = input.count + (input.count >> 12) + (input.count >> 14) + (input.count >> 25) + 64
        var compressed = Data(count: capacity)
        let compressedCount = compressed.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                compression_encode_buffer(destination.baseAddress!.assumingMemoryBound(to: UInt8.self), capacity, source.baseAddress!.assumingMemoryBound(to: UInt8.self), input.count, nil, COMPRESSION_ZLIB)
            }
        }
        if compressedCount > 0 {
            var output = Data([0x78, 0x9c])
            output.append(compressed.prefix(compressedCount))
            appendUInt32(adler32(input), to: &output)
            return output
        }

        // Fallback to valid stored DEFLATE blocks if the platform compressor
        // declines a pathological input.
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
        appendUInt32(adler32(input), to: &output)
        return output
    }

    private static func pngChunk(_ type: String, _ payload: Data) -> Data {
        var output = Data()
        appendUInt32(UInt32(payload.count), to: &output)
        let typeData = Data(type.utf8)
        output.append(typeData)
        output.append(payload)
        var crcInput = typeData
        crcInput.append(payload)
        appendUInt32(crc32(crcInput), to: &output)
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

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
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

@Suite("Verification: document loaders and input limits")
struct DocumentLoaderVerificationTests {
    @Test("DocumentPage and LoadedDocument store fields, default sensibly and round-trip")
    func loadedDocumentModels() throws {
        let page = DocumentPage(pageNumber: 2, content: "body", sectionHeading: "Intro")
        #expect(page.pageNumber == 2 && page.content == "body" && page.sectionHeading == "Intro")
        #expect(DocumentPage(pageNumber: 1, content: "x").sectionHeading == nil)
        #expect(try F.roundTrip(page) == page)

        let document = LoadedDocument(id: "doc-1", title: "T", content: "C", sourceURL: "file:///x", mimeType: "text/markdown", fileExtension: "md", pages: [page], sectionHeadings: ["Intro"], metadata: ["k": "v"])
        #expect(document.id == "doc-1" && document.title == "T" && document.content == "C" && document.sourceURL == "file:///x")
        #expect(document.mimeType == "text/markdown" && document.fileExtension == "md")
        #expect(document.pages == [page] && document.sectionHeadings == ["Intro"] && document.metadata == ["k": "v"])
        #expect(try F.roundTrip(document) == document)
        let defaults = LoadedDocument(title: "T", content: "C")
        #expect(UUID(uuidString: defaults.id) != nil)
        #expect(defaults.sourceURL == nil && defaults.mimeType == "text/plain" && defaults.fileExtension == "txt")
        #expect(defaults.pages.isEmpty && defaults.sectionHeadings.isEmpty && defaults.metadata.isEmpty)
    }

    @Test("DocumentInputLimits constants and data boundary")
    func inputLimitsData() throws {
        #expect(DocumentInputLimits.maxBytes == 8_388_608)
        #expect(DocumentInputLimits.maximumPDFPages == 1_024)
        #expect(DocumentInputLimits.maximumExtractedTextBytes == 8_388_608)
        #expect(PlainTextDocumentLoader.maxInputBytes == DocumentInputLimits.maxBytes)
        try DocumentInputLimits.validate(data: Data())
        try DocumentInputLimits.validate(data: Data(count: 8_388_608))
        #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 8_388_608)) {
            try DocumentInputLimits.validate(data: Data(count: 8_388_609))
        }
    }

    @Test("DocumentInputLimits.validate(fileURL:) accepts only bounded regular local files")
    func inputLimitsFile() throws {
        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let failure = ArchonMemoryError.documentLoadFailed("Document input must be a regular file no larger than 8388608 bytes.")
        let regular = directory.appendingPathComponent("ok.txt")
        try Data("ok".utf8).write(to: regular)
        try DocumentInputLimits.validate(fileURL: regular)
        let exact = directory.appendingPathComponent("exact.bin")
        try Data(count: 8_388_608).write(to: exact)
        try DocumentInputLimits.validate(fileURL: exact)
        let oversized = directory.appendingPathComponent("big.bin")
        try Data(count: 8_388_609).write(to: oversized)
        #expect(throws: failure) { try DocumentInputLimits.validate(fileURL: oversized) }
        #expect(throws: failure) { try DocumentInputLimits.validate(fileURL: directory) }
        #expect(throws: failure) { try DocumentInputLimits.validate(fileURL: directory.appendingPathComponent("missing.txt")) }
        #expect(throws: failure) { try DocumentInputLimits.validate(fileURL: URL(string: "https://example.com/file.txt")!) }
    }

    @Test("PlainTextDocumentLoader loads files strictly and data leniently")
    func plainText() async throws {
        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let loader = PlainTextDocumentLoader()
        #expect(loader.supportedExtensions == ["txt", "text", "rtf", "log", "org"])

        let file = directory.appendingPathComponent("Notes.TXT")
        try Data("héllo wörld".utf8).write(to: file)
        let fromFile = try #require(try await loader.load(from: file).first)
        #expect(fromFile.title == "Notes" && fromFile.content == "héllo wörld")
        #expect(fromFile.sourceURL == file.absoluteString && fromFile.mimeType == "text/plain" && fromFile.fileExtension == "txt")
        #expect(fromFile.pages == [DocumentPage(pageNumber: 1, content: "héllo wörld")])
        #expect(fromFile.metadata == ["filename": "Notes.TXT"])

        let binary = directory.appendingPathComponent("bad.txt")
        try Data([0xFF, 0xFE, 0xFD]).write(to: binary)
        await #expect(throws: ArchonMemoryError.documentLoadFailed("The text file is not valid UTF-8.")) {
            try await loader.load(from: binary)
        }
        await #expect(throws: ArchonMemoryError.self) { try await loader.load(from: directory.appendingPathComponent("missing.txt")) }

        let fromData = try #require(try await loader.load(data: Data("body".utf8), filename: "README", metadata: ["k": "v"]).first)
        #expect(fromData.title == "README" && fromData.fileExtension == "txt" && fromData.sourceURL == nil && fromData.metadata == ["k": "v"])
        let lossy = try #require(try await loader.load(data: Data([0x61, 0xFF, 0x62]), filename: "a.log", metadata: [:]).first)
        #expect(lossy.content == "a\u{FFFD}b" && lossy.fileExtension == "log")
        let empty = try #require(try await loader.load(data: Data(), filename: "empty.txt", metadata: [:]).first)
        #expect(empty.content.isEmpty && empty.pages.count == 1)
        await #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 8_388_608)) {
            try await loader.load(data: Data(count: 8_388_609), filename: "big.txt", metadata: [:])
        }
    }

    @Test("MarkdownDocumentLoader sections content by heading and falls back to the filename title")
    func markdown() async throws {
        let loader = MarkdownDocumentLoader()
        #expect(loader.supportedExtensions == ["md", "markdown", "mdown", "mkd"])
        let text = "preface line\n# Guide\nintro body\n## Setup\nsetup body\n"
        let document = try #require(try await loader.load(data: Data(text.utf8), filename: "guide.md", metadata: ["sourceURL": "file:///guide.md", "k": "v"]).first)
        #expect(document.title == "Guide")
        #expect(document.content == text)
        #expect(document.sourceURL == "file:///guide.md" && document.mimeType == "text/markdown" && document.fileExtension == "md")
        #expect(document.sectionHeadings == ["Guide", "Setup"])
        #expect(document.pages == [
            DocumentPage(pageNumber: 1, content: "preface line", sectionHeading: "Introduction"),
            DocumentPage(pageNumber: 2, content: "# Guide\nintro body", sectionHeading: "Guide"),
            DocumentPage(pageNumber: 3, content: "## Setup\nsetup body", sectionHeading: "Setup")
        ])
        #expect(document.metadata == ["sourceURL": "file:///guide.md", "k": "v"])

        let plain = try #require(try await loader.load(data: Data("no headings here".utf8), filename: "plain.markdown", metadata: [:]).first)
        #expect(plain.title == "plain" && plain.sectionHeadings.isEmpty)
        #expect(plain.pages == [DocumentPage(pageNumber: 1, content: "no headings here", sectionHeading: "Introduction")])
        let blank = try #require(try await loader.load(data: Data(), filename: "blank.md", metadata: [:]).first)
        #expect(blank.pages == [DocumentPage(pageNumber: 1, content: "")])

        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("doc.md")
        try Data("# From Disk\nbody".utf8).write(to: file)
        let fromFile = try #require(try await loader.load(from: file).first)
        #expect(fromFile.title == "From Disk" && fromFile.sourceURL == file.absoluteString)
    }

    @Test("CodeDocumentLoader records declaration lines and a language MIME type")
    func code() async throws {
        let loader = CodeDocumentLoader()
        #expect(loader.supportedExtensions.contains("swift") && loader.supportedExtensions.contains("py") && loader.supportedExtensions.count == 18)
        let source = "import Foundation\nstruct Point {\n    func length() -> Double { 0 }\n}\nlet x = 1\n"
        let document = try #require(try await loader.load(data: Data(source.utf8), filename: "Point.SWIFT", metadata: ["sourceURL": "file:///Point.swift"]).first)
        #expect(document.title == "Point.SWIFT" && document.content == source)
        #expect(document.mimeType == "text/x-swift" && document.fileExtension == "swift" && document.sourceURL == "file:///Point.swift")
        #expect(document.sectionHeadings == ["struct Point {", "func length() -> Double { 0 }"])
        #expect(document.pages == [DocumentPage(pageNumber: 1, content: source, sectionHeading: "struct Point {")])
        let noSymbols = try #require(try await loader.load(data: Data("x = 1".utf8), filename: "script.py", metadata: [:]).first)
        #expect(noSymbols.sectionHeadings.isEmpty && noSymbols.pages.first?.sectionHeading == nil && noSymbols.mimeType == "text/x-py")

        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("tool.py")
        try Data("def run():\n    pass\n".utf8).write(to: file)
        let fromFile = try #require(try await loader.load(from: file).first)
        #expect(fromFile.sectionHeadings == ["def run():"] && fromFile.sourceURL == file.absoluteString)
    }

    @Test("StructuredDataDocumentLoader normalises JSON and flattens CSV/TSV rows")
    func structuredData() async throws {
        let loader = StructuredDataDocumentLoader()
        #expect(loader.supportedExtensions == ["csv", "tsv", "json"])

        let json = try #require(try await loader.load(data: Data(#"{"b":1,"a":[true,null]}"#.utf8), filename: "data.json", metadata: ["sourceURL": "file:///data.json"]).first)
        #expect(json.mimeType == "application/json" && json.fileExtension == "json" && json.title == "data.json" && json.sourceURL == "file:///data.json")
        let reparsed = try #require(JSONSerialization.jsonObject(with: Data(json.content.utf8)) as? [String: Any])
        #expect(reparsed["b"] as? Int == 1)
        #expect(try #require(json.content.range(of: "\"a\"")).lowerBound < (try #require(json.content.range(of: "\"b\""))).lowerBound, "keys are sorted")
        #expect(json.content.contains("\n"), "output is pretty-printed")

        let csv = try #require(try await loader.load(data: Data("name, \"city\"\nAda,London,extra\n\nGrace,NYC\n".utf8), filename: "people.csv", metadata: [:]).first)
        #expect(csv.mimeType == "text/csv" && csv.fileExtension == "csv")
        #expect(csv.sectionHeadings == ["name", "city"])
        #expect(csv.content == "name: Ada | city: London | Field2: extra\nname: Grace | city: NYC")
        #expect(csv.pages == [DocumentPage(pageNumber: 1, content: csv.content)])

        let tsv = try #require(try await loader.load(data: Data("k\tv\na\tb, c".utf8), filename: "t.tsv", metadata: [:]).first)
        #expect(tsv.content == "k: a | v: b, c" && tsv.fileExtension == "tsv")

        let empty = try #require(try await loader.load(data: Data(" \n".utf8), filename: "empty.csv", metadata: [:]).first)
        #expect(empty.content == " \n" && empty.pages.isEmpty && empty.fileExtension == "csv")
        let headerOnly = try #require(try await loader.load(data: Data("a,b".utf8), filename: "h.csv", metadata: [:]).first)
        #expect(headerOnly.content.isEmpty && headerOnly.sectionHeadings == ["a", "b"])

        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("rows.csv")
        try Data("a\n1".utf8).write(to: file)
        let fromFile = try #require(try await loader.load(from: file).first)
        #expect(fromFile.content == "a: 1" && fromFile.sourceURL == file.absoluteString)
    }

    @Test("AppleNotesExportLoader strips markup and decodes basic entities")
    func appleNotes() async throws {
        let loader = AppleNotesExportLoader()
        #expect(loader.supportedExtensions == ["note", "notes", "eml", "msg"])
        let html = "<div><b>Buy</b>&nbsp;milk &amp; eggs</div>"
        let document = try #require(try await loader.load(data: Data(html.utf8), filename: "Shopping.NOTE", metadata: ["sourceURL": "file:///s.note"]).first)
        #expect(document.title == "Shopping" && document.fileExtension == "note" && document.mimeType == "text/plain")
        #expect(document.sourceURL == "file:///s.note")
        #expect(!document.content.contains("<") && !document.content.contains("&nbsp;") && !document.content.contains("&amp;"))
        #expect(document.content.split(whereSeparator: \.isWhitespace).joined(separator: " ") == "Buy milk & eggs")
        #expect(document.pages == [DocumentPage(pageNumber: 1, content: document.content)])

        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("mail.eml")
        try Data("<p>hello</p>".utf8).write(to: file)
        let fromFile = try #require(try await loader.load(from: file).first)
        #expect(fromFile.content == "hello" && fromFile.sourceURL == file.absoluteString && fromFile.fileExtension == "eml")
    }

    @Test("PDFDocumentLoader extracts per-page text from a real PDF and rejects non-PDF bytes")
    func pdf() async throws {
        let loader = PDFDocumentLoader()
        #expect(loader.supportedExtensions == ["pdf"])
        let data = RenderFixtures.pdf(pages: ["Quarterly revenue grew", "Appendix figures"])
        #expect(data.count > 100)
        let document = try #require(try await loader.load(data: data, filename: "report.pdf", metadata: ["sourceURL": "file:///report.pdf"]).first)
        #expect(document.title == "report" && document.mimeType == "application/pdf" && document.fileExtension == "pdf")
        #expect(document.sourceURL == "file:///report.pdf")
        #expect(document.metadata == ["pageCount": "2"])
        #expect(document.pages.map(\.pageNumber) == [1, 2])
        #expect(document.pages[0].content.contains("Quarterly revenue grew"))
        #expect(document.pages[1].content.contains("Appendix figures"))
        #expect(document.content.hasPrefix("--- Page 1 ---\n"))
        #expect(document.content.contains("--- Page 2 ---\nAppendix figures"))

        await #expect(throws: ArchonMemoryError.documentLoadFailed("Failed to decode PDF data for junk.pdf.")) {
            try await loader.load(data: Data("not a pdf".utf8), filename: "junk.pdf", metadata: [:])
        }
        await #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 8_388_608)) {
            try await loader.load(data: Data(count: 8_388_609), filename: "big.pdf", metadata: [:])
        }
        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("disk.pdf")
        try data.write(to: file)
        let fromFile = try #require(try await loader.load(from: file).first)
        #expect(fromFile.title == "disk" && fromFile.sourceURL == file.absoluteString && fromFile.pages.count == 2)
        let junk = directory.appendingPathComponent("junk.pdf")
        try Data("nope".utf8).write(to: junk)
        await #expect(throws: ArchonMemoryError.documentLoadFailed("Failed to open PDF at \(junk.path).")) {
            try await loader.load(from: junk)
        }
    }

    @Test("PDFDocumentLoader rejects documents above the page limit")
    func pdfPageLimit() async throws {
        let data = RenderFixtures.pdf(pages: Array(repeating: "p", count: DocumentInputLimits.maximumPDFPages + 1))
        try #require(data.count <= DocumentInputLimits.maxBytes)
        await #expect(throws: ArchonMemoryError.documentLoadFailed("PDF contains too many pages; the maximum is 1024.")) {
            try await PDFDocumentLoader().load(data: data, filename: "long.pdf", metadata: [:])
        }
    }

    @Test("AutoDocumentLoader dispatches by lowercased extension and falls back to plain text")
    func autoLoader() async throws {
        let auto = AutoDocumentLoader()
        #expect(auto.supportedExtensions.first == "pdf")
        #expect(Set(auto.supportedExtensions).isSuperset(of: ["pdf", "md", "swift", "csv", "note", "txt"]))
        func mime(_ filename: String, _ body: String = "# H\nbody") async throws -> String {
            try #require(try await auto.load(data: Data(body.utf8), filename: filename, metadata: [:]).first).mimeType
        }
        #expect(try await mime("a.MD") == "text/markdown")
        #expect(try await mime("a.swift") == "text/x-swift")
        #expect(try await mime("a.csv", "a\n1") == "text/csv")
        #expect(try await mime("a.json", "{}") == "application/json")
        #expect(try await mime("a.eml") == "text/plain")
        #expect(try await mime("a.unknownext") == "text/plain")
        #expect(try await mime("no-extension") == "text/plain")
        await #expect(throws: ArchonMemoryError.self) { try await auto.load(data: Data("x".utf8), filename: "x.pdf", metadata: [:]) }
        await #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 8_388_608)) {
            try await auto.load(data: Data(count: 8_388_609), filename: "x.txt", metadata: [:])
        }

        let restricted = AutoDocumentLoader(loaders: [CodeDocumentLoader()])
        #expect(restricted.supportedExtensions == CodeDocumentLoader().supportedExtensions)
        #expect(try #require(try await restricted.load(data: Data("# H".utf8), filename: "a.md", metadata: [:]).first).mimeType == "text/plain")
        #expect(AutoDocumentLoader(loaders: []).supportedExtensions.isEmpty)

        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let markdown = directory.appendingPathComponent("doc.md")
        try Data("# Disk\nbody".utf8).write(to: markdown)
        #expect(try #require(try await auto.load(from: markdown).first).title == "Disk")
        let unknown = directory.appendingPathComponent("doc.xyz")
        try Data("plain".utf8).write(to: unknown)
        #expect(try #require(try await auto.load(from: unknown).first).mimeType == "text/plain")
        await #expect(throws: ArchonMemoryError.self) { try await auto.load(from: directory.appendingPathComponent("missing.md")) }
        let anyLoader: any DocumentLoader = auto
        #expect(try await anyLoader.load(data: Data("x".utf8), filename: "x.txt", metadata: [:]).count == 1)
    }

    @Test("OCRDocumentProcessor enforces size and dimension limits before recognition")
    func ocrLimits() async throws {
        let processor = OCRDocumentProcessor()
        #expect(OCRDocumentProcessor.maximumImageDimension == 8_192)
        #expect(OCRDocumentProcessor.maximumImagePixels == 16_777_216)
        await #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 8_388_608)) {
            try await processor.extractText(from: Data(count: 8_388_609))
        }
        #expect(try await processor.extractText(from: Data()) == "Error: Unable to decode image buffer for OCR extraction.")
        #expect(try await processor.extractText(from: Data("not an image".utf8)) == "Error: Unable to decode image buffer for OCR extraction.")

        let tooWide = RenderFixtures.png(text: nil, width: 8_193, height: 1)
        try #require(!tooWide.isEmpty)
        await #expect(throws: ArchonMemoryError.documentLoadFailed("Image dimensions exceed the OCR safety limits of 8192 pixels per side and 16777216 total pixels.")) {
            try await processor.extractText(from: tooWide)
        }
        let tooManyPixels = RenderFixtures.png(text: nil, width: 8_192, height: 2_049)
        try #require(!tooManyPixels.isEmpty && tooManyPixels.count <= DocumentInputLimits.maxBytes)
        await #expect(throws: ArchonMemoryError.self) { try await processor.extractText(from: tooManyPixels) }

        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        await #expect(throws: ArchonMemoryError.self) { try await processor.extractText(from: directory.appendingPathComponent("missing.png")) }
        await #expect(throws: ArchonMemoryError.self) { try await processor.extractText(from: directory) }
        let junk = directory.appendingPathComponent("junk.png")
        try Data("junk".utf8).write(to: junk)
        #expect(try await processor.extractText(from: junk) == "Error: Unable to decode image buffer for OCR extraction.")
    }

    @Test("OCRDocumentProcessor recognises rendered text through the provider protocol")
    func ocrRecognition() async throws {
        let provider: any MultiModalIngestionProvider = OCRDocumentProcessor()
        let image = RenderFixtures.png(text: "ARCHON 2026", width: 900, height: 240)
        try #require(!image.isEmpty)
        let fromData = try await provider.extractText(from: image)
        #expect(fromData.uppercased().contains("ARCHON"))
        #expect(fromData.contains("2026"))

        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("text.png")
        try image.write(to: file)
        #expect(try await provider.extractText(from: file) == fromData)
        // A blank image decodes fine and yields no text.
        #expect(try await provider.extractText(from: RenderFixtures.png(text: nil, width: 200, height: 100)).isEmpty)
    }
}

@Suite("Verification: chunkers")
struct ChunkerVerificationTests {
    @Test("DocumentChunk stores provenance and offsets and round-trips")
    func documentChunk() throws {
        let chunk = DocumentChunk(id: "c1", documentTitle: "T", sourceURL: "u", text: "body", chunkIndex: 2, totalChunks: 4, pageNumber: 3, sectionHeading: "S", characterOffsetStart: 10, characterOffsetEnd: 14)
        #expect(chunk.id == "c1" && chunk.documentTitle == "T" && chunk.sourceURL == "u" && chunk.text == "body")
        #expect(chunk.chunkIndex == 2 && chunk.totalChunks == 4 && chunk.pageNumber == 3 && chunk.sectionHeading == "S")
        #expect(chunk.characterOffsetStart == 10 && chunk.characterOffsetEnd == 14)
        #expect(try F.roundTrip(chunk) == chunk)
        let defaults = DocumentChunk(documentTitle: "T", text: "x", chunkIndex: 0, totalChunks: 1)
        #expect(UUID(uuidString: defaults.id) != nil && defaults.sourceURL == nil && defaults.pageNumber == nil && defaults.sectionHeading == nil)
        #expect(defaults.characterOffsetStart == 0 && defaults.characterOffsetEnd == 0)
    }

    @Test("RecursiveCharacterChunker returns a short document as one fully attributed chunk")
    func recursiveShortDocument() {
        let chunker = RecursiveCharacterChunker()
        #expect(chunker.chunkSize == 800 && chunker.chunkOverlap == 150 && chunker.separators == ["\n\n", "\n", ". ", " ", ""])
        let document = LoadedDocument(title: "T", content: "short body", sourceURL: "file:///t", pages: [DocumentPage(pageNumber: 7, content: "short body")], sectionHeadings: ["Head"])
        let chunks = chunker.chunk(document: document)
        #expect(chunks.count == 1)
        #expect(chunks[0].text == "short body" && chunks[0].documentTitle == "T" && chunks[0].sourceURL == "file:///t")
        #expect(chunks[0].chunkIndex == 0 && chunks[0].totalChunks == 1 && chunks[0].pageNumber == 7 && chunks[0].sectionHeading == "Head")
        #expect(chunks[0].characterOffsetStart == 0 && chunks[0].characterOffsetEnd == 10)
        let empty = chunker.chunk(document: LoadedDocument(title: "E", content: ""))
        #expect(empty.count == 1 && empty[0].text.isEmpty)
        // Exactly chunkSize characters is still a single chunk.
        #expect(RecursiveCharacterChunker(chunkSize: 10, chunkOverlap: 0).chunk(document: LoadedDocument(title: "B", content: "0123456789")).count == 1)
    }

    @Test("RecursiveCharacterChunker splits prose on separators within the size bound and loses no words")
    func recursiveProse() {
        let words = (0..<400).map { "word\($0)" }
        let paragraphs = stride(from: 0, to: words.count, by: 40).map { words[$0..<min($0 + 40, words.count)].joined(separator: " ") }
        let content = paragraphs.joined(separator: "\n\n")
        let chunker = RecursiveCharacterChunker(chunkSize: 200, chunkOverlap: 30)
        let chunks = chunker.chunk(document: LoadedDocument(title: "Prose", content: content))
        #expect(chunks.count > 5)
        #expect(chunks.map(\.chunkIndex) == Array(0..<chunks.count))
        #expect(chunks.allSatisfy { $0.totalChunks == chunks.count && $0.documentTitle == "Prose" })
        // Overlap carries a tail into the next chunk, so the soft bound is size + overlap + separator.
        #expect(chunks.allSatisfy { $0.text.count <= 200 + 30 + 2 })
        #expect(chunks.allSatisfy { !$0.text.isEmpty })
        let seen = Set(chunks.flatMap { $0.text.components(separatedBy: .whitespacesAndNewlines) })
        #expect(seen.isSuperset(of: words), "every source word survives chunking")
        #expect(chunks.map(\.characterOffsetStart) == chunks.map(\.characterOffsetStart).sorted())
        #expect(zip(chunks, chunks.dropFirst()).allSatisfy { $0.characterOffsetEnd == $1.characterOffsetStart })
    }

    @Test("RecursiveCharacterChunker hard-splits unbroken text instead of emitting one oversized chunk")
    func recursiveUnbrokenText() {
        // Regression: text with no separator (CJK prose, base64, long identifiers) fell through the
        // empty-string separator and came back as a single chunk far above chunkSize.
        let content = String(repeating: "記憶", count: 500) // 1000 characters, no whitespace
        let chunker = RecursiveCharacterChunker(chunkSize: 100, chunkOverlap: 20)
        let chunks = chunker.chunk(document: LoadedDocument(title: "CJK", content: content))
        #expect(chunks.count >= 10)
        #expect(chunks.allSatisfy { $0.text.count <= 100 && !$0.text.isEmpty })
        #expect(chunks.first?.text == String(content.prefix(100)))
        #expect(chunks.last.map { content.hasSuffix($0.text) } == true)
        // Consecutive hard-split chunks overlap by exactly chunkOverlap characters.
        #expect(zip(chunks, chunks.dropFirst().dropLast()).allSatisfy { $0.text.suffix(20) == $1.text.prefix(20) })

        let noSeparators = RecursiveCharacterChunker(chunkSize: 50, chunkOverlap: 0, separators: [])
        let pieces = noSeparators.chunk(document: LoadedDocument(title: "Raw", content: String(repeating: "a b ", count: 50)))
        #expect(pieces.count == 4 && pieces.allSatisfy { $0.text.count == 50 })
    }

    @Test("RecursiveCharacterChunker splits an oversized segment that follows a short one")
    func recursiveOversizedSegmentAfterShortOne() {
        // Regression: an oversized paragraph was only sub-split when it was the first pending
        // piece; after a short paragraph it was appended whole.
        let long = (0..<200).map { "tok\($0)" }.joined(separator: " ")
        let content = "short intro\n\n" + long
        let chunks = RecursiveCharacterChunker(chunkSize: 120, chunkOverlap: 10).chunk(document: LoadedDocument(title: "Mixed", content: content))
        #expect(chunks.first?.text == "short intro")
        #expect(chunks.allSatisfy { $0.text.count <= 120 + 10 + 1 })
        let seen = Set(chunks.flatMap { $0.text.components(separatedBy: .whitespacesAndNewlines) })
        #expect(seen.isSuperset(of: (0..<200).map { "tok\($0)" }))
    }

    @Test("RecursiveCharacterChunker clamps nonsensical sizes instead of trapping or looping", arguments: [(0, 0), (-5, 10), (10, 10), (10, 500), (1, -3)])
    func recursiveInvalidSizes(chunkSize: Int, chunkOverlap: Int) {
        let chunker = RecursiveCharacterChunker(chunkSize: chunkSize, chunkOverlap: chunkOverlap)
        #expect(chunker.chunkSize >= 1)
        #expect((0..<chunker.chunkSize).contains(chunker.chunkOverlap))
        let content = String(repeating: "x", count: 40) + " " + String(repeating: "y", count: 40)
        let chunks = chunker.chunk(document: LoadedDocument(title: "Edge", content: content))
        #expect(!chunks.isEmpty && chunks.count <= 200)
        #expect(chunks.allSatisfy { $0.text.count <= chunker.chunkSize + chunker.chunkOverlap + 1 })
        #expect(chunks.map(\.text).joined().filter { $0 == "x" }.count >= 40)
        #expect(chunks.map(\.text).joined().filter { $0 == "y" }.count >= 40)
    }

    @Test("LayoutAwarePDFChunker keeps page provenance and splits long pages")
    func layoutAware() {
        let chunker = LayoutAwarePDFChunker()
        #expect(chunker.maxChunkSize == 1_000)
        let long = (0..<300).map { "w\($0)" }.joined(separator: " ")
        let document = LoadedDocument(title: "Report", content: "ignored", sourceURL: "file:///r.pdf", pages: [
            DocumentPage(pageNumber: 1, content: "cover"),
            DocumentPage(pageNumber: 2, content: long, sectionHeading: "Findings"),
            DocumentPage(pageNumber: 3, content: "")
        ])
        let chunks = LayoutAwarePDFChunker(maxChunkSize: 200).chunk(document: document)
        #expect(chunks.first?.text == "cover" && chunks.first?.pageNumber == 1 && chunks.first?.sectionHeading == "Page 1")
        let pageTwo = chunks.filter { $0.pageNumber == 2 }
        #expect(pageTwo.count > 1)
        #expect(pageTwo.allSatisfy { $0.sectionHeading == "Findings" && $0.text.count <= 200 + 100 + 1 })
        #expect(chunks.last?.pageNumber == 3 && chunks.last?.text.isEmpty == true && chunks.last?.sectionHeading == "Page 3")
        #expect(chunks.map(\.chunkIndex) == Array(0..<chunks.count))
        #expect(chunks.allSatisfy { $0.totalChunks == chunks.count && $0.sourceURL == "file:///r.pdf" && $0.documentTitle == "Report" })
        #expect(chunker.chunk(document: LoadedDocument(title: "No pages", content: "body")).isEmpty)
    }

    @Test("CodeSyntaxChunker keeps small files whole and splits large ones at declarations")
    func codeSyntax() {
        #expect(CodeSyntaxChunker().maxLinesPerChunk == 60)
        let small = LoadedDocument(title: "s.swift", content: "func a() {}\nfunc b() {}", sourceURL: "file:///s.swift", sectionHeadings: ["func a() {}"])
        let whole = CodeSyntaxChunker(maxLinesPerChunk: 5).chunk(document: small)
        #expect(whole.count == 1 && whole[0].text == small.content && whole[0].sectionHeading == "func a() {}" && whole[0].totalChunks == 1)

        let functions = (0..<6).map { "func f\($0)() {\n    let a = \($0)\n    print(a)\n}" }
        let content = functions.joined(separator: "\n")
        let chunks = CodeSyntaxChunker(maxLinesPerChunk: 8).chunk(document: LoadedDocument(title: "big.swift", content: content, sourceURL: "file:///big.swift"))
        #expect(chunks.count == 3)
        #expect(chunks.map(\.chunkIndex) == [0, 1, 2])
        #expect(chunks.allSatisfy { $0.totalChunks == 3 && $0.sourceURL == "file:///big.swift" })
        #expect(chunks.allSatisfy { $0.text.hasPrefix("func f") }, "chunks start on declaration boundaries")
        #expect(chunks.map(\.text).joined(separator: "\n") == content, "no line is lost or duplicated")
        // The heading is the most recent declaration seen inside the chunk (documented observation:
        // it is the chunk's last declaration, not its first).
        #expect(chunks.map(\.sectionHeading) == ["func f1() {", "func f3() {", "func f5() {"])
        let custom: any DocumentChunker = CodeSyntaxChunker(maxLinesPerChunk: 1)
        #expect(custom.chunk(document: LoadedDocument(title: "one", content: "let x = 1")).count == 1)
    }

    @Test("ContentChunker clamps configuration and trims a short text into one chunk")
    func contentChunkerConfig() {
        let defaults = ContentChunker()
        #expect(defaults.chunkSize == 500 && defaults.chunkOverlap == 100)
        #expect(ContentChunker(chunkSize: 0, chunkOverlap: 5).chunkSize == 1)
        #expect(ContentChunker(chunkSize: 0, chunkOverlap: 5).chunkOverlap == 0)
        #expect(ContentChunker(chunkSize: -9, chunkOverlap: -9).chunkOverlap == 0)
        #expect(ContentChunker(chunkSize: 10, chunkOverlap: 99).chunkOverlap == 9)
        #expect(defaults.chunk(text: "  hello world \n") == ["hello world"])
        #expect(defaults.chunk(text: "") == [""])
        #expect(ContentChunker(chunkSize: 5, chunkOverlap: 0).chunk(text: "12345") == ["12345"])
    }

    @Test("ContentChunker packs paragraphs, carries overlap and hard-splits a long paragraph")
    func contentChunkerSplitting() {
        let chunker = ContentChunker(chunkSize: 50, chunkOverlap: 10)
        let paragraphs = (0..<6).map { "paragraph number \($0) text" }
        let chunks = chunker.chunk(text: paragraphs.joined(separator: "\n\n"))
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= 50 + 10 + 2 && !$0.isEmpty })
        for paragraph in paragraphs { #expect(chunks.contains { $0.contains(paragraph) }) }

        let unbroken = String((0..<230).map { Character(UnicodeScalar(UInt8(97 + $0 % 26))) })
        let hard = chunker.chunk(text: unbroken)
        #expect(hard.allSatisfy { $0.count <= 50 })
        #expect(hard.first == String(unbroken.prefix(50)))
        #expect(zip(hard, hard.dropFirst()).allSatisfy { $0.suffix(10) == $1.prefix(10) })
        #expect(hard.last.map { unbroken.hasSuffix($0) } == true)
        let single = ContentChunker(chunkSize: 1, chunkOverlap: 0).chunk(text: "abc")
        #expect(single == ["a", "b", "c"])
    }

    @Test("ContentChunker splits a long paragraph that follows a short one")
    func contentChunkerOversizedParagraphAfterShortOne() {
        // Regression: a paragraph longer than chunkSize was only hard-split when no chunk was
        // pending; after a short paragraph it was appended whole, far above chunkSize.
        let long = String(repeating: "z", count: 400)
        let chunks = ContentChunker(chunkSize: 50, chunkOverlap: 10).chunk(text: "short intro\n\n" + long)
        #expect(chunks.first == "short intro")
        #expect(chunks.allSatisfy { $0.count <= 50 })
        #expect(chunks.dropFirst().map(\.count).reduce(0, +) >= 400)
    }

    @Test("extractTags returns the five most frequent non-stop-words of four or more letters")
    func extractTags() {
        let chunker = ContentChunker()
        let text = "Swift swift SWIFT actor actor memory. This that with from have more will your they were been a an the cat"
        let tags = chunker.extractTags(text: text)
        #expect(tags.prefix(2) == ["swift", "actor"])
        #expect(tags == ["swift", "actor", "memory"])
        #expect(chunker.extractTags(text: "").isEmpty)
        #expect(chunker.extractTags(text: "a an the cat dog").isEmpty)
        let many = "alpha alpha alpha alpha alpha alpha beta beta beta beta beta gamma gamma gamma gamma delta delta delta epsilon epsilon zeta"
        #expect(chunker.extractTags(text: many) == ["alpha", "beta", "gamma", "delta", "epsilon"])
    }
}

@Suite("Verification: citations and the knowledge-base index")
struct KnowledgeBaseVerificationTests {
    private func chunk(_ id: String, _ text: String, title: String = "Doc", url: String? = nil, page: Int? = nil, section: String? = nil) -> DocumentChunk {
        DocumentChunk(id: id, documentTitle: title, sourceURL: url, text: text, chunkIndex: 0, totalChunks: 1, pageNumber: page, sectionHeading: section)
    }

    @Test("Citation formats every optional component and has a composite identity")
    func citation() throws {
        let full = Citation(citationIndex: 2, chunkId: "c9", documentTitle: "Guide", sourceURL: "https://x.example", pageNumber: 4, sectionHeading: "Setup", confidenceScore: 0.5, snippet: "snip")
        #expect(full.id == "c9-2")
        #expect(full.citationIndex == 2 && full.chunkId == "c9" && full.documentTitle == "Guide" && full.sourceURL == "https://x.example")
        #expect(full.pageNumber == 4 && full.sectionHeading == "Setup" && full.confidenceScore == 0.5 && full.snippet == "snip")
        #expect(full.formattedReference() == "[2] \"Guide\" - Setup, Page 4 (https://x.example)")
        let bare = Citation(citationIndex: 1, chunkId: "c", documentTitle: "Bare", snippet: "")
        #expect(bare.confidenceScore == 1.0 && bare.sourceURL == nil && bare.pageNumber == nil && bare.sectionHeading == nil)
        #expect(bare.formattedReference() == "[1] \"Bare\"")
        #expect(try F.roundTrip(full) == full)
    }

    @Test("ProvenanceRecord and RAGContext store their fields and render a bibliography")
    func provenanceAndContext() throws {
        let citation = Citation(citationIndex: 1, chunkId: "c", documentTitle: "Guide", snippet: "s")
        let record = ProvenanceRecord(id: "p1", query: "q", generatedAnswer: "a", citations: [citation], timestamp: F.epoch, userId: "u")
        #expect(record.id == "p1" && record.query == "q" && record.generatedAnswer == "a" && record.citations == [citation])
        #expect(record.timestamp == F.epoch && record.userId == "u")
        #expect(try F.roundTrip(record) == record)
        let defaults = ProvenanceRecord(query: "q", citations: [])
        #expect(UUID(uuidString: defaults.id) != nil && defaults.generatedAnswer == nil && defaults.userId == nil)

        let context = RAGContext(contextPrompt: "prompt", citations: [citation, Citation(citationIndex: 2, chunkId: "d", documentTitle: "Other", pageNumber: 3, snippet: "t")], totalChunks: 2)
        #expect(context.contextPrompt == "prompt" && context.citations.count == 2 && context.totalChunks == 2)
        #expect(context.bibliography() == "[1] \"Guide\"\n[2] \"Other\", Page 3")
        #expect(RAGContext(contextPrompt: "", citations: [], totalChunks: 0).bibliography() == "No citations.")
        #expect(try F.roundTrip(context) == context)
    }

    @Test("RAGContextBuilder numbers sources, defaults missing scores and truncates snippets")
    func contextBuilder() {
        _ = RAGContextBuilder()
        let empty = RAGContextBuilder.build(chunks: [])
        #expect(empty == RAGContext(contextPrompt: "No relevant documents found.", citations: [], totalChunks: 0))

        let longText = String(repeating: "a", count: 250)
        let context = RAGContextBuilder.build(
            chunks: [chunk("c1", "first body", title: "One", url: "https://one", page: 2, section: "Intro"), chunk("c2", longText, title: "Two")],
            scores: [0.9]
        )
        #expect(context.totalChunks == 2)
        #expect(context.citations.map(\.citationIndex) == [1, 2])
        #expect(context.citations.map(\.chunkId) == ["c1", "c2"])
        #expect(context.citations[0].confidenceScore == 0.9 && context.citations[1].confidenceScore == 1.0)
        #expect(context.citations[0].sourceURL == "https://one" && context.citations[0].pageNumber == 2 && context.citations[0].sectionHeading == "Intro")
        #expect(context.citations[0].snippet == "first body")
        #expect(context.citations[1].snippet.count == 200)
        #expect(context.contextPrompt == """
        === RELEVANT PERSONAL DOCUMENTS & KNOWLEDGE BASE ===
        Source [1]: One - Intro (Page 2)
        first body

        ---

        Source [2]: Two
        \(longText)
        === END OF DOCUMENTS ===
        When answering, attribute your facts using citation numbers like [1], [2].
        """)
    }

    @Test("DocumentFilter and RetrievalResult store their fields")
    func filterAndResult() throws {
        let filter = DocumentFilter(userId: "u", tags: ["a", "b"], mimeType: "text/plain", sourceURLPrefix: "file://")
        #expect(filter.userId == "u" && filter.tags == ["a", "b"] && filter.mimeType == "text/plain" && filter.sourceURLPrefix == "file://")
        #expect(try F.roundTrip(filter) == filter)
        let defaults = DocumentFilter()
        #expect(defaults.userId == nil && defaults.tags.isEmpty && defaults.mimeType == nil && defaults.sourceURLPrefix == nil)

        let source = chunk("c1", String(repeating: "b", count: 300), title: "T", url: "https://t", page: 5, section: "S")
        let result = RetrievalResult(chunk: source, score: 0.42, citationIndex: 3)
        #expect(result.id == "c1" && result.chunk == source && result.score == 0.42)
        #expect(result.citation.citationIndex == 3 && result.citation.chunkId == "c1" && result.citation.documentTitle == "T")
        #expect(result.citation.sourceURL == "https://t" && result.citation.pageNumber == 5 && result.citation.sectionHeading == "S")
        #expect(result.citation.confidenceScore == 0.42 && result.citation.snippet.count == 200)
        #expect(RetrievalResult(chunk: source, score: 1).citation.citationIndex == 1)
    }

    @Test("KnowledgeBaseIndex indexes, ranks by relevance, filters and validates")
    func knowledgeBase() async throws {
        let index = KnowledgeBaseIndex(chunker: RecursiveCharacterChunker(chunkSize: 2_000, chunkOverlap: 0), embeddingProvider: KeywordEmbeddingProvider(vectorDimension: 256))
        #expect(await index.count() == 0)
        #expect(try await index.retrieve(query: "anything").isEmpty)

        let garden = try await index.index(document: LoadedDocument(title: "Gardening", content: "tomato plants need sunlight and water", sourceURL: "file:///docs/garden.md", mimeType: "text/markdown"), tags: ["hobby"], userId: "u")
        let finance = try await index.index(document: LoadedDocument(title: "Finance", content: "index funds compound over decades", sourceURL: "https://bank.example/funds", mimeType: "text/plain"), tags: ["money"], userId: "u")
        let foreign = try await index.index(document: LoadedDocument(title: "Other garden", content: "tomato sunlight", sourceURL: nil, mimeType: "text/plain"), tags: ["hobby"], userId: "v")
        #expect(garden.count == 1 && finance.count == 1 && foreign.count == 1)
        #expect(await index.count() == 3)

        let hits = try await index.retrieve(query: "tomato sunlight", limit: 5, filter: DocumentFilter(userId: "u"))
        #expect(hits.first?.chunk.id == garden[0].id)
        #expect(hits.map(\.citation.citationIndex) == Array(1...hits.count))
        #expect(hits.map(\.score) == hits.map(\.score).sorted(by: >))
        #expect(hits.first?.citation.confidenceScore == hits.first?.score)
        #expect(Set(hits.map(\.chunk.id)) == [garden[0].id, finance[0].id])

        func ids(_ filter: DocumentFilter?) async throws -> Set<String> {
            Set(try await index.retrieve(query: "tomato", limit: 10, filter: filter).map(\.chunk.id))
        }
        #expect(try await ids(nil) == [garden[0].id, finance[0].id, foreign[0].id])
        #expect(try await ids(DocumentFilter(userId: "v")) == [foreign[0].id])
        #expect(try await ids(DocumentFilter(tags: ["money", "unknown"])) == [finance[0].id])
        #expect(try await ids(DocumentFilter(tags: ["nope"])).isEmpty)
        #expect(try await ids(DocumentFilter(mimeType: "text/markdown")) == [garden[0].id])
        #expect(try await ids(DocumentFilter(sourceURLPrefix: "https://")) == [finance[0].id])
        #expect(try await ids(DocumentFilter(userId: "u", tags: ["hobby"], mimeType: "text/markdown", sourceURLPrefix: "file:///docs/")) == [garden[0].id])

        #expect(try await index.retrieve(query: "tomato", limit: 1).count == 1)
        #expect(try await index.retrieve(query: "tomato", limit: 0).isEmpty)
        #expect(try await index.retrieve(query: "tomato", limit: 500).count == 3)
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.invalidSearchRequest("knowledge-base limit must be between 0 and 500")) {
                try await index.retrieve(query: "tomato", limit: limit)
            }
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("knowledge-base query is too large")) {
            try await index.retrieve(query: String(repeating: "q", count: 8_388_609))
        }
        await index.reset()
        #expect(await index.count() == 0)
        #expect(try await index.retrieve(query: "tomato").isEmpty)
    }

    @Test("KnowledgeBaseIndex rebuilds from persisted documents and skips tombstones")
    func persistedIndex() async throws {
        let embedding = KeywordEmbeddingProvider(vectorDimension: 256)
        let index = KnowledgeBaseIndex(embeddingProvider: embedding)
        let id = UUID()
        let live = DocumentItem(
            id: id, title: "Guide", url: "file:///guide.md", content: "install the toolchain", chunkIndex: 1, totalChunks: 3,
            vector: try await embedding.embed(text: "Guide\ninstall the toolchain"), tags: ["docs"], userId: "u",
            metadata: ["_archon.pageNumber": "4", "_archon.sectionHeading": "Setup", "_archon.mimeType": "text/markdown"]
        )
        let deleted = DocumentItem(title: "Gone", content: "install", vector: [1], isDeleted: true)
        await index.indexPersisted(documents: [live, deleted])
        #expect(await index.count() == 1)
        let hit = try #require(try await index.retrieve(query: "install toolchain", filter: DocumentFilter(userId: "u", tags: ["docs"], mimeType: "text/markdown")).first)
        #expect(hit.chunk.id == id.uuidString && hit.chunk.documentTitle == "Guide" && hit.chunk.sourceURL == "file:///guide.md")
        #expect(hit.chunk.chunkIndex == 1 && hit.chunk.totalChunks == 3 && hit.chunk.pageNumber == 4 && hit.chunk.sectionHeading == "Setup")
        #expect(hit.chunk.characterOffsetStart == 0 && hit.chunk.characterOffsetEnd == live.content.count)

        // indexPersisted is additive and idempotent per id; rebuildPersisted replaces.
        let extra = DocumentItem(title: "Extra", content: "other", vector: try await embedding.embed(text: "other"))
        await index.indexPersisted(documents: [live, extra])
        #expect(await index.count() == 2)
        await index.rebuildPersisted(documents: [extra])
        #expect(await index.count() == 1)
        #expect(try await index.retrieve(query: "install toolchain", filter: DocumentFilter(userId: "u")).isEmpty)
        await index.rebuildPersisted(documents: [])
        #expect(await index.count() == 0)
    }

    @Test("RAGRetriever builds cited context and a custom chunker drives indexing; embedding failures propagate")
    func retriever() async throws {
        let index = KnowledgeBaseIndex(chunker: CodeSyntaxChunker(maxLinesPerChunk: 2), embeddingProvider: KeywordEmbeddingProvider(vectorDimension: 256))
        let retriever = RAGRetriever(index: index)
        #expect(retriever.index === index)
        #expect(try await retriever.retrieveContext(query: "anything") == RAGContext(contextPrompt: "No relevant documents found.", citations: [], totalChunks: 0))

        let source = "func alpha() {\n    tomato()\n}\nfunc beta() {\n    cucumber()\n}"
        let chunks = try await index.index(document: LoadedDocument(title: "veg.swift", content: source, sourceURL: "file:///veg.swift"))
        #expect(chunks.count == 2, "the injected chunker, not the default, decides the split")
        let context = try await retriever.retrieveContext(query: "cucumber", limit: 1, filter: DocumentFilter(sourceURLPrefix: "file:///"))
        #expect(context.totalChunks == 1)
        #expect(context.citations.first?.chunkId == chunks[1].id)
        #expect(context.contextPrompt.contains("Source [1]: veg.swift - func beta() {"))
        #expect(context.contextPrompt.contains("cucumber()"))
        #expect(!context.contextPrompt.contains("tomato()"))
        await #expect(throws: ArchonMemoryError.self) { try await retriever.retrieveContext(query: "x", limit: 501) }

        let failing = KnowledgeBaseIndex(embeddingProvider: FailingEmbeddingProvider())
        await #expect(throws: VerificationProviderError.self) {
            try await failing.index(document: LoadedDocument(title: "T", content: "C"))
        }
        #expect(await failing.count() == 0)
    }
}
