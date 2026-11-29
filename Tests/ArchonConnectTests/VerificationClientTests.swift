import Testing
import Foundation
import ArchonCore
@testable import ArchonConnect

/// Scripted stand-in for the remote MCP server boundary (external I/O).
/// The system under test is `MCPClient`; this transport only records calls
/// and returns scripted results.
private actor ScriptedTransport: MCPTransport {
    enum PromptMode: Sendable { case unsupported, methodNotFound, failing, prompts([MCPPrompt]) }
    enum ResourceMode: Sendable { case resources([MCPResource]), methodNotFound, failing }

    var tools: [MCPTool]
    var resourceMode: ResourceMode
    var promptMode: PromptMode
    var connectError: Error?
    var toolResultIsError = false
    var toolCallError: Error?
    private(set) var calls: [String] = []
    private(set) var authorizedNames: Set<String>?
    private(set) var disconnectCount = 0
    private(set) var boundedDisconnectTimeouts: [TimeInterval] = []

    init(
        tools: [MCPTool],
        resourceMode: ResourceMode = .resources([]),
        promptMode: PromptMode = .unsupported,
        connectError: Error? = nil
    ) {
        self.tools = tools
        self.resourceMode = resourceMode
        self.promptMode = promptMode
        self.connectError = connectError
    }

    func setToolCallError(_ error: Error?) { toolCallError = error }
    func setToolResultIsError(_ value: Bool) { toolResultIsError = value }

    func connect() async throws {
        calls.append("connect")
        if let connectError { throw connectError }
    }
    func disconnect() async {
        calls.append("disconnect")
        disconnectCount += 1
    }
    func disconnect(timeout: TimeInterval) async {
        calls.append("disconnect(timeout:)")
        boundedDisconnectTimeouts.append(timeout)
    }
    func listTools() async throws -> [MCPTool] {
        calls.append("listTools")
        return tools
    }
    func listResources() async throws -> [MCPResource] {
        calls.append("listResources")
        switch resourceMode {
        case .resources(let resources): return resources
        case .methodNotFound: throw MCPTransportError.serverError(code: -32601, message: "nope")
        case .failing: throw MCPTransportError.httpFailure(500)
        }
    }
    func readResource(uri: String) async throws -> [MCPResourceContent] {
        calls.append("readResource:\(uri)")
        return [MCPResourceContent(uri: uri, text: "body")]
    }
    func listPrompts() async throws -> [MCPPrompt] {
        calls.append("listPrompts")
        switch promptMode {
        case .unsupported: throw MCPTransportError.unsupported("prompts/list")
        case .methodNotFound: throw MCPTransportError.serverError(code: -32601, message: "nope")
        case .failing: throw MCPTransportError.serverError(code: -32000, message: "broken")
        case .prompts(let prompts): return prompts
        }
    }
    func getPrompt(name: String, arguments: [String: String]) async throws -> MCPPromptResult {
        calls.append("getPrompt:\(name):\(arguments.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))")
        return MCPPromptResult(description: name)
    }
    func callTool(name: String, arguments: [String: JSONValue]) async throws -> MCPToolResult {
        calls.append("callTool:\(name)")
        if let toolCallError { throw toolCallError }
        return MCPToolResult(content: [.string(name)], isError: toolResultIsError)
    }
    func setAuthorizedToolNames(_ names: Set<String>) async {
        calls.append("setAuthorizedToolNames")
        authorizedNames = names
    }
    func setHostedCapabilities(_ capabilities: MCPHostedCapabilities) async {
        calls.append("setHostedCapabilities:\(capabilities.isEmpty ? "empty" : "installed")")
    }
}

private actor RecordingAuditSink: ArchonAuditSink {
    private(set) var events: [ArchonAuditEvent] = []
    func record(_ event: ArchonAuditEvent) { events.append(event) }
}

private struct AllowAllPolicy: MCPPermissionPolicy, Sendable {
    func allows(_ risk: MCPRisk, tool: MCPTool) async -> Bool { true }
}

private struct DenyAllPolicy: MCPPermissionPolicy, Sendable {
    func allows(_ risk: MCPRisk, tool: MCPTool) async -> Bool { false }
}

private struct ProbeError: Error {}

