import Testing
import Foundation
import MCP
@testable import ArchonConnect

/// Verification coverage for ArchonConnect value types, schema validation,
/// typed errors, pagination limits, transport selection, and the public
/// conformance fake. No network and no mocks of the system under test.
@Suite("ArchonConnect verification: models and policy")
struct VerificationModelTests {
    // MARK: JSONValue

    @Test("JSONValue decodes every JSON kind to the matching case")
    func jsonValueDecodesAllKinds() throws {
        let data = Data(#"{"s":"x","n":1.5,"i":2,"t":true,"f":false,"a":[1,"b",null],"o":{"k":"v"},"z":null}"#.utf8)
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(value == .object([
            "s": .string("x"),
            "n": .number(1.5),
            "i": .number(2),
            "t": .bool(true),
            "f": .bool(false),
            "a": .array([.number(1), .string("b"), .null]),
            "o": .object(["k": .string("v")]),
            "z": .null
        ]))
    }

    @Test("JSONValue encode/decode round-trips nested values exactly")
    func jsonValueRoundTrips() throws {
        let original: JSONValue = .array([
            .object(["nested": .array([.bool(true), .null, .number(-0.25)])]),
            .string("unicode ✓ \"quoted\""),
            .number(1e10)
        ])
        let encoded = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(JSONValue.self, from: encoded) == original)
        #expect(String(decoding: try JSONEncoder().encode(JSONValue.null), as: UTF8.self) == "null")
    }

    // MARK: MCPTool

    @Test("MCPTool init defaults to read risk, host-approved trust, and empty schema")
    func toolInitDefaults() {
        let tool = MCPTool(name: "probe")
        #expect(tool.risk == .read)
        #expect(tool.trust == .hostApproved)
        #expect(tool.description.isEmpty)
        #expect(tool.inputSchema.isEmpty)
        #expect(tool.title == nil)
        #expect(tool.outputSchema == nil)
        #expect(!tool.id.isEmpty)
        #expect(MCPTool(name: "probe").id != tool.id)
    }

    @Test("Decoding an MCPTool never trusts encoded host approval")
    func toolDecodingIsRemoteUnverified() throws {
        let approved = MCPTool(
            id: "id-1",
            name: "write",
            description: "Write",
            inputSchema: ["type": .string("object")],
            risk: .modify,
            trust: .hostApproved,
            title: "Write file",
            outputSchema: ["type": .string("object")]
        )
        let decoded = try JSONDecoder().decode(MCPTool.self, from: JSONEncoder().encode(approved))
        #expect(decoded.trust == .remoteUnverified)
        #expect(decoded.id == "id-1")
        #expect(decoded.risk == .modify)
        #expect(decoded.title == "Write file")
        #expect(decoded.outputSchema == ["type": .string("object")])
        let encodedText = String(decoding: try JSONEncoder().encode(approved), as: UTF8.self)
        #expect(!encodedText.contains("trust"))
    }

    @Test("Decoding an MCPTool without a name fails")
    func toolDecodingRequiresName() {
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(MCPTool.self, from: Data(#"{"description":"x"}"#.utf8))
        }
    }

    @Test("MCPRisk and MCPToolTrust expose exactly the documented cases")
    func riskAndTrustCases() throws {
        #expect(MCPRisk.allCases == [.read, .modify, .sensitive, .destructive, .external])
        #expect(MCPRisk.allCases.map(\.rawValue) == ["read", "modify", "sensitive", "destructive", "external"])
        #expect(MCPToolTrust(rawValue: "hostApproved") == .hostApproved)
        #expect(MCPToolTrust(rawValue: "remoteUnverified") == .remoteUnverified)
        #expect(MCPToolTrust(rawValue: "trusted") == nil)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(MCPTool.self, from: Data(#"{"name":"x","risk":"root"}"#.utf8))
        }
    }

    // MARK: Schema validation

    private func expectInvalid(
        _ tool: MCPTool,
        _ arguments: [String: JSONValue],
        contains fragment: String
    ) {
        do {
            try tool.validate(arguments: arguments)
            Issue.record("Expected \(arguments) to be rejected.")
        } catch let error as MCPTransportError {
            guard case .invalidArguments(let reason) = error else {
                Issue.record("Expected invalidArguments, received \(error).")
                return
            }
            #expect(reason.contains(fragment), "\(reason) should contain \(fragment)")
        } catch {
            Issue.record("Unexpected error \(error).")
        }
    }

