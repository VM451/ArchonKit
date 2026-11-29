import Foundation
@testable import ArchonSearch

/// Host-keyed URLProtocol stub used only to replace external network I/O.
/// Handlers are registered per host so parallel suites never share state.
final class VerificationURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, [String: String], Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    nonisolated(unsafe) private static var recorded: [String: [URLRequest]] = [:]

    static func register(host: String, handler: @escaping Handler) {
        lock.lock(); defer { lock.unlock() }
        handlers[host.lowercased()] = handler
        recorded[host.lowercased()] = []
    }

    static func requests(host: String) -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded[host.lowercased()] ?? []
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VerificationURLProtocol.self]
        return URLSession(configuration: config)
    }

    /// URLSession moves `httpBody` into a stream before a URLProtocol sees it.
    static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let host = request.url?.host?.lowercased() ?? ""
        Self.lock.lock()
        let handler = Self.handlers[host]
        Self.recorded[host, default: []].append(request)
        Self.lock.unlock()
        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        do {
            let (status, headers, data) = try handler(request)
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
                throw URLError(.badServerResponse)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

/// Deterministic in-memory `SearchEngine` used as an external-backend stand-in.
actor VerificationStubEngine: SearchEngine {
    private let results: [SearchResult]
    private let error: (any Error)?
    private let healthy: Bool
    private(set) var calls: [(query: String, categories: [String]?, page: Int)] = []

    init(results: [SearchResult] = [], error: (any Error)? = nil, healthy: Bool = true) {
        self.results = results
        self.error = error
        self.healthy = healthy
    }

    func search(_ query: String, categories: [String]?, page: Int) async throws -> [SearchResult] {
        calls.append((query, categories, page))
        if let error { throw error }
        return results
    }

    func checkHealth() async -> Bool { healthy }
}

func verificationResult(_ path: String, title: String = "Title", snippet: String = "snippet", host: String = "example.com") -> SearchResult {
    SearchResult(title: title, url: URL(string: "https://\(host)/\(path)")!, snippet: snippet)
}

func verificationTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("archon-search-verification-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// `ArchonSearch.Tool`, named unambiguously for files that also import FoundationModels
/// (the module name is shadowed by the `ArchonSearch` class, so it cannot be qualified).
typealias VerificationSearchTool = Tool
