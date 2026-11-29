import Foundation
import Testing

@testable import ArchonAgent

/// External I/O mock shared by the gap-closure suites: the vendor HTTP
/// endpoints. Requests are captured and answered with canned payloads; the
/// provider adapters under test run unmodified.
///
/// Default replies are an OpenAI Chat Completions body, or an SSE stream when
/// the request asks for `text/event-stream`. A test can register a reply for a
/// unique host to script other wire formats and HTTP failures.
final class GCHTTPStub: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var body: String
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var captured: [URLRequest] = []
    nonisolated(unsafe) private static var replies: [String: Reply] = [:]

    static func register(host: String, status: Int = 200, body: String) {
        lock.withLock { replies[host] = Reply(status: status, body: body) }
    }

    /// Captured requests whose credentials carry `token` (keeps parallel tests isolated).
    static func requests(token: String) -> [URLRequest] {
        lock.withLock {
            captured.filter { ($0.allHTTPHeaderFields ?? [:]).values.contains { $0.contains(token) } }
        }
    }

    static func requests(host: String) -> [URLRequest] {
        lock.withLock { captured.filter { $0.url?.host == host } }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GCHTTPStub.self]
        return URLSession(configuration: configuration)
    }

    /// Decodes the JSON request body, whether URLSession kept it as data or converted it to a stream.
    static func jsonBody(_ request: URLRequest) -> [String: Any]? {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 65_536)
            var collected = Data()
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                collected.append(buffer, count: read)
            }
            data = collected
        }
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let scripted = Self.lock.withLock { () -> Reply? in
            Self.captured.append(request)
            return request.url?.host.flatMap { Self.replies[$0] }
        }
        let isStream = request.value(forHTTPHeaderField: "Accept") == "text/event-stream"
        let reply: Reply
        if let scripted {
            reply = scripted
        } else if isStream {
            reply = Reply(body: "data: {\"choices\":[{\"delta\":{\"content\":\"str\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"eam\"}}]}\n\ndata: [DONE]\n\n")
        } else {
            reply = Reply(body: #"{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}],"usage":{"prompt_tokens":3,"completion_tokens":4,"total_tokens":7}}"#)
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": isStream ? "text/event-stream" : "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Collects a provider stream into its concatenated text and the number of finish chunks.
func gcCollect(_ stream: AsyncThrowingStream<ModelResponseChunk, Error>) async throws -> (text: String, finishes: Int, toolChunks: [ToolCallChunk]) {
    var text = ""
    var finishes = 0
    var toolChunks: [ToolCallChunk] = []
    for try await chunk in stream {
        text += chunk.deltaText ?? ""
        if chunk.isFinished { finishes += 1 }
        toolChunks += chunk.toolCallChunks ?? []
    }
    return (text, finishes, toolChunks)
}

/// A unique reserved-TLD host so scripted replies never collide across parallel tests.
func gcHost(_ label: String) -> String {
    "\(label)-\(UUID().uuidString.lowercased()).gap.invalid"
}