    @Test("Schema validation enforces every supported primitive type")
    func schemaPrimitiveTypes() throws {
        let types: [(String, JSONValue, JSONValue)] = [
            ("string", .string("a"), .number(1)),
            ("number", .number(1.5), .string("1.5")),
            ("integer", .number(3), .number(3.5)),
            ("boolean", .bool(false), .number(0)),
            ("object", .object([:]), .array([])),
            ("array", .array([]), .object([:])),
            ("null", .null, .string("null"))
        ]
        for (type, valid, invalid) in types {
            let tool = MCPTool(name: "t", inputSchema: [
                "type": .string("object"),
                "properties": .object(["v": .object(["type": .string(type)])])
            ])
            try tool.validate(arguments: ["v": valid])
            expectInvalid(tool, ["v": invalid], contains: "t.v must be \(type)")
        }
    }

    @Test("Integer schema rejects non-finite numbers")
    func schemaIntegerRejectsNonFinite() {
        let tool = MCPTool(name: "t", inputSchema: [
            "properties": .object(["v": .object(["type": .string("integer")])])
        ])
        expectInvalid(tool, ["v": .number(.infinity)], contains: "must be integer")
        expectInvalid(tool, ["v": .number(.nan)], contains: "must be integer")
    }

    @Test("Schema validation enforces enum, required, null-as-missing, and nested items")
    func schemaStructuralRules() throws {
        let tool = MCPTool(name: "edit", inputSchema: [
            "type": .string("object"),
            "properties": .object([
                "mode": .object(["enum": .array([.string("a"), .string("b")])]),
                "paths": .object([
                    "type": .string("array"),
                    "items": .object(["type": .string("string")])
                ]),
                "meta": .object([
                    "type": .string("object"),
                    "properties": .object(["depth": .object(["type": .string("integer")])]),
                    "required": .array([.string("depth")])
                ])
            ]),
            "required": .array([.string("mode")])
        ])
        try tool.validate(arguments: [
            "mode": .string("a"),
            "paths": .array([.string("x"), .string("y")]),
            "meta": .object(["depth": .number(2)])
        ])
        expectInvalid(tool, [:], contains: "missing required field")
        expectInvalid(tool, ["mode": .null], contains: "missing required field")
        expectInvalid(tool, ["mode": .string("c")], contains: "edit.mode is not an allowed value")
        expectInvalid(tool, ["mode": .string("a"), "paths": .array([.string("x"), .number(1)])], contains: "edit.paths[1] must be string")
        expectInvalid(tool, ["mode": .string("a"), "meta": .object([:])], contains: "edit.meta is missing required field")
        expectInvalid(tool, ["mode": .string("a"), "meta": .object(["depth": .number(0.5)])], contains: "edit.meta.depth must be integer")
    }

    @Test("additionalProperties false rejects the first unknown key alphabetically")
    func schemaAdditionalPropertiesFalse() throws {
        let tool = MCPTool(name: "t", inputSchema: [
            "type": .string("object"),
            "properties": .object(["known": .object(["type": .string("string")])]),
            "additionalProperties": .bool(false)
        ])
        try tool.validate(arguments: ["known": .string("ok")])
        expectInvalid(tool, ["zeta": .bool(true), "alpha": .bool(true)], contains: "t.alpha is not permitted")
    }

    @Test("required is enforced even when the schema declares no properties")
    func schemaRequiredWithoutProperties() throws {
        // Regression: required/additionalProperties used to be checked only
        // when `properties` was present, so these schemas accepted anything.
        let tool = MCPTool(name: "t", inputSchema: [
            "type": .string("object"),
            "required": .array([.string("path")])
        ])
        try tool.validate(arguments: ["path": .string("README.md")])
        expectInvalid(tool, [:], contains: "t is missing required field")
    }

    @Test("additionalProperties false without properties rejects every key")
    func schemaClosedObjectWithoutProperties() throws {
        let tool = MCPTool(name: "t", inputSchema: [
            "type": .string("object"),
            "additionalProperties": .bool(false)
        ])
        try tool.validate(arguments: [:])
        expectInvalid(tool, ["extra": .number(1)], contains: "t.extra is not permitted")
    }

