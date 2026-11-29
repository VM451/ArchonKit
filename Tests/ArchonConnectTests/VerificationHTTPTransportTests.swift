import Testing
import Foundation
import ArchonCore
import ArchonConnect

/// One scripted HTTP reply served by `VerificationStubURLProtocol`.
private struct ScriptedReply: Sendable {
    var body: Data
    var status: Int
    var contentType: String
    var headers: [String: String]
    var delay: TimeInterval

    init(
        _ body: String,
        status: Int = 200,
        contentType: String = "application/json",
        headers: [String: String] = [:],
        delay: TimeInterval = 0
    ) {
        self.body = Data(body.utf8)
        self.status = status
        self.contentType = contentType
        self.headers = headers
        self.delay = delay
    }

    init(data: Data, contentType: String = "application/json") {
        self.body = data
        self.status = 200
        self.contentType = contentType
        self.headers = [:]
        self.delay = 0
    }

    static let accepted = ScriptedReply("", status: 202)
}

private struct RecordedRequest: Sendable {
    var method: String?
    var headers: [String: String]
    var body: Data
}

/// URLProtocol stub for the external HTTP boundary only. Transports under
/// test run their real encoding, decoding, limits, and error mapping.
private final class VerificationStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String: [ScriptedReply]] = [:]
    nonisolated(unsafe) private static var recorded: [String: [RecordedRequest]] = [:]

    static func key(_ url: URL?) -> String {
        guard let url else { return "" }
        return "\(url.scheme ?? "")://\(url.host ?? "")\(url.path)"
    }

    static func script(_ items: [ScriptedReply], for endpoint: URL) {
        lock.lock()
        replies[key(endpoint)] = items
        recorded[key(endpoint)] = []
        lock.unlock()
    }

    static func requests(for endpoint: URL) -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded[key(endpoint)] ?? []
    }

    static func reset(_ endpoint: URL) {
        lock.lock()
        replies[key(endpoint)] = nil
        recorded[key(endpoint)] = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.body(of: request)
        let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let endpointKey = Self.key(request.url)
        Self.lock.lock()
        Self.recorded[endpointKey, default: []].append(RecordedRequest(
            method: root?["method"] as? String,
            headers: request.allHTTPHeaderFields ?? [:],
            body: body
        ))
        var queue = Self.replies[endpointKey] ?? []
        let reply = queue.isEmpty ? ScriptedReply.accepted : queue.removeFirst()
        Self.replies[endpointKey] = queue
        Self.lock.unlock()

        if reply.delay > 0 { Thread.sleep(forTimeInterval: reply.delay) }
        var payload = reply.body
        if let id = root?["id"], payload.count < 1_000_000 {
            let text = String(decoding: payload, as: UTF8.self)
                .replacingOccurrences(of: "__REQUEST_ID__", with: String(describing: id))
            payload = Data(text.utf8)
        }
        var headers = reply.headers
        headers["Content-Type"] = reply.contentType
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !payload.isEmpty { client?.urlProtocol(self, didLoad: payload) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private func freshEndpoint(_ label: String) -> URL {
    URL(string: "https://mcp.example.test/verify-\(label)-\(UUID().uuidString)")!
}

private func stubSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [VerificationStubURLProtocol.self]
    return URLSession(configuration: configuration)
}

private func stubConfiguration() -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [VerificationStubURLProtocol.self]
    return configuration
}