@Suite("ArchonConnect verification: MCPClient")
struct VerificationClientTests {
    @Test("Default read-only policy allows only host-approved read tools")
    func readOnlyPolicyMatrix() async {
        let policy = AllowReadOnlyMCPPolicy()
        for risk in MCPRisk.allCases {
            for trust in [MCPToolTrust.hostApproved, .remoteUnverified] {
                let tool = MCPTool(name: "t", risk: risk, trust: trust)
                let allowed = await policy.allows(risk, tool: tool)
                #expect(allowed == (risk == .read && trust == .hostApproved), "\(risk)/\(trust)")
            }
        }
    }

    @Test("Connect authorizes exactly the policy-approved tools on the transport")
    func connectInstallsApprovedToolNames() async throws {
        let transport = ScriptedTransport(tools: [
            MCPTool(name: "read", risk: .read),
            MCPTool(name: "write", risk: .modify),
            MCPTool(name: "remote", risk: .read, trust: .remoteUnverified)
        ])
        let client = MCPClient(transport: transport)
        try await client.connect()
        #expect(await transport.authorizedNames == ["read"])
        #expect(await client.tools().map(\.name) == ["read", "remote", "write"])
        #expect(await transport.calls == ["connect", "listTools", "listResources", "listPrompts", "setAuthorizedToolNames"])
    }

    @Test("Before connect every client operation fails closed without touching the transport")
    func operationsRequireConnection() async throws {
        let transport = ScriptedTransport(tools: [MCPTool(name: "read")])
        let client = MCPClient(transport: transport, permissionPolicy: AllowAllPolicy())
        await #expect(throws: ArchonCoreError.self) { _ = try await client.callTool(name: "read") }
        await #expect(throws: ArchonCoreError.self) { _ = try await client.readResource(uri: "file:///a") }
        await #expect(throws: ArchonCoreError.self) { _ = try await client.getPrompt(name: "p") }
        do {
            for try await _ in await client.streamTool(name: "read") {}
            Issue.record("Expected stream failure.")
        } catch {
            #expect(error is ArchonCoreError)
        }
        #expect(await client.tools().isEmpty)
        #expect(await client.resources().isEmpty)
        #expect(await client.prompts().isEmpty)
        #expect(await transport.calls.isEmpty)
    }

    @Test("Resources and prompts are cached sorted, deduplicated, and routed by key")
    func resourcesAndPromptsRouting() async throws {
        let transport = ScriptedTransport(
            tools: [MCPTool(name: "b"), MCPTool(name: "a"), MCPTool(id: "dup", name: "a", description: "second")],
            resourceMode: .resources([
                MCPResource(uri: "file:///z", name: "z"),
                MCPResource(uri: "file:///a", name: "a"),
                MCPResource(uri: "file:///a", name: "duplicate")
            ]),
            promptMode: .prompts([MCPPrompt(name: "zeta"), MCPPrompt(name: "alpha")])
        )
        let client = MCPClient(transport: transport)
        try await client.connect()
        #expect(await client.tools().map(\.name) == ["a", "b"])
        #expect(await client.tools().first?.description == "")
        #expect(await client.resources().map(\.uri) == ["file:///a", "file:///z"])
        #expect(await client.resources().first?.name == "a")
        #expect(await client.prompts().map(\.name) == ["alpha", "zeta"])

        #expect(try await client.readResource(uri: "file:///z").first?.text == "body")
        #expect(try await client.getPrompt(name: "alpha", arguments: ["k": "v"]).description == "alpha")
        await #expect(throws: ArchonCoreError.self) { _ = try await client.readResource(uri: "file:///missing") }
        await #expect(throws: ArchonCoreError.self) { _ = try await client.getPrompt(name: "missing") }
        let calls = await transport.calls
        #expect(calls.contains("readResource:file:///z"))
        #expect(calls.contains("getPrompt:alpha:k=v"))
        #expect(!calls.contains("readResource:file:///missing"))
    }