    @Test("Empty schemas accept any arguments; unknown type names fail closed")
    func schemaPermissiveDefaultsAndUnknownTypes() throws {
        try MCPTool(name: "t").validate(arguments: ["anything": .array([.null])])
        let unknown = MCPTool(name: "t", inputSchema: ["type": .string("uuid")])
        expectInvalid(unknown, [:], contains: "t must be uuid")
    }

    // MARK: Resources, prompts, results

    @Test("MCPResource identity, defaults, and wire decoding fallbacks")
    func resourceDefaults() throws {
        let resource = MCPResource(uri: "file:///a", name: "a")
        #expect(resource.id == "file:///a")
        #expect(resource.description.isEmpty)
        #expect(resource.mimeType == nil)
        #expect(MCPResource(id: "local", uri: "file:///a", name: "a").id == "local")
        let decoded = try JSONDecoder().decode(MCPResource.self, from: Data(#"{"uri":"file:///b"}"#.utf8))
        #expect(decoded == MCPResource(uri: "file:///b", name: "file:///b"))
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(MCPResource.self, from: Data(#"{"name":"no-uri"}"#.utf8))
        }
    }

    @Test("Prompt, prompt result, resource content, and tool result round-trip through Codable")
    func promptAndResultCodable() throws {
        let prompt = MCPPrompt(
            name: "summarize",
            title: "Summarize",
            description: "Summarize text",
            arguments: [MCPPromptArgument(name: "text", title: "Text", description: "Input", required: true)]
        )
        #expect(prompt.id == "summarize")
        #expect(MCPPrompt(id: "p1", name: "summarize").id == "p1")
        #expect(MCPPrompt(name: "x").arguments.isEmpty)
        #expect(try JSONDecoder().decode(MCPPrompt.self, from: JSONEncoder().encode(prompt)) == prompt)

        let argument = MCPPromptArgument(name: "only")
        #expect(argument.title == nil && argument.description == nil && argument.required == nil)

        let result = MCPPromptResult(
            description: "d",
            messages: [MCPPromptMessage(role: "user", content: .object(["type": .string("text")]))]
        )
        #expect(try JSONDecoder().decode(MCPPromptResult.self, from: JSONEncoder().encode(result)) == result)
        #expect(MCPPromptResult().messages.isEmpty && MCPPromptResult().description == nil)

        let content = MCPResourceContent(uri: "file:///a", mimeType: "application/octet-stream", blob: "AAEC")
        #expect(content.text == nil)
        #expect(try JSONDecoder().decode(MCPResourceContent.self, from: JSONEncoder().encode(content)) == content)

        let toolResult = MCPToolResult(content: [.string("x")], isError: true, structuredContent: .object(["k": .number(1)]))
        #expect(try JSONDecoder().decode(MCPToolResult.self, from: JSONEncoder().encode(toolResult)) == toolResult)
        #expect(MCPToolResult(content: []).isError == false)
        #expect(MCPToolResult(content: []).structuredContent == nil)
    }

    @Test("MCPStreamEvent equality distinguishes results and notifications")
    func streamEventEquality() {
        let result = MCPStreamEvent.result(MCPToolResult(content: [.string("a")]))
        #expect(result == .result(MCPToolResult(content: [.string("a")])))
        #expect(result != .result(MCPToolResult(content: [.string("b")])))
        #expect(MCPStreamEvent.notification(method: "m", params: nil) != .notification(method: "m", params: .null))
    }

    // MARK: Errors

    @Test("Every MCPTransportError case has a specific, non-secret description")
    func transportErrorDescriptions() {
        let cases: [(MCPTransportError, String)] = [
            (.invalidResponse, "MCP returned an invalid JSON-RPC response."),
            (.httpFailure(503), "MCP server returned HTTP 503."),
            (.serverError(code: -32000, message: "boom"), "MCP JSON-RPC error -32000: boom"),
            (.notConnected, "The MCP HTTP transport is not connected."),
            (.unsupported("prompts/get"), "This MCP transport does not support prompts/get."),
            (.timeout(1.5), "MCP request timed out after 1.5 seconds."),
            (.invalidArguments("x"), "MCP tool arguments are invalid: x"),
            (.responseTooLarge(maximumBytes: 10), "MCP response exceeds the 10-byte safety limit."),
            (.collectionTooLarge(maximumItems: 1_000), "MCP collection exceeds the 1000-item safety limit."),
            (.sdkFailure("y"), "The official MCP Swift SDK failed: y")
        ]
        for (error, description) in cases {
            #expect(error.errorDescription == description)
            #expect(error.localizedDescription == description)
        }
        #expect(MCPTransportError.httpFailure(500) != .httpFailure(501))
    }

    // MARK: Pagination guard

    @Test("Pagination guard allows exactly 100 pages and rejects the 101st")
    func paginationPageBound() throws {
        var guardState = MCPPaginationGuard()
        for _ in 0..<MCPTransportLimits.maximumPaginationPages {
            try guardState.checkPage()
        }
        #expect(throws: MCPTransportError.collectionTooLarge(maximumItems: 1_000)) {
            try guardState.checkPage()
        }
    }

    @Test("Pagination guard accepts distinct cursors and rejects any repeat")
    func paginationCursorCycle() throws {
        var guardState = MCPPaginationGuard()
        try guardState.checkCursor("a")
        try guardState.checkCursor("b")
        try guardState.checkCursor("")
        #expect(throws: MCPTransportError.invalidResponse) { try guardState.checkCursor("a") }
        var fresh = MCPPaginationGuard()
        try fresh.checkCursor("a")
    }

    @Test("Collection bound accepts 0 and 1000 items and rejects 1001")
    func paginationCollectionBound() throws {
        try MCPPaginationGuard.checkCollection(count: 0)
        try MCPPaginationGuard.checkCollection(count: 1_000)
        #expect(throws: MCPTransportError.collectionTooLarge(maximumItems: 1_000)) {
            try MCPPaginationGuard.checkCollection(count: 1_001)
        }
    }

    // MARK: Transport selection

    @Test("Transport choices are closed: unknown raw values fail to decode")
    func transportChoiceIsClosed() throws {
        #expect(MCPTransportChoice.allCases == [.custom, .officialSDK])
        #expect(MCPTransportChoice(rawValue: "officialSDK") == .officialSDK)
        #expect(MCPTransportChoice(rawValue: "future") == nil)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(MCPTransportChoice.self, from: Data(#""future""#.utf8))
        }
    }