private let customInitialize = ScriptedReply(#"{"jsonrpc":"2.0","id":__REQUEST_ID__,"result":{"protocolVersion":"2025-06-18"}}"#)
private let officialInitialize = ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","result":{"protocolVersion":"2025-11-25","capabilities":{"tools":{},"resources":{},"prompts":{}},"serverInfo":{"name":"fixture","version":"1"}}}"#)

private func collect(_ stream: AsyncThrowingStream<MCPStreamEvent, Error>) async throws -> [MCPStreamEvent] {
    var events: [MCPStreamEvent] = []
    for try await event in stream { events.append(event) }
    return events
}

private func expectError<E: Error & Equatable>(
    _ expected: E,
    _ operation: () async throws -> Void
) async {
    do {
        try await operation()
        Issue.record("Expected \(expected).")
    } catch let error as E {
        #expect(error == expected)
    } catch {
        Issue.record("Expected \(expected), received \(error).")
    }
}

@Suite("ArchonConnect verification: MCPHTTPTransport", .serialized)
struct VerificationHTTPTransportTests {
    @Test("Initialize sends configured protocol, client info, headers, and echoes the session ID")
    func initializeWireContract() async throws {
        let endpoint = freshEndpoint("init")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            ScriptedReply(#"{"jsonrpc":"2.0","id":__REQUEST_ID__,"result":{}}"#, headers: ["Mcp-Session-Id": "session-42"]),
            .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":__REQUEST_ID__,"result":{"tools":[]}}"#)
        ], for: endpoint)
        let transport = MCPHTTPTransport(
            endpoint: endpoint,
            session: stubSession(),
            headers: ["Authorization": "Bearer resolved-by-host", "X-Trace": "t1"],
            protocolVersion: "2099-01-01",
            clientName: "VerifierClient",
            clientVersion: "9.9"
        )
        try await transport.connect()
        #expect(try await transport.listTools().isEmpty)

        let requests = VerificationStubURLProtocol.requests(for: endpoint)
        #expect(requests.map(\.method) == ["initialize", "notifications/initialized", "tools/list"])
        let initialize = try #require(try JSONSerialization.jsonObject(with: requests[0].body) as? [String: Any])
        let params = try #require(initialize["params"] as? [String: Any])
        #expect(params["protocolVersion"] as? String == "2099-01-01")
        let info = try #require(params["clientInfo"] as? [String: Any])
        #expect(info["name"] as? String == "VerifierClient")
        #expect(info["version"] as? String == "9.9")
        #expect(initialize["jsonrpc"] as? String == "2.0")
        #expect(initialize["id"] as? Int == 1)
        let notification = try #require(try JSONSerialization.jsonObject(with: requests[1].body) as? [String: Any])
        #expect(notification["id"] == nil)
        for request in requests {
            #expect(request.headers["Authorization"] == "Bearer resolved-by-host")
            #expect(request.headers["X-Trace"] == "t1")
            #expect(request.headers["Accept"] == "application/json, text/event-stream")
            #expect(request.headers["Content-Type"] == "application/json")
        }
        #expect(requests[0].headers["Mcp-Session-Id"] == nil)
        #expect(requests[1].headers["Mcp-Session-Id"] == "session-42")
        #expect(requests[2].headers["Mcp-Session-Id"] == "session-42")
        let list = try #require(try JSONSerialization.jsonObject(with: requests[2].body) as? [String: Any])
        #expect(list["id"] as? Int == 2)
    }

    @Test("Disconnect drops the session ID so reconnect starts a fresh session")
    func disconnectClearsSession() async throws {
        let endpoint = freshEndpoint("session")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            ScriptedReply(#"{"jsonrpc":"2.0","id":1,"result":{}}"#, headers: ["Mcp-Session-Id": "old"]),
            .accepted,
            customInitialize,
            .accepted
        ], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        await transport.disconnect()
        try await transport.connect()
        let requests = VerificationStubURLProtocol.requests(for: endpoint)
        #expect(requests.count == 4)
        #expect(requests[2].headers["Mcp-Session-Id"] == nil)
    }

    @Test("HTTP failure statuses fail connect with httpFailure and leave the transport disconnected")
    func httpFailureOnConnect() async throws {
        for status in [400, 401, 404, 500, 503] {
            let endpoint = freshEndpoint("status-\(status)")
            VerificationStubURLProtocol.script([ScriptedReply(#"{"error":"x"}"#, status: status)], for: endpoint)
            let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
            await expectError(MCPTransportError.httpFailure(status)) { try await transport.connect() }
            await expectError(MCPTransportError.notConnected) { _ = try await transport.listTools() }
            VerificationStubURLProtocol.reset(endpoint)
        }
    }

    @Test("JSON-RPC errors, missing results, empty bodies, and wrong shapes map to typed errors")
    func responseErrorMapping() async throws {
        let endpoint = freshEndpoint("errors")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            customInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":3,"error":{"code":-32602,"message":"bad params"}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":4}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":5,"result":{"tools":"nope"}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":6,"result":{"resources":{}}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":7,"result":{"contents":null}}"#),
            ScriptedReply("", status: 200),
            ScriptedReply("not json")
        ], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        await expectError(MCPTransportError.serverError(code: -32602, message: "bad params")) { _ = try await transport.listTools() }
        await expectError(MCPTransportError.invalidResponse) { _ = try await transport.listTools() }
        await expectError(MCPTransportError.invalidResponse) { _ = try await transport.listTools() }
        await expectError(MCPTransportError.invalidResponse) { _ = try await transport.listResources() }
        await expectError(MCPTransportError.invalidResponse) { _ = try await transport.readResource(uri: "file:///a") }
        await expectError(MCPTransportError.invalidResponse) { _ = try await transport.listTools() }
        do {
            _ = try await transport.listTools()
            Issue.record("Expected a decoding failure for a non-JSON body.")
        } catch {
            #expect(error is DecodingError)
        }
    }

    @Test("Tool, resource, and content collections accept 1000 items and reject 1001")
    func collectionBounds() async throws {
        func tools(_ count: Int) -> String {
            (0..<count).map { #"{"name":"t\#($0)"}"# }.joined(separator: ",")
        }
        func items(_ count: Int) -> String {
            (0..<count).map { #"{"type":"text","text":"\#($0)"}"# }.joined(separator: ",")
        }
        func resources(_ count: Int) -> String {
            (0..<count).map { #"{"uri":"file:///\#($0)"}"# }.joined(separator: ",")
        }
        let endpoint = freshEndpoint("bounds")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            customInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":3,"result":{"tools":[\#(tools(1_000))]}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":4,"result":{"tools":[\#(tools(1_001))]}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":5,"result":{"content":[\#(items(1_000))]}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":6,"result":{"content":[\#(items(1_001))]}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":7,"result":{"resources":[\#(resources(1_001))]}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":8,"result":{"contents":[\#(resources(1_001))]}}"#)
        ], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        await transport.setAuthorizedToolNames(["big"])
        #expect(try await transport.listTools().count == 1_000)
        await expectError(MCPTransportError.collectionTooLarge(maximumItems: 1_000)) { _ = try await transport.listTools() }
        #expect(try await transport.callTool(name: "big", arguments: [:]).content.count == 1_000)
        await expectError(MCPTransportError.collectionTooLarge(maximumItems: 1_000)) { _ = try await transport.callTool(name: "big", arguments: [:]) }
        await expectError(MCPTransportError.collectionTooLarge(maximumItems: 1_000)) { _ = try await transport.listResources() }
        await expectError(MCPTransportError.collectionTooLarge(maximumItems: 1_000)) { _ = try await transport.readResource(uri: "file:///a") }
    }

    @Test("A response of exactly 8 MiB is accepted")
    func exactResponseLimitAccepted() async throws {
        let limit = 8 * 1024 * 1024
        let prefix = #"{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"ok"}],"pad":""#
        let suffix = #""}}"#
        let padding = String(repeating: "a", count: limit - prefix.utf8.count - suffix.utf8.count)
        let body = Data((prefix + padding + suffix).utf8)
        #expect(body.count == limit)
        let endpoint = freshEndpoint("limit")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([customInitialize, .accepted, ScriptedReply(data: body)], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        await transport.setAuthorizedToolNames(["pad"])
        let result = try await transport.callTool(name: "pad", arguments: [:])
        #expect(result.content == [.object(["type": .string("text"), "text": .string("ok")])])
    }

    @Test("Tool calls send name and arguments and preserve isError and structuredContent")
    func toolCallWireContract() async throws {
        let endpoint = freshEndpoint("call")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            customInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":3,"result":{"content":[],"isError":true,"structuredContent":{"code":7}}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":4,"result":{"content":[],"isError":"yes"}}"#)
        ], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        await expectError(ArchonCoreError.invalidConfiguration("MCP tool echo has not been approved by the host.")) {
            _ = try await transport.callTool(name: "echo", arguments: [:])
        }
        await transport.setAuthorizedToolNames(["echo"])
        let result = try await transport.callTool(name: "echo", arguments: ["n": .number(2), "flag": .bool(true)])
        #expect(result.isError)
        #expect(result.structuredContent == .object(["code": .number(7)]))
        #expect(try await transport.callTool(name: "echo", arguments: [:]).isError == false)

        let call = try #require(VerificationStubURLProtocol.requests(for: endpoint).first { $0.method == "tools/call" })
        let params = try JSONDecoder().decode([String: JSONValue].self, from: call.body)["params"]
        #expect(params == .object(["name": .string("echo"), "arguments": .object(["n": .number(2), "flag": .bool(true)])]))
        #expect(VerificationStubURLProtocol.requests(for: endpoint).filter { $0.method == "tools/call" }.count == 2)
    }

    @Test("Custom transport reports prompts as unsupported and guards every call before connect")
    func unsupportedAndNotConnected() async throws {
        let endpoint = freshEndpoint("guards")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        await transport.setAuthorizedToolNames(["x"])
        await expectError(MCPTransportError.notConnected) { _ = try await transport.listTools() }
        await expectError(MCPTransportError.notConnected) { _ = try await transport.callTool(name: "x", arguments: [:]) }
        await expectError(MCPTransportError.notConnected) { _ = try await transport.listResources() }
        await expectError(MCPTransportError.notConnected) { _ = try await transport.readResource(uri: "file:///a") }
        await expectError(MCPTransportError.notConnected) { _ = try await collect(transport.streamTool(name: "x", arguments: [:])) }
        await expectError(MCPTransportError.unsupported("prompts/list")) { _ = try await transport.listPrompts() }
        await expectError(MCPTransportError.unsupported("prompts/get")) { _ = try await transport.getPrompt(name: "p", arguments: [:]) }
        #expect(VerificationStubURLProtocol.requests(for: endpoint).isEmpty)
    }

    @Test("SSE streams join multi-line data, skip [DONE], and flush a trailing event")
    func sseParsingEdgeCases() async throws {
        let endpoint = freshEndpoint("sse")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        let sse = """
        : comment line\r
        event: message\r
        data: {"jsonrpc":"2.0","method":"notifications/progress",\r
        data:  "params":{"progress":1}}\r
        \r
        data: [DONE]\r
        \r
        data: {"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"done"}]}}
        """
        VerificationStubURLProtocol.script([
            customInitialize, .accepted,
            ScriptedReply(sse, contentType: "Text/Event-Stream; charset=utf-8")
        ], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        await transport.setAuthorizedToolNames(["s"])
        let events = try await collect(transport.streamTool(name: "s", arguments: [:]))
        #expect(events == [
            .notification(method: "notifications/progress", params: .object(["progress": .number(1)])),
            .result(MCPToolResult(content: [.object(["type": .string("text"), "text": .string("done")])]))
        ])
    }

    @Test("SSE error events, oversized lines, and HTTP failures terminate the stream with typed errors")
    func sseFailures() async throws {
        let endpoint = freshEndpoint("sse-fail")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        let oversizedLine = "data: " + String(repeating: "x", count: 64 * 1024) + "\n\n"
        VerificationStubURLProtocol.script([
            customInitialize, .accepted,
            ScriptedReply("data: {\"jsonrpc\":\"2.0\",\"id\":3,\"error\":{\"code\":-32000,\"message\":\"tool crashed\"}}\n\n", contentType: "text/event-stream"),
            ScriptedReply(oversizedLine, contentType: "text/event-stream"),
            ScriptedReply("", status: 502),
            ScriptedReply(#"{"jsonrpc":"2.0","id":6,"result":{"nocontent":true}}"#)
        ], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        await transport.setAuthorizedToolNames(["s"])
        await expectError(MCPTransportError.serverError(code: -32000, message: "tool crashed")) {
            _ = try await collect(transport.streamTool(name: "s", arguments: [:]))
        }
        await expectError(MCPTransportError.responseTooLarge(maximumBytes: 64 * 1024)) {
            _ = try await collect(transport.streamTool(name: "s", arguments: [:]))
        }
        await expectError(MCPTransportError.httpFailure(502)) {
            _ = try await collect(transport.streamTool(name: "s", arguments: [:]))
        }
        await expectError(MCPTransportError.invalidResponse) {
            _ = try await collect(transport.streamTool(name: "s", arguments: [:]))
        }
        await expectError(ArchonCoreError.invalidConfiguration("MCP tool other has not been approved by the host.")) {
            _ = try await collect(transport.streamTool(name: "other", arguments: [:]))
        }
    }

    @Test("Non-streaming requests decode the last SSE data payload")
    func requestPathAcceptsSSE() async throws {
        let endpoint = freshEndpoint("sse-request")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            customInitialize, .accepted,
            ScriptedReply("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"tools\":[{\"name\":\"sse_tool\"}]}}\n\ndata: [DONE]\n\n", contentType: "text/event-stream")
        ], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        try await transport.connect()
        let tools = try await transport.listTools()
        #expect(tools.map(\.name) == ["sse_tool"])
        #expect(tools.first?.trust == .remoteUnverified)
    }

    @Test("A nil or non-positive request timeout disables the timeout race")
    func timeoutDisabled() async throws {
        for timeout in [nil, 0, -3] as [TimeInterval?] {
            let endpoint = freshEndpoint("no-timeout")
            VerificationStubURLProtocol.script([
                ScriptedReply(#"{"jsonrpc":"2.0","id":1,"result":{}}"#, delay: 0.05),
                .accepted
            ], for: endpoint)
            let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession(), requestTimeout: timeout)
            await #expect(throws: Never.self) {
                try await transport.connect()
            }
            VerificationStubURLProtocol.reset(endpoint)
        }
    }

    @Test("ZeroCloud mode blocks every custom transport request before it is opened")
    func zeroCloudBlocksCustomTransport() async throws {
        let endpoint = freshEndpoint("zerocloud")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([customInitialize, .accepted], for: endpoint)
        let transport = MCPHTTPTransport(endpoint: endpoint, session: stubSession())
        await ArchonNetworkSecurity.withZeroCloud {
            await expectError(ArchonNetworkPolicyError.zeroCloudViolation(provider: "MCP HTTP transport")) {
                try await transport.connect()
            }
        }
        #expect(VerificationStubURLProtocol.requests(for: endpoint).isEmpty)

        try await transport.connect()
        await transport.setAuthorizedToolNames(["s"])
        await ArchonNetworkSecurity.withZeroCloud {
            await expectError(ArchonNetworkPolicyError.zeroCloudViolation(provider: "MCP HTTP stream")) {
                _ = try await collect(transport.streamTool(name: "s", arguments: [:]))
            }
        }
        #expect(VerificationStubURLProtocol.requests(for: endpoint).count == 2)
    }

    @Test("MCPClient end-to-end over the custom transport audits a real wire flow")
    func clientOverCustomTransport() async throws {
        let endpoint = freshEndpoint("client")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            customInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":3,"result":{"tools":[{"name":"read","inputSchema":{"type":"object","required":["path"]}}]}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":4,"error":{"code":-32601,"message":"Method not found"}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":5,"result":{"content":[{"type":"text","text":"file"}]}}"#)
        ], for: endpoint)
        let client = MCPClient(
            transport: MCPHTTPTransport(endpoint: endpoint, session: stubSession()),
            permissionPolicy: HostTrustingReadPolicy()
        )
        try await client.connect()
        #expect(await client.resources().isEmpty)
        await expectError(MCPTransportError.invalidArguments("read is missing required field string(\"path\").")) {
            _ = try await client.callTool(name: "read")
        }
        #expect(try await client.callTool(name: "read", arguments: ["path": .string("a")]).content.count == 1)
        #expect(VerificationStubURLProtocol.requests(for: endpoint).compactMap(\.method) == [
            "initialize", "notifications/initialized", "tools/list", "resources/list", "tools/call"
        ])
    }
}