    @Test("Optional resources/prompts tolerate method-not-found and unsupported only")
    func optionalCapabilitiesTolerance() async throws {
        let tolerant = MCPClient(transport: ScriptedTransport(
            tools: [MCPTool(name: "t")],
            resourceMode: .methodNotFound,
            promptMode: .methodNotFound
        ))
        try await tolerant.connect()
        #expect(await tolerant.resources().isEmpty)
        #expect(await tolerant.prompts().isEmpty)
        #expect(await tolerant.tools().count == 1)

        let failingResources = ScriptedTransport(tools: [MCPTool(name: "t")], resourceMode: .failing)
        let client1 = MCPClient(transport: failingResources)
        await #expect(throws: MCPTransportError.httpFailure(500)) { try await client1.connect() }
        #expect(await client1.tools().isEmpty)
        #expect(await failingResources.disconnectCount == 1)

        let failingPrompts = ScriptedTransport(tools: [MCPTool(name: "t")], promptMode: .failing)
        let client2 = MCPClient(transport: failingPrompts)
        await #expect(throws: MCPTransportError.serverError(code: -32000, message: "broken")) { try await client2.connect() }
        #expect(await client2.tools().isEmpty)
    }

    @Test("Connect failure tears down the transport, clears caches, and audits the error type")
    func connectFailureAudit() async throws {
        let sink = RecordingAuditSink()
        let transport = ScriptedTransport(tools: [], connectError: ProbeError())
        let client = MCPClient(transport: transport, auditSink: sink)
        await #expect(throws: ProbeError.self) { try await client.connect() }
        #expect(await transport.calls == ["connect", "disconnect"])
        let events = await sink.events
        #expect(events.count == 1)
        #expect(events.first?.category == "mcp")
        #expect(events.first?.action == "connect")
        #expect(events.first?.outcome == "failed")
        #expect(events.first?.metadata["error-type"]?.contains("ProbeError") == true)
    }

    @Test("Tool calls validate locally, apply policy, and audit every outcome")
    func callToolAuditOutcomes() async throws {
        let sink = RecordingAuditSink()
        let tool = MCPTool(name: "echo", inputSchema: [
            "type": .string("object"),
            "required": .array([.string("text")])
        ])
        let transport = ScriptedTransport(tools: [tool])
        let client = MCPClient(transport: transport, permissionPolicy: AllowAllPolicy(), auditSink: sink)
        try await client.connect()

        #expect(try await client.callTool(name: "echo", arguments: ["text": .string("hi")]).content == [.string("echo")])
        await transport.setToolResultIsError(true)
        #expect(try await client.callTool(name: "echo", arguments: ["text": .string("hi")]).isError)
        await transport.setToolCallError(MCPTransportError.timeout(1))
        await #expect(throws: MCPTransportError.timeout(1)) {
            _ = try await client.callTool(name: "echo", arguments: ["text": .string("hi")])
        }
        await #expect(throws: MCPTransportError.self) { _ = try await client.callTool(name: "echo") }
        await #expect(throws: ArchonCoreError.self) { _ = try await client.callTool(name: "unknown") }