    @Test("Transport descriptors disclose distinct conformance scopes and round-trip")
    func transportDescriptorScopes() throws {
        let endpoint = URL(string: "https://mcp.example.test/rpc")!
        let custom = MCPTransportDescriptor(choice: .custom, endpoint: endpoint)
        let official = MCPTransportDescriptor(choice: .officialSDK, endpoint: endpoint)
        #expect(custom.conformanceScope.contains("cursor-cycle rejection"))
        #expect(official.conformanceScope.contains("Live-server interop remains an open gate"))
        #expect(official.summary.contains("Official MCP Swift SDK adapter"))
        #expect(custom.summary != official.summary)
        #expect(custom.requiresExplicitToolAuthorization && official.requiresExplicitToolAuthorization)
        #expect(MCPTransportFactory.descriptor(for: .officialSDK, endpoint: endpoint) == official)
        let decoded = try JSONDecoder().decode(MCPTransportDescriptor.self, from: JSONEncoder().encode(official))
        #expect(decoded == official)
    }

    @Test("Factory custom transport keeps the endpoint and requires connect")
    func factoryCustomTransportEndpoint() async {
        let endpoint = URL(string: "https://mcp.example.test/factory")!
        let transport = MCPTransportFactory.makeCustomTransport(
            endpoint: endpoint,
            headers: ["X-Probe": "1"],
            requestTimeout: nil
        )
        let transportEndpoint = await transport.endpoint
        #expect(transportEndpoint == endpoint)
        do {
            _ = try await transport.callTool(name: "x", arguments: [:])
            Issue.record("Expected notConnected.")
        } catch {
            #expect(error as? MCPTransportError == .notConnected)
        }
    }

    // MARK: Hosted capability value types