private struct HostTrustingReadPolicy: MCPPermissionPolicy, Sendable {
    func allows(_ risk: MCPRisk, tool: MCPTool) async -> Bool { risk == .read }
}

@Suite("ArchonConnect verification: OfficialMCPTransport", .serialized)
struct VerificationOfficialTransportTests {
    private func transport(_ endpoint: URL, headers: [String: String] = [:]) -> OfficialMCPTransport {
        OfficialMCPTransport(
            endpoint: endpoint,
            configuration: stubConfiguration(),
            headers: headers,
            streaming: false,
            requestTimeout: 2,
            clientName: "VerifierSDK",
            clientVersion: "3.1"
        )
    }

    @Test("Notification allowlist is exactly the six documented methods")
    func notificationAllowlist() {
        #expect(OfficialMCPTransport.forwardedNotificationMethods == [
            "notifications/progress",
            "notifications/tools/list_changed",
            "notifications/resources/list_changed",
            "notifications/prompts/list_changed",
            "notifications/resources/updated",
            "notifications/message"
        ])
    }

    @Test("Official adapter applies host headers and client info on every request")
    func headersAndClientInfo() async throws {
        let endpoint = freshEndpoint("official-headers")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            officialInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","result":{"tools":[]}}"#)
        ], for: endpoint)
        let transport = transport(endpoint, headers: ["X-Host-Policy": "strict"])
        #expect(await transport.endpoint == endpoint)
        try await transport.connect()
        #expect(try await transport.listTools().isEmpty)
        await transport.disconnect()
        let requests = VerificationStubURLProtocol.requests(for: endpoint)
        #expect(requests.compactMap(\.method).prefix(3) == ["initialize", "notifications/initialized", "tools/list"])
        #expect(requests.allSatisfy { $0.headers["X-Host-Policy"] == "strict" })
        let initialize = try #require(try JSONSerialization.jsonObject(with: requests[0].body) as? [String: Any])
        let info = try #require((initialize["params"] as? [String: Any])?["clientInfo"] as? [String: Any])
        #expect(info["name"] as? String == "VerifierSDK")
        #expect(info["version"] as? String == "3.1")
    }

    @Test("Tool annotations map to ArchonKit risk and remain remote-unverified")
    func annotationRiskMapping() async throws {
        let endpoint = freshEndpoint("official-risk")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        let tools = #"""
        [{"name":"r","inputSchema":{"type":"object"},"annotations":{"readOnlyHint":true,"destructiveHint":true}},
         {"name":"d","inputSchema":{"type":"object"},"annotations":{"destructiveHint":true,"openWorldHint":true}},
         {"name":"e","inputSchema":{"type":"object"},"annotations":{"openWorldHint":true}},
         {"name":"m","title":"Modify","description":"desc","inputSchema":{"type":"object","properties":{"a":{"type":"string"}}},"outputSchema":{"type":"object"}}]
        """#
        VerificationStubURLProtocol.script([
            officialInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","result":{"tools":\#(tools)}}"#)
        ], for: endpoint)
        let transport = transport(endpoint)
        try await transport.connect()
        let mapped = try await transport.listTools()
        await transport.disconnect()
        #expect(mapped.map(\.name) == ["r", "d", "e", "m"])
        #expect(mapped.map(\.risk) == [.read, .destructive, .external, .modify])
        #expect(mapped.allSatisfy { $0.trust == .remoteUnverified && $0.id == $0.name })
        let modify = try #require(mapped.last)
        #expect(modify.title == "Modify")
        #expect(modify.description == "desc")
        #expect(modify.inputSchema["properties"] == .object(["a": .object(["type": .string("string")])]))
        #expect(modify.outputSchema == ["type": .string("object")])
        #expect(await AllowReadOnlyMCPPolicy().allows(.read, tool: mapped[0]) == false)
    }

    @Test("Tool results map every content kind, isError, and structured output")
    func toolResultContentMapping() async throws {
        let endpoint = freshEndpoint("official-content")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        let content = #"""
        [{"type":"text","text":"t"},
         {"type":"image","data":"aW1n","mimeType":"image/png"},
         {"type":"audio","data":"YXVk","mimeType":"audio/wav"},
         {"type":"resource","resource":{"uri":"file:///r.txt","mimeType":"text/plain","text":"body"}},
         {"type":"resource_link","uri":"file:///l","name":"link","title":"Link","description":"d","mimeType":"text/plain"}]
        """#
        VerificationStubURLProtocol.script([
            officialInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","result":{"content":\#(content),"isError":true,"structuredContent":{"n":1}}}"#)
        ], for: endpoint)
        let transport = transport(endpoint)
        try await transport.connect()
        await expectError(ArchonCoreError.invalidConfiguration("MCP tool mix has not been approved by the host.")) {
            _ = try await transport.callTool(name: "mix", arguments: [:])
        }
        await transport.setAuthorizedToolNames(["mix"])
        let result = try await transport.callTool(name: "mix", arguments: ["k": .array([.null, .bool(true)])])
        await transport.disconnect()
        #expect(result.isError)
        #expect(result.structuredContent == .object(["n": .number(1)]))
        #expect(result.content == [
            .object(["type": .string("text"), "text": .string("t")]),
            .object(["type": .string("image"), "data": .string("aW1n"), "mimeType": .string("image/png")]),
            .object(["type": .string("audio"), "data": .string("YXVk"), "mimeType": .string("audio/wav")]),
            .object(["type": .string("resource"), "resource": .object([
                "uri": .string("file:///r.txt"), "mimeType": .string("text/plain"), "text": .string("body")
            ])]),
            .object([
                "type": .string("resource_link"), "uri": .string("file:///l"), "name": .string("link"),
                "title": .string("Link"), "description": .string("d"), "mimeType": .string("text/plain")
            ])
        ])
    }

    @Test("Resources paginate across pages and read text and blob contents")
    func resourcesPaginationAndRead() async throws {
        let endpoint = freshEndpoint("official-resources")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            officialInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","result":{"resources":[{"uri":"file:///a","name":"a","description":"A","mimeType":"text/plain"}],"nextCursor":"p2"}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","result":{"resources":[{"uri":"file:///b","name":"b"}]}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","result":{"contents":[{"uri":"file:///a","mimeType":"text/plain","text":"hello"},{"uri":"file:///b","blob":"AAEC"}]}}"#)
        ], for: endpoint)
        let transport = transport(endpoint)
        try await transport.connect()
        let resources = try await transport.listResources()
        let contents = try await transport.readResource(uri: "file:///a")
        await transport.disconnect()
        #expect(resources == [
            MCPResource(uri: "file:///a", name: "a", description: "A", mimeType: "text/plain"),
            MCPResource(uri: "file:///b", name: "b")
        ])
        #expect(contents == [
            MCPResourceContent(uri: "file:///a", mimeType: "text/plain", text: "hello"),
            MCPResourceContent(uri: "file:///b", blob: "AAEC")
        ])
        let requests = VerificationStubURLProtocol.requests(for: endpoint)
        let second = try #require(requests.filter { $0.method == "resources/list" }.last)
        let params = try JSONDecoder().decode([String: JSONValue].self, from: second.body)["params"]
        #expect(params == .object(["cursor": .string("p2")]))
    }

    @Test("Server JSON-RPC errors map to serverError with the server code")
    func serverErrorMapping() async throws {
        let endpoint = freshEndpoint("official-errors")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([
            officialInitialize, .accepted,
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","error":{"code":-32601,"message":"Method not found"}}"#),
            ScriptedReply(#"{"jsonrpc":"2.0","id":"__REQUEST_ID__","error":{"code":-32050,"message":"quota"}}"#)
        ], for: endpoint)
        let transport = transport(endpoint)
        try await transport.connect()
        do {
            _ = try await transport.listPrompts()
            Issue.record("Expected method-not-found.")
        } catch let error as MCPTransportError {
            guard case .serverError(let code, _) = error else {
                Issue.record("Expected serverError, received \(error).")
                return
            }
            #expect(code == -32601)
        }
        do {
            _ = try await transport.readResource(uri: "file:///a")
            Issue.record("Expected server error.")
        } catch let error as MCPTransportError {
            guard case .serverError(let code, let message) = error else {
                Issue.record("Expected serverError, received \(error).")
                return
            }
            #expect(code == -32050)
            #expect(message.contains("quota"))
        }
        await transport.disconnect()
    }

    @Test("Official adapter guards every operation before connect and after disconnect")
    func officialLifecycleGuards() async throws {
        let endpoint = freshEndpoint("official-guards")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([officialInitialize, .accepted], for: endpoint)
        let transport = transport(endpoint)
        func expectAllNotConnected() async {
            await expectError(MCPTransportError.notConnected) { _ = try await transport.listTools() }
            await expectError(MCPTransportError.notConnected) { _ = try await transport.callTool(name: "x", arguments: [:]) }
            await expectError(MCPTransportError.notConnected) { _ = try await transport.listResources() }
            await expectError(MCPTransportError.notConnected) { _ = try await transport.readResource(uri: "file:///a") }
            await expectError(MCPTransportError.notConnected) { _ = try await transport.listPrompts() }
            await expectError(MCPTransportError.notConnected) { _ = try await transport.getPrompt(name: "p", arguments: [:]) }
            await expectError(MCPTransportError.notConnected) { _ = try await collect(transport.streamTool(name: "x", arguments: [:])) }
        }
        await expectAllNotConnected()
        try await transport.connect()
        await transport.setAuthorizedToolNames(["x"])
        await transport.disconnect(timeout: 0.5)
        await expectAllNotConnected()
        await transport.disconnect()
    }

    @Test("ZeroCloud mode blocks the official adapter before any request is opened")
    func zeroCloudBlocksOfficialTransport() async throws {
        let endpoint = freshEndpoint("official-zerocloud")
        defer { VerificationStubURLProtocol.reset(endpoint) }
        VerificationStubURLProtocol.script([officialInitialize, .accepted], for: endpoint)
        let transport = transport(endpoint)
        await ArchonNetworkSecurity.withZeroCloud {
            await expectError(ArchonNetworkPolicyError.zeroCloudViolation(provider: "MCP official SDK transport")) {
                try await transport.connect()
            }
        }
        #expect(VerificationStubURLProtocol.requests(for: endpoint).isEmpty)
        await expectError(MCPTransportError.notConnected) { _ = try await transport.listTools() }

        try await transport.connect()
        await transport.setAuthorizedToolNames(["x"])
        let afterConnect = VerificationStubURLProtocol.requests(for: endpoint).count
        let policyError = ArchonNetworkPolicyError.zeroCloudViolation(provider: "MCP official SDK transport")
        await ArchonNetworkSecurity.withZeroCloud {
            await expectError(policyError) { _ = try await transport.listTools() }
            await expectError(policyError) { _ = try await transport.callTool(name: "x", arguments: [:]) }
            await expectError(policyError) { _ = try await transport.readResource(uri: "file:///a") }
            await expectError(policyError) { _ = try await transport.getPrompt(name: "p", arguments: [:]) }
            await expectError(policyError) { _ = try await collect(transport.streamTool(name: "x", arguments: [:])) }
        }
        #expect(VerificationStubURLProtocol.requests(for: endpoint).count == afterConnect)
        await transport.disconnect()
    }
}