        let toolEvents = await sink.events.filter { $0.action == "tool-call" }
        #expect(toolEvents.map(\.outcome) == ["succeeded", "server-error", "failed"])
        #expect(toolEvents.allSatisfy { $0.metadata["tool"] == "echo" })
        #expect(toolEvents.last?.metadata["error-type"]?.contains("MCPTransportError") == true)
        #expect(await transport.calls.filter { $0.hasPrefix("callTool") }.count == 3)
        let connectEvent = await sink.events.first
        #expect(connectEvent?.metadata == ["tools": "1", "resources": "0", "prompts": "0"])
    }

    @Test("Policy denial blocks direct and streamed calls before the transport")
    func policyDenialBlocksTransport() async throws {
        let transport = ScriptedTransport(tools: [MCPTool(name: "read")])
        let client = MCPClient(transport: transport, permissionPolicy: DenyAllPolicy())
        try await client.connect()
        #expect(await transport.authorizedNames == [])
        do {
            _ = try await client.callTool(name: "read")
            Issue.record("Expected denial.")
        } catch let error as ArchonCoreError {
            #expect(error == .invalidConfiguration("MCP permission policy denied tool read."))
        }
        do {
            for try await _ in await client.streamTool(name: "read") {}
            Issue.record("Expected streamed denial.")
        } catch let error as ArchonCoreError {
            #expect(error == .invalidConfiguration("MCP permission policy denied tool read."))
        }
        #expect(await !transport.calls.contains { $0.hasPrefix("callTool") })
    }

    @Test("Streamed calls validate arguments and adapt single-result transports")
    func streamValidationAndAdapter() async throws {
        let tool = MCPTool(name: "echo", inputSchema: [
            "properties": .object(["n": .object(["type": .string("integer")])])
        ])
        let transport = ScriptedTransport(tools: [tool])
        let client = MCPClient(transport: transport, permissionPolicy: AllowAllPolicy())
        try await client.connect()
        do {
            for try await _ in await client.streamTool(name: "echo", arguments: ["n": .number(0.5)]) {}
            Issue.record("Expected invalid arguments.")
        } catch let error as MCPTransportError {
            #expect(error == .invalidArguments("echo.n must be integer."))
        }
        var events: [MCPStreamEvent] = []
        for try await event in await client.streamTool(name: "echo", arguments: ["n": .number(2)]) {
            events.append(event)
        }
        #expect(events == [.result(MCPToolResult(content: [.string("echo")]))])
    }

    @Test("Disconnect clears caches and audits; bounded disconnect forwards its timeout")
    func disconnectLifecycle() async throws {
        let sink = RecordingAuditSink()
        let transport = ScriptedTransport(
            tools: [MCPTool(name: "t")],
            resourceMode: .resources([MCPResource(uri: "file:///a", name: "a")]),
            promptMode: .prompts([MCPPrompt(name: "p")])
        )
        let client = MCPClient(transport: transport, permissionPolicy: AllowAllPolicy(), auditSink: sink)
        try await client.connect()
        await client.disconnect()
        #expect(await client.tools().isEmpty)
        #expect(await client.resources().isEmpty)
        #expect(await client.prompts().isEmpty)
        await #expect(throws: ArchonCoreError.self) { _ = try await client.callTool(name: "t") }

        try await client.connect()
        #expect(await client.prompts().map(\.name) == ["p"])
        let start = ContinuousClock.now
        await client.disconnect(timeout: -5)
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(await transport.boundedDisconnectTimeouts == [-5])
        #expect(await client.resources().isEmpty)
        #expect(await sink.events.filter { $0.action == "disconnect" }.map(\.outcome) == ["completed", "completed"])
    }

    @Test("Client forwards hosted capabilities to its transport")
    func hostedCapabilitiesForwarded() async {
        let transport = ScriptedTransport(tools: [])
        let client = MCPClient(transport: transport)
        await client.setHostedCapabilities(MCPHostedCapabilities(roots: { [] }))
        await client.setHostedCapabilities(MCPHostedCapabilities())
        #expect(await transport.calls == ["setHostedCapabilities:installed", "setHostedCapabilities:empty"])
    }

    @Test("Concurrent tool calls on one client all succeed and are each audited")
    func concurrentToolCalls() async throws {
        let sink = RecordingAuditSink()
        let transport = ScriptedTransport(tools: (0..<8).map { MCPTool(name: "tool-\($0)") })
        let client = MCPClient(transport: transport, auditSink: sink)
        try await client.connect()
        let names = try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<64 {
                group.addTask {
                    let result = try await client.callTool(name: "tool-\(index % 8)")
                    guard case .string(let name) = result.content.first else { throw ProbeError() }
                    return name
                }
            }
            var names: [String] = []
            for try await name in group { names.append(name) }
            return names
        }
        #expect(names.count == 64)
        #expect(Set(names).count == 8)
        #expect(await sink.events.filter { $0.action == "tool-call" && $0.outcome == "succeeded" }.count == 64)
    }
}

@Suite("ArchonConnect verification: bounded stream join", .serialized)
struct VerificationStreamJoinTests {
    @Test("Bounded join returns at the timeout when a task ignores cancellation")
    func joinRespectsTimeout() async {
        let stubborn = Task<Void, Never> {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { continuation.resume() }
            }
        }
        stubborn.cancel()
        let start = ContinuousClock.now
        await joinCancelledStreamTasks([stubborn], timeout: 0.1)
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .milliseconds(1_200), "elapsed \(elapsed)")
        _ = await stubborn.value
    }

    @Test("Bounded join returns promptly once cancelled tasks finish")
    func joinReturnsWhenTasksFinish() async {
        let tasks = (0..<4).map { _ in
            Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }
        }
        tasks.forEach { $0.cancel() }
        let start = ContinuousClock.now
        await joinCancelledStreamTasks(tasks, timeout: 10)
        #expect(ContinuousClock.now - start < .seconds(2))
        let start2 = ContinuousClock.now
        await joinCancelledStreamTasks([], timeout: 10)
        await joinCancelledStreamTasks(tasks, timeout: 0)
        #expect(ContinuousClock.now - start2 < .milliseconds(500))
    }
}