    @Test("Hosted capability value types keep their fields and identities")
    func hostedValueTypes() throws {
        let root = MCPHostRoot(uri: "file:///w", name: "W")
        #expect(root.id == "file:///w")
        #expect(try JSONDecoder().decode(MCPHostRoot.self, from: JSONEncoder().encode(root)) == root)
        #expect(MCPHostRoot(uri: "file:///x").name == nil)

        let request = MCPSamplingRequest(messages: [.init(role: .user, content: [.text("hi")])], maxTokens: 16)
        #expect(request.systemPrompt == nil && request.temperature == nil && request.stopSequences == nil)
        #expect(request.modelHints.isEmpty && request.includeContext == nil)
        #expect(MCPSamplingRole(rawValue: "assistant") == .assistant)
        #expect(MCPSamplingRole(rawValue: "system") == nil)

        let nested = MCPSamplingContent.toolResult(
            toolUseId: "u",
            blocks: [.text("a"), .resourceLink(uri: "file:///r", name: "r", mimeType: nil)],
            structured: nil,
            isError: false
        )
        #expect(nested != .toolResult(toolUseId: "u", blocks: [.text("a")], structured: nil, isError: false))

        #expect(MCPSamplingResponse(model: "m", text: "t").stopReason == nil)
        let urlKind = MCPElicitationRequest(message: "m", kind: .url(url: "https://x.test", elicitationId: "e"))
        #expect(urlKind.mode == nil)
        #expect(MCPElicitationResponse(action: .decline).content == nil)
        #expect(MCPElicitationResponse.Action(rawValue: "accept") == .accept)
        #expect(MCPElicitationResponse.Action(rawValue: "approve") == nil)
    }

    // MARK: Conformance fake

    @Test("Conformance fake defaults to the cycling-cursor scenario")
    func fakeDefaultScenario() async throws {
        let fake = FakeMCPConformanceTransport()
        try await fake.connect()
        await #expect(throws: MCPTransportError.invalidResponse) { _ = try await fake.listTools() }
    }

