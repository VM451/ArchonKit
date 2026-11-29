import Testing
import Foundation
@testable import ArchonAgent

private struct VTReadOnlyTool: Tool {
    let definition = ToolDefinition(name: "vtReadOnly", description: "read-only probe")
    var authorizationRequirement: ToolAuthorizationRequirement { .readOnly }
    func call(argumentsJSON: String) async throws -> String { "read:\(argumentsJSON)" }
}

private actor VTCounter {
    private(set) var value = 0
    func increment() -> Int { value += 1; return value }
}

@Suite("Verification: tool definitions, authorization, and effect ledger")
struct VerificationToolsTests {

    // MARK: - ToolEffectLedger

    @Test("InMemoryToolEffectLedger reserves once, replays recorded receipts, and releases failed calls")
    func effectLedgerLifecycle() async throws {
        let ledger = InMemoryToolEffectLedger()
        guard case .execute = try await ledger.reserve(callID: "c1", toolName: "t") else { Issue.record("first reserve must execute"); return }
        guard case .inFlight = try await ledger.reserve(callID: "c1", toolName: "t") else { Issue.record("second reserve must be inFlight"); return }

        let recordedAt = Date(timeIntervalSince1970: 1_000)
        let receipt = ToolEffectReceipt(callID: "c1", toolName: "t", output: "done", recordedAt: recordedAt)
        #expect(receipt.callID == "c1")
        #expect(receipt.toolName == "t")
        #expect(receipt.output == "done")
        #expect(receipt.recordedAt == recordedAt)
        #expect(try JSONDecoder().decode(ToolEffectReceipt.self, from: JSONEncoder().encode(receipt)) == receipt)
        try await ledger.record(receipt)

        guard case .replay(let replayed) = try await ledger.reserve(callID: "c1", toolName: "t") else { Issue.record("recorded call must replay"); return }
        #expect(replayed == receipt)

        await #expect(throws: ToolEffectLedgerError.callIDCollision(callID: "c1")) {
            _ = try await ledger.reserve(callID: "c1", toolName: "other")
        }
        await #expect(throws: ToolEffectLedgerError.unreservedCall("never")) {
            try await ledger.record(ToolEffectReceipt(callID: "never", toolName: "t", output: "x"))
        }

        guard case .execute = try await ledger.reserve(callID: "c2", toolName: "t") else { Issue.record("c2 must execute"); return }
        try await ledger.release(callID: "c2")
        guard case .execute = try await ledger.reserve(callID: "c2", toolName: "t") else { Issue.record("released call must be executable again"); return }
        try await ledger.release(callID: "unknown") // releasing an unknown id is a no-op

        #expect(ToolEffectLedgerError.callIDCollision(callID: "X").errorDescription == "Tool call identifier is already bound to another tool: X.")
        #expect(ToolEffectLedgerError.unreservedCall("X").errorDescription == "Tool call was not reserved before recording: X.")
    }

    @Test("Concurrent reservations of one call id grant exactly one execution")
    func effectLedgerConcurrency() async throws {
        let ledger: any ToolEffectLedger = InMemoryToolEffectLedger()
        let executions = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<50 {
                group.addTask {
                    if case .execute? = try? await ledger.reserve(callID: "same", toolName: "t") { return true }
                    return false
                }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(executions == 1)
    }

    @Test("ToolDispatcher with an effect ledger executes a side effect once and replays duplicates")
    func dispatcherLedgerReplay() async {
        let counter = VTCounter()
        let registry = ToolRegistry()
        #expect(registry.register(ClosureTool(name: "sideEffect", description: "counts") { _ in "run-\(await counter.increment())" }))
        let ledger = InMemoryToolEffectLedger()
        let dispatcher = ToolDispatcher(registry: registry, authorizationPolicy: ToolAuthorizationPolicy(allowedToolNames: ["sideEffect"]), effectLedger: ledger, untrustedContextRequiresApproval: false)
        #expect(dispatcher.registry === registry)
        #expect(dispatcher.effectLedger != nil)
        #expect(dispatcher.untrustedContextRequiresApproval == false)
        #expect(dispatcher.authorizationPolicy.allows(named: "sideEffect"))

        let call = ToolCall(id: "call-1", name: "sideEffect", arguments: "{}")
        let first = await dispatcher.execute(call: call)
        let second = await dispatcher.execute(call: call)
        #expect(first.content == "run-1")
        #expect(second.content == "run-1", "duplicate call id must replay, not re-execute")
        #expect(second.toolCallId == "call-1")
        #expect(await counter.value == 1)

        let defaults = ToolDispatcher()
        #expect(defaults.effectLedger == nil)
        #expect(defaults.untrustedContextRequiresApproval)
        #expect(defaults.registry.definitions().isEmpty)
        #expect(defaults.authorizationPolicy.allows(named: "anything") == false)
    }

    // MARK: - ToolAuthorization

    @Test("Authorization policy is fail-closed: read-only allowed, side-effecting needs allowlist, allowAll opens everything")
    func authorizationPolicy() async {
        #expect(ToolAuthorizationRequirement.readOnly.rawValue == "readOnly")
        #expect(ToolAuthorizationRequirement.explicitApproval.rawValue == "explicitApproval")
        #expect(ToolAuthorizationRequirement(rawValue: "nope") == nil)

        let custom = ClosureTool(name: "custom", description: "d") { _ in "ran" }
        #expect(custom.authorizationRequirement == .explicitApproval, "custom tools are untrusted by default")
        #expect(custom.outputProvenance == .tool)

        let closed = ToolAuthorizationPolicy()
        #expect(closed.allows(custom) == false)
        #expect(closed.allows(VTReadOnlyTool()))
        #expect(closed.allows(named: "custom") == false)
        #expect(closed.allows(named: "vtReadOnly") == false, "name-only query reports allowlist membership only")
        let listed = ToolAuthorizationPolicy(allowedToolNames: ["custom"])
        #expect(listed.allows(custom))
        #expect(listed.allows(named: "custom"))
        #expect(ToolAuthorizationPolicy.allowAll.allows(custom))
        #expect(ToolAuthorizationPolicy.allowAll.allows(named: "whatever"))

        let registry = ToolRegistry()
        registry.register(custom)
        registry.register(VTReadOnlyTool())
        let denied = await ToolDispatcher(registry: registry).execute(call: ToolCall(id: "1", name: "custom", arguments: "{}"))
        #expect(denied.content == "Authorization required for tool 'custom'. Add the tool to the application's explicit capability allowlist.")
        let readOnly = await ToolDispatcher(registry: registry).execute(call: ToolCall(id: "2", name: "vtReadOnly", arguments: "{}"))
        #expect(readOnly.content == "read:{}")
        let allowed = await ToolDispatcher(registry: registry, authorizationPolicy: .allowAll).execute(call: ToolCall(id: "3", name: "custom", arguments: "{}"))
        #expect(allowed.content == "ran")
        #expect(allowed.provenance == .tool)
    }

    @Test("Every built-in side-effecting tool requires explicit approval and exposes its stable definition name")
    func builtinToolAuthorizationAndDefinitions() {
        let tools: [(any Tool, String)] = [
            (FileSystemTool(), "fileSystem"), (MemoryStoreTool(), "memoryStore"), (CoreMemoryTool(), "coreMemory"),
            (SandboxPatchTool(), "sandboxPatch"), (WebSearchTool(), "webSearch"), (WebContentsTool(), "webContents"),
            (DeepResearchAgentTool(), "deepResearchAgent"), (CalendarTool(), "calendar"), (RemindersTool(), "reminders"),
            (NotesTool(), "notes"), (ContactsTool(), "contacts"), (MailTool(), "mail"), (FilesTool(), "files"),
            (MapsTool(), "maps"), (SystemControlTool(), "systemControl"), (TimerTool(), "timer")
        ]
        for (tool, _) in tools {
            let definition = tool.definition
            #expect(tool.authorizationRequirement == .explicitApproval, "\(definition.name)")
            #expect(ToolAuthorizationPolicy().allows(tool) == false, "\(definition.name)")
            #expect(definition.id == definition.name)
            #expect(!definition.description.isEmpty)
            #expect(definition.parametersJSONSchema["type"] == AnySendable("object"), "\(definition.name)")
            #expect(definition.parametersJSONSchema["properties"] != nil, "\(definition.name)")
        }
        let names = tools.map { $0.0.definition.name }
        #expect(Set(names).count == tools.count, "definition names must be unique: \(names)")
        for name in ["fileSystem", "webSearch", "calendar", "reminders", "notes", "contacts", "mail", "files", "maps", "systemControl", "timer"] {
            #expect(names.contains(name))
        }
        #expect(WebSearchTool().outputProvenance == .untrustedExternal)
        #expect(FileSystemTool().outputProvenance == .tool)
        #expect(DeviceInfoTool().definition.name == "deviceInfo")
    }

    // MARK: - ToolDefinition

    @Test("ToolDefinition validates arguments against its schema and reports precise validation errors")
    func toolDefinitionValidation() throws {
        let definition = ToolDefinition(name: "probe", description: "desc", parametersJSONSchema: [
            "type": AnySendable("object"),
            "properties": AnySendable(["q": AnySendable(["type": AnySendable("string")])]),
            "required": AnySendable([AnySendable("q")])
        ])
        #expect(definition.id == "probe")
        #expect(definition.description == "desc")
        #expect(definition.parametersJSONSchema.keys.sorted() == ["properties", "required", "type"])
        try definition.validate(argumentsJSON: #"{"q":"x"}"#)
        #expect(throws: ToolValidationError.invalidJSON) { try definition.validate(argumentsJSON: "{not json") }
        #expect(throws: ToolValidationError.self) { try definition.validate(argumentsJSON: "{}") }
        #expect(throws: ToolValidationError.self) { try definition.validate(argumentsJSON: #"{"q":5}"#) }
        #expect(throws: ToolValidationError.self) { try definition.validate(argumentsJSON: "[1]") }
        #expect(throws: ToolValidationError.invalidArguments("input exceeds the 1 MiB limit.")) {
            try definition.validate(argumentsJSON: #"{"q":""# + String(repeating: "a", count: 1_048_577) + #""}"#)
        }

        // An empty schema disables validation entirely.
        try ToolDefinition(name: "open", description: "d", parametersJSONSchema: [:]).validate(argumentsJSON: "not json at all")
        let defaults = ToolDefinition(name: "d", description: "d")
        #expect(defaults.parametersJSONSchema["type"] == AnySendable("object"))
        try defaults.validate(argumentsJSON: "{}")

        #expect(ToolValidationError.invalidJSON.errorDescription == "Tool arguments are not valid JSON.")
        #expect(ToolValidationError.invalidSchema("r").errorDescription == "Tool schema is invalid: r")
        #expect(ToolValidationError.invalidArguments("r").errorDescription == "Tool arguments are invalid: r")
        #expect(try JSONDecoder().decode(ToolDefinition.self, from: JSONEncoder().encode(definition)) == definition)
    }

    @Test("ClosureTool forwards raw arguments and dispatcher surfaces validation, unknown-tool, and handler failures safely")
    func closureToolAndDispatcherErrors() async throws {
        struct Secret: Error {}
        let echo = ClosureTool(name: "echo", description: "echoes", parametersSchema: [
            "type": AnySendable("object"),
            "required": AnySendable([AnySendable("v")])
        ]) { "got \($0)" }
        #expect(echo.definition.name == "echo")
        #expect(echo.definition.description == "echoes")
        #expect(try await echo.call(argumentsJSON: "raw") == "got raw")
        await #expect(throws: Secret.self) { _ = try await ClosureTool(name: "f", description: "d") { _ in throw Secret() }.call(argumentsJSON: "") }

        let registry = ToolRegistry()
        registry.register(echo)
        registry.register(ClosureTool(name: "fails", description: "d") { _ in throw Secret() })
        #expect(registry.register(echo) == false, "duplicate names are rejected")
        let dispatcher = ToolDispatcher(registry: registry, authorizationPolicy: .allowAll)

        let ok = await dispatcher.execute(call: ToolCall(id: "1", name: "echo", arguments: #"{"v":1}"#))
        #expect(ok.content == #"got {"v":1}"#)
        let invalid = await dispatcher.execute(call: ToolCall(id: "2", name: "echo", arguments: "{}"))
        // The schema declares `required` without `properties`; the field must still be enforced.
        #expect(invalid.content == "Execution Error in 'echo': Tool arguments are invalid: echo is missing required field v.")
        let missing = await dispatcher.execute(call: ToolCall(id: "3", name: "ghost", arguments: "{}"))
        #expect(missing.content == "Error: Tool 'ghost' is not registered.")
        let failed = await dispatcher.execute(call: ToolCall(id: "4", name: "fails", arguments: "{}"))
        #expect(failed.content == "Execution Error in 'fails': The tool failed without exposing internal details.")
        #expect(!failed.content.contains("Secret"))
    }

    @Test("Untrusted conversation content gates side-effecting tools until the host approves the call")
    func untrustedContextApproval() async {
        let registry = ToolRegistry()
        registry.register(ClosureTool(name: "act", description: "d") { _ in "acted" })
        registry.register(VTReadOnlyTool())
        let history = [ChatMessage.toolResult("web page", toolCallId: "w", provenance: .untrustedExternal)]
        let dispatcher = ToolDispatcher(registry: registry, authorizationPolicy: .allowAll)

        let blocked = await dispatcher.execute(call: ToolCall(id: "1", name: "act", arguments: "{}"), conversationHistory: history)
        #expect(blocked.content.hasPrefix("Approval required for tool 'act'"))
        let approved = await dispatcher.execute(call: ToolCall(id: "2", name: "act", arguments: "{}", userApproved: true), conversationHistory: history)
        #expect(approved.content == "acted")
        let readOnly = await dispatcher.execute(call: ToolCall(id: "3", name: "vtReadOnly", arguments: "{}"), conversationHistory: history)
        #expect(readOnly.content == "read:{}")
        let trusted = await dispatcher.execute(call: ToolCall(id: "4", name: "act", arguments: "{}"), conversationHistory: [.user("hi")])
        #expect(trusted.content == "acted")
        let optedOut = ToolDispatcher(registry: registry, authorizationPolicy: .allowAll, untrustedContextRequiresApproval: false)
        #expect(await optedOut.execute(call: ToolCall(id: "5", name: "act", arguments: "{}"), conversationHistory: history).content == "acted")
    }

    // MARK: - Built-in tools

    @Test("FileSystemTool lists the sandbox root, reports UTF-8 byte counts, and rejects escapes")
    func fileSystemTool() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vt-fs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tool = FileSystemTool(rootDirectory: root)

        // "é" + "😀" = 2 characters but 6 UTF-8 bytes.
        #expect(try await tool.call(argumentsJSON: #"{"action":"write","path":"a.txt","content":"é😀"}"#) == "Successfully written 6 bytes to 'a.txt'.")
        #expect(try await tool.call(argumentsJSON: #"{"action":"read","path":"a.txt"}"#) == "é😀")
        #expect(try await tool.call(argumentsJSON: #"{"action":"list","path":"."}"#) == "a.txt")
        #expect(try await tool.call(argumentsJSON: #"{"action":"read","path":"missing.txt"}"#) == "Error: File not found at 'missing.txt'.")
        #expect(try await tool.call(argumentsJSON: #"{"action":"chmod","path":"a.txt"}"#) == "Error: Unsupported action 'chmod'.")
        await #expect(throws: GraphError.self) { _ = try await tool.call(argumentsJSON: #"{"action":"read","path":"../escape.txt"}"#) }
        await #expect(throws: GraphError.self) { _ = try await tool.call(argumentsJSON: #"{"action":"read"}"#) }
        await #expect(throws: GraphError.self) { _ = try await tool.call(argumentsJSON: "nope") }
    }

    @Test("WebSearchTool fails closed without a provider, uses handlers, and never fabricates mock hits")
    func webSearchTool() async throws {
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "webSearch", errorDescription: "No web search provider has been configured.")) {
            _ = try await WebSearchTool().call(argumentsJSON: #"{"query":"q"}"#)
        }
        #expect(try await WebSearchTool { "handled \($0)" }.call(argumentsJSON: #"{"query":"swift"}"#) == "handled swift")
        let mock = WebSearchTool(mockResults: ["known": "hit"])
        #expect(try await mock.call(argumentsJSON: #"{"query":"known"}"#) == "hit")
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "webSearch", errorDescription: "No mock result is registered for 'other'.")) {
            _ = try await mock.call(argumentsJSON: #"{"query":"other"}"#)
        }
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "webSearch", errorDescription: "Missing query.")) {
            _ = try await mock.call(argumentsJSON: "{}")
        }
        #expect(WebSearchTool().definition.name == "webSearch")
    }

    @Test("DeviceInfoTool reports the host's real OS, memory, and processor count")
    func deviceInfoTool() async throws {
        let info = ProcessInfo.processInfo
        let lines = try await DeviceInfoTool().call(argumentsJSON: "{}").components(separatedBy: "\n")
        #expect(lines.count == 4)
        #expect(lines[0] == "OS Version: \(info.operatingSystemVersionString)")
        #expect(lines[1] == "Physical Memory: \(String(format: "%.2f", Double(info.physicalMemory) / 1_073_741_824.0)) GB")
        #expect(["Nominal", "Fair", "Serious", "Critical"].contains(String(lines[2].dropFirst("Thermal State: ".count))))
        #expect(lines[3] == "Processor Count: \(info.activeProcessorCount)")
        try DeviceInfoTool().definition.validate(argumentsJSON: "{}")
    }
}