    @Test("Conformance fake fails closed before connect and after disconnect")
    func fakeLifecycle() async throws {
        let fake = FakeMCPConformanceTransport(scenario: .notifications)
        await #expect(throws: MCPTransportError.notConnected) { _ = try await fake.listTools() }
        await #expect(throws: MCPTransportError.notConnected) { _ = try await fake.callTool(name: "fake_probe", arguments: [:]) }
        try await fake.connect()
        #expect(try await fake.listTools().map(\.name) == ["fake_probe"])
        #expect(try await fake.listResources().isEmpty)
        await #expect(throws: MCPTransportError.unsupported("prompts/list")) { _ = try await fake.listPrompts() }
        await #expect(throws: MCPTransportError.unsupported("prompts/get")) { _ = try await fake.getPrompt(name: "p", arguments: [:]) }
        await #expect(throws: MCPTransportError.unsupported("resources/read")) { _ = try await fake.readResource(uri: "file:///a") }
        await fake.setAuthorizedToolNames(["fake_probe"])
        #expect(try await fake.callTool(name: "fake_probe", arguments: [:]).content == [.string("fake-ok")])
        await fake.disconnect(timeout: 0)
        await #expect(throws: MCPTransportError.notConnected) { _ = try await fake.listTools() }
        try await fake.connect()
        await #expect(throws: MCPTransportError.unsupported("unauthorized fake tool fake_probe")) {
            _ = try await fake.callTool(name: "fake_probe", arguments: [:])
        }
    }

    @Test("Conformance fake denies streamed tool calls until the host authorizes them")
    func fakeStreamRequiresAuthorization() async throws {
        // Regression: the fake streamed results for unauthorized tools,
        // violating the MCPTransport authorization contract.
        let fake = FakeMCPConformanceTransport(scenario: .notifications)
        try await fake.connect()
        var unauthorizedEvents: [MCPStreamEvent] = []
        do {
            for try await event in await fake.streamTool(name: "fake_probe", arguments: [:]) {
                unauthorizedEvents.append(event)
            }
            Issue.record("Expected the unauthorized stream to fail.")
        } catch let error as MCPTransportError {
            #expect(error == .unsupported("unauthorized fake tool fake_probe"))
        }
        #expect(unauthorizedEvents.isEmpty)

        await fake.setAuthorizedToolNames(["fake_probe"])
        var methods: [String] = []
        var results = 0
        for try await event in await fake.streamTool(name: "fake_probe", arguments: [:]) {
            switch event {
            case .notification(let method, _): methods.append(method)
            case .result: results += 1
            }
        }
        #expect(methods == ["notifications/progress", "notifications/tools/list_changed"])
        #expect(results == 1)
    }

    @Test("Conformance fake stream fails closed before connect")
    func fakeStreamRequiresConnection() async {
        let fake = FakeMCPConformanceTransport(scenario: .notifications)
        do {
            for try await _ in await fake.streamTool(name: "fake_probe", arguments: [:]) {}
            Issue.record("Expected notConnected.")
        } catch {
            #expect(error as? MCPTransportError == .notConnected)
        }
    }

    @Test("Conformance probe is deterministic across repeated runs")
    func conformanceProbeDeterministic() async {
        let first = await conformanceProbe()
        let second = await conformanceProbe()
        #expect(first == second)
        #expect(first.paginationCursorsCycled)
        #expect(first.collectionBoundHits == 1)
        #expect(MCPConformanceReport() == MCPConformanceReport(
            paginationCursorsCycled: false,
            collectionBoundHits: 0,
            notificationsForwarded: []
        ))
    }
    @Test("Conformance fake scenarios fail with their exact bound errors")
    func fakeScenarioErrors() async throws {
        let cycling = FakeMCPConformanceTransport(scenario: .cyclingCursors)
        try await cycling.connect()
        await #expect(throws: MCPTransportError.invalidResponse) { _ = try await cycling.listTools() }
        let oversized = FakeMCPConformanceTransport(scenario: .oversizedCollection)
        try await oversized.connect()
        await #expect(throws: MCPTransportError.collectionTooLarge(maximumItems: 1_000)) { _ = try await oversized.listTools() }
    }

    @Test("Sampling maps audio blocks and embedded text/blob resources in tool results")
    func samplingEmbeddedResources() async throws {
        let transport = OfficialMCPTransport(endpoint: URL(string: "https://mcp.example.test/sampling-embedded")!, streaming: false)
        let captured = LockedRequestBox()
        await transport.setHostedCapabilities(MCPHostedCapabilities(sampling: { request in
            captured.store(request)
            return MCPSamplingResponse(model: "m", text: "ok")
        }))
        let params = MCP.CreateSamplingMessage.Parameters(
            messages: [
                MCP.Sampling.Message.assistant(.multiple([
                    .audio(data: "YXVk", mimeType: "audio/wav"),
                    .toolResult(MCP.Sampling.ToolResultContent(
                        toolUseId: "u1",
                        content: [
                            .resource(resource: .text("body", uri: "file:///a.txt", mimeType: "text/plain"), annotations: nil, _meta: nil),
                            .resource(resource: .binary(Data([0, 1, 2]), uri: "file:///b.bin"), annotations: nil, _meta: nil),
                            .audio(data: "QQ==", mimeType: "audio/mp3")
                        ]
                    ))
                ]))
            ],
            maxTokens: 8
        )
        let result = try await transport.handleSampling(params)
        #expect(result.stopReason == nil)
        let request = try #require(captured.load())
        #expect(request.includeContext == nil)
        #expect(request.modelHints.isEmpty)
        #expect(request.messages.first?.content == [
            .audio(data: "YXVk", mimeType: "audio/wav"),
            .toolResult(
                toolUseId: "u1",
                blocks: [
                    .embeddedResource(uri: "file:///a.txt", mimeType: "text/plain", text: "body", blob: nil),
                    .embeddedResource(uri: "file:///b.bin", mimeType: nil, text: nil, blob: "AAEC"),
                    .audio(data: "QQ==", mimeType: "audio/mp3")
                ],
                structured: nil,
                isError: false
            )
        ])
    }
}

private final class LockedRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: MCPSamplingRequest?
    func store(_ newValue: MCPSamplingRequest) { lock.lock(); value = newValue; lock.unlock() }
    func load() -> MCPSamplingRequest? { lock.lock(); defer { lock.unlock() }; return value }
}
