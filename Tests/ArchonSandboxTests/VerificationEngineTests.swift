import Testing
import Foundation
import ArchonCore
@testable import ArchonSandbox

/// Records every script handed to a bound evaluator. External I/O (the WebKit
/// JavaScript context) is the only thing replaced here; the engine is real.
private final class ScriptRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var scripts: [String] { lock.withLock { storage } }
    func record(_ script: String) { lock.withLock { storage.append(script) } }
}

private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    private(set) var entered = 0
    func wait() async {
        entered += 1
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

private struct EvaluatorFailure: Error, Equatable {}

private func waitUntil(timeout: TimeInterval = 10, _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// Returns every event buffered so far by yielding a unique sentinel and reading up to it.
private func drainEvents(_ engine: SandboxEngine) async -> [SandboxEvent] {
    let sentinel = SandboxEvent.customMessage(name: "__verification_sentinel__", payload: UUID().uuidString)
    await engine.emitEvent(sentinel)
    var events: [SandboxEvent] = []
    for await event in engine.eventStream {
        if event == sentinel { break }
        events.append(event)
    }
    return events
}

private func boundEngine(
    configuration: SandboxConfiguration = .default,
    workspace: SandboxWorkspace = SandboxWorkspace(name: "V"),
    result: String = "ok"
) async -> (SandboxEngine, ScriptRecorder) {
    let engine = SandboxEngine(workspace: workspace, configuration: configuration)
    let recorder = ScriptRecorder()
    await engine.bindEvaluator { script in
        recorder.record(script)
        return result
    }
    return (engine, recorder)
}

@Suite("Verification: SandboxEngine and execution provider")
struct VerificationEngineTests {

    // MARK: - Lifecycle & workspace

    @Test("Engine stores configuration/workspace and emits lifecycle events in order")
    func lifecycleEvents() async {
        let workspace = SandboxWorkspace.defaultTemplate(name: "L")
        let engine = SandboxEngine(workspace: workspace, configuration: .secure)
        #expect(engine.configuration == .secure)
        #expect(await engine.getWorkspace() == workspace)
        #expect(SandboxEngine(workspace: workspace).configuration == .default)

        await engine.bindEvaluator { _ in "x" }
        let replacement = SandboxWorkspace(name: "R")
        await engine.updateWorkspace(replacement)
        await engine.unbindEvaluator()
        #expect(await engine.getWorkspace() == replacement)
        #expect(await drainEvents(engine) == [
            .lifecycle(.initializing), .lifecycle(.ready), .lifecycle(.reloading), .lifecycle(.terminated)
        ])
    }

    @Test("evaluateScript throws engineDeallocated when unbound, forwards scripts when bound, and propagates evaluator errors")
    func evaluateScript() async throws {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "E"))
        await #expect(throws: SandboxError.engineDeallocated) { try await engine.evaluateScript("1") }

        let recorder = ScriptRecorder()
        await engine.bindEvaluator { script in
            recorder.record(script)
            if script == "fail" { throw EvaluatorFailure() }
            return "result:\(script)"
        }
        #expect(try await engine.evaluateScript("1+1") == "result:1+1")
        await #expect(throws: EvaluatorFailure.self) { try await engine.evaluateScript("fail") }
        #expect(recorder.scripts == ["1+1", "fail"])

        await engine.unbindEvaluator()
        await #expect(throws: SandboxError.engineDeallocated) { try await engine.evaluateScript("1") }
        #expect(recorder.scripts.count == 2)
    }

    @Test("updateFile upserts within quota and rejects files that exceed the workspace quota")
    func updateFileQuota() async {
        // maxMemoryMB <= 0 clamps to a 1 MiB quota.
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "Q"), configuration: SandboxConfiguration(maxMemoryMB: 0))
        let mebibyte = 1_024 * 1_024
        await engine.updateFile(SandboxFile(path: "big.bin", data: Data(count: mebibyte)))
        #expect(await engine.getWorkspace().totalSizeInBytes == mebibyte) // boundary: exactly at quota

        await engine.updateFile(SandboxFile(path: "extra.bin", data: Data(count: 1)))
        #expect(await engine.getWorkspace().file(at: "extra.bin") == nil)

        // Replacing an existing file only counts the size delta.
        await engine.updateFile(SandboxFile(path: "big.bin", data: Data(count: mebibyte - 1)))
        #expect(await engine.getWorkspace().totalSizeInBytes == mebibyte - 1)
        await engine.updateFile(SandboxFile(path: "big.bin", data: Data(count: mebibyte + 1)))
        #expect(await engine.getWorkspace().totalSizeInBytes == mebibyte - 1)

        let quotaError = SandboxEvent.uncaughtError(message: "Sandbox workspace quota exceeded.", stackTrace: nil)
        #expect(await drainEvents(engine) == [.lifecycle(.initializing), quotaError, quotaError])
    }

    @Test("Concurrent updateFile calls are serialized by the actor without losing writes")
    func concurrentUpdateFile() async {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "C"))
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask { await engine.updateFile(SandboxFile(path: "f\(index).txt", text: "\(index)")) }
            }
        }
        let workspace = await engine.getWorkspace()
        #expect(workspace.files.count == 200)
        #expect(Set(workspace.files.map(\.path)) == Set((0..<200).map { "f\($0).txt" }))
        #expect(workspace.file(at: "f199.txt")?.content == .text("199"))
    }

    // MARK: - Tools

    @Test("Tool registration replaces by name, removes, and looks up")
    func toolRegistration() async throws {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "T"))
        #expect(await engine.getRegisteredToolNames().isEmpty)
        #expect(await engine.getTool(named: "A") == nil)
        await engine.registerTool(ClosureAgentTool(name: "A", description: "first") { _ in "1" })
        await engine.registerTool(ClosureAgentTool(name: "B", description: "b") { _ in "b" })
        await engine.registerTool(ClosureAgentTool(name: "A", description: "second") { _ in "2" })
        #expect(await engine.getRegisteredToolNames().sorted() == ["A", "B"])
        let tool = try #require(await engine.getTool(named: "A"))
        #expect(tool.description == "second")
        #expect(try await tool.execute(argumentsJSON: "{}") == "2")
        await engine.removeTool(named: "A")
        await engine.removeTool(named: "never-registered")
        #expect(await engine.getRegisteredToolNames() == ["B"])
        #expect(await engine.getTool(named: "A") == nil)
    }

    // MARK: - dispatchFunctionCall & patches

    @Test("dispatchFunctionCall builds a normalized call expression")
    func dispatchFunctionCall() async throws {
        let (engine, recorder) = await boundEngine(result: "done")
        #expect(try await engine.dispatchFunctionCall(name: "app.$run_1", args: ["1", " \"x\" ", "{\"a\":[true,null]}"]) == "done")
        #expect(try await engine.dispatchFunctionCall(name: "f", args: []) == "done")
        _ = try await engine.dispatchFunctionCall(name: "f", args: ["\"a\u{2028}b\u{2029}\""])
        #expect(recorder.scripts == [
            "app.$run_1(1, \"x\", {\"a\":[true,null]});",
            "f();",
            "f(\"a\\u2028b\\u2029\");"
        ])
    }

    @Test("dispatchFunctionCall rejects executable function names before evaluating anything",
          arguments: ["", "alert(1)", "a..b", ".a", "a.", "1a", "a b", "a;b", "a[0]", "a-b", "é", "a\n"])
    func dispatchRejectsUnsafeName(name: String) async {
        let (engine, recorder) = await boundEngine()
        await #expect(throws: SandboxError.securityViolation("Function name contains executable JavaScript syntax.")) {
            try await engine.dispatchFunctionCall(name: name, args: [])
        }
        #expect(recorder.scripts.isEmpty)
    }

    @Test("dispatchFunctionCall rejects arguments that are not JSON values",
          arguments: ["", "alert(1)", "{a:1}", "1); evil(", "'x'"])
    func dispatchRejectsInvalidArgument(argument: String) async {
        let (engine, recorder) = await boundEngine()
        await #expect(throws: SandboxError.serializationFailed("Function arguments must be valid JSON values.")) {
            try await engine.dispatchFunctionCall(name: "f", args: ["1", argument])
        }
        #expect(recorder.scripts.isEmpty)
    }

    @Test("Patch helpers evaluate exactly the DOMPatcher-generated scripts and need a bound evaluator")
    func patches() async throws {
        let (engine, recorder) = await boundEngine(result: "patched")
        #expect(try await engine.applyCSSPatch("body{color:red}") == "patched")
        #expect(try await engine.applyDOMPatch(selector: "#a", html: "<b>x</b>") == "patched")
        #expect(try await engine.applyDOMPatch(selector: "#a", html: "<b>x</b>", mode: .innerHTML) == "patched")
        #expect(try await engine.applyJSPatch("window.x = 1") == "patched")
        #expect(recorder.scripts == [
            DOMPatcher.generateCSSPatchScript(css: "body{color:red}"),
            DOMPatcher.generateSubtreePatchScript(selector: "#a", newHTML: "<b>x</b>", mode: .outerHTML),
            DOMPatcher.generateSubtreePatchScript(selector: "#a", newHTML: "<b>x</b>", mode: .innerHTML),
            DOMPatcher.generateJSPatchScript(jsCode: "window.x = 1")
        ])
        #expect(recorder.scripts[1] != recorder.scripts[2])

        let unbound = SandboxEngine(workspace: SandboxWorkspace(name: "U"))
        await #expect(throws: SandboxError.engineDeallocated) { try await unbound.applyCSSPatch("a{}") }
        await #expect(throws: SandboxError.engineDeallocated) { try await unbound.applyDOMPatch(selector: "a", html: "") }
        await #expect(throws: SandboxError.engineDeallocated) { try await unbound.applyJSPatch("1") }
    }

    // MARK: - Bridge messages

    @Test("Bridge CONSOLE/UNCAUGHT_ERROR/DOM_MUTATION/CUSTOM_MESSAGE map to events with documented defaults")
    func bridgeMessages() async {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "B"))
        for level in ["debug", "info", "warn", "warning", "error", "verbose"] {
            await engine.handleIncomingJSON(#"{"type":"CONSOLE","level":"\#(level)","message":"m-\#(level)"}"#)
        }
        await engine.handleIncomingJSON(#"{"type":"CONSOLE"}"#)
        await engine.handleIncomingJSON(#"{"type":"UNCAUGHT_ERROR","message":"boom","stack":"at x"}"#)
        await engine.handleIncomingJSON(#"{"type":"UNCAUGHT_ERROR"}"#)
        await engine.handleIncomingJSON(##"{"type":"DOM_MUTATION","summary":"2 nodes","targetSelector":"#app"}"##)
        await engine.handleIncomingJSON(#"{"type":"DOM_MUTATION"}"#)
        await engine.handleIncomingJSON(#"{"type":"CUSTOM_MESSAGE","name":"n","payload":"p"}"#)
        await engine.handleIncomingJSON(#"{"type":"CUSTOM_MESSAGE","payload":{"not":"a string"}}"#)

        let events = await drainEvents(engine).dropFirst() // skip .initializing
        var consoleLogs: [(SandboxEvent.LogLevel, String)] = []
        var others: [SandboxEvent] = []
        for event in events {
            if case let .consoleLog(level, message, timestamp) = event {
                consoleLogs.append((level, message))
                #expect(abs(timestamp.timeIntervalSinceNow) < 30)
            } else if case let .domMutation(summary, selector, timestamp) = event {
                others.append(.domMutation(summary: summary, targetSelector: selector, timestamp: Date(timeIntervalSince1970: 0)))
                #expect(abs(timestamp.timeIntervalSinceNow) < 30)
            } else {
                others.append(event)
            }
        }
        #expect(consoleLogs.map(\.0) == [.debug, .info, .warning, .warning, .error, .info, .info])
        #expect(consoleLogs.map(\.1) == ["m-debug", "m-info", "m-warn", "m-warning", "m-error", "m-verbose", ""])
        #expect(others == [
            .uncaughtError(message: "boom", stackTrace: "at x"),
            .uncaughtError(message: "Unknown error", stackTrace: nil),
            .domMutation(summary: "2 nodes", targetSelector: "#app", timestamp: Date(timeIntervalSince1970: 0)),
            .domMutation(summary: "DOM mutation observed", targetSelector: nil, timestamp: Date(timeIntervalSince1970: 0)),
            .customMessage(name: "n", payload: "p"),
            .customMessage(name: "Unknown", payload: "")
        ])
    }

    private static let invalidBridgeMessages: [String] = [
        "", "not json", "[1,2]", "\"CONSOLE\"", "{}",
        "{\"type\":7}", "{\"type\":\"console\"}",
        "{\"type\":\"REGISTER_TOOL\",\"name\":\"x\"}", "{\"type\":\"CONSOLE\""
    ]

    @Test("Malformed, untyped, non-object, and unknown bridge messages are dropped without events",
          arguments: invalidBridgeMessages)
    func bridgeDropsInvalid(message: String) async {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "B"))
        await engine.handleIncomingJSON(message)
        #expect(await drainEvents(engine) == [.lifecycle(.initializing)])
    }

    @Test("Bridge messages are bounded to 256 KiB of UTF-8, inclusive")
    func bridgeSizeLimit() async {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "B"))
        let prefix = #"{"type":"CUSTOM_MESSAGE","name":"n","payload":""#
        let suffix = #""}"#
        let limit = 256 * 1024
        let exact = prefix + String(repeating: "a", count: limit - prefix.utf8.count - suffix.utf8.count) + suffix
        #expect(exact.utf8.count == limit)
        await engine.handleIncomingJSON(exact)
        await engine.handleIncomingJSON(exact.replacingOccurrences(of: #""n""#, with: #""nn""#)) // limit + 1
        // Multi-byte payload: under the character limit but over the byte limit.
        await engine.handleIncomingJSON(prefix + String(repeating: "é", count: limit / 2) + suffix)

        let events = await drainEvents(engine)
        let tooLarge = SandboxEvent.uncaughtError(message: "Sandbox bridge message exceeds the configured size limit.", stackTrace: nil)
        #expect(events.count == 4)
        if case let .customMessage(name, payload) = events[1] {
            #expect(name == "n")
            #expect(payload.utf8.count == limit - prefix.utf8.count - suffix.utf8.count)
        } else {
            Issue.record("Expected the exact-limit message to be accepted, got \(events[1])")
        }
        #expect(Array(events[2...]) == [tooLarge, tooLarge])
    }

    // MARK: - Page-originated tool calls

    @Test("An authorized TOOL_CALL executes the tool and replies through __handleAgentResponse")
    func toolCallAuthorized() async throws {
        let (engine, recorder) = await boundEngine(configuration: SandboxConfiguration(allowedSandboxToolNames: ["Echo"]))
        let received = ScriptRecorder()
        await engine.registerTool(ClosureAgentTool(name: "Echo", description: "") { arguments in
            received.record(arguments)
            return #"{"echo":true}"#
        })
        await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"call-1","toolName":"Echo","arguments":{"k":"v"}}"#)
        #expect(await waitUntil { recorder.scripts.count == 1 })
        #expect(received.scripts == [#"{"k":"v"}"#])
        let script = try #require(recorder.scripts.first)
        #expect(script.contains(#"window.__handleAgentResponse("call-1", {"echo":true}, null);"#))
        #expect(await drainEvents(engine) == [
            .lifecycle(.initializing), .lifecycle(.ready),
            .toolCall(id: "call-1", toolName: "Echo", argumentsJSON: #"{"k":"v"}"#)
        ])
    }

    @Test("TOOL_CALL defaults: missing arguments become {}, a missing id gets a UUID, non-JSON results are quoted")
    func toolCallDefaults() async throws {
        let (engine, recorder) = await boundEngine(configuration: SandboxConfiguration(allowedSandboxToolNames: ["Plain"]))
        let received = ScriptRecorder()
        await engine.registerTool(ClosureAgentTool(name: "Plain", description: "") { arguments in
            received.record(arguments)
            return "plain </script> \u{2028} text"
        })
        await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","toolName":"Plain"}"#)
        #expect(await waitUntil { recorder.scripts.count == 1 })
        #expect(received.scripts == ["{}"])
        let events = await drainEvents(engine)
        guard case let .toolCall(id, toolName, argumentsJSON) = try #require(events.last) else {
            Issue.record("Expected a toolCall event")
            return
        }
        #expect(UUID(uuidString: id) != nil)
        #expect(toolName == "Plain")
        #expect(argumentsJSON == "{}")
        let script = try #require(recorder.scripts.first)
        // The raw result must be embedded as one JS string literal with separators escaped.
        #expect(script.contains(#""plain <\/script> \u2028 text", null);"#))
        #expect(!script.contains("\u{2028}"))
    }

    @Test("A hostile TOOL_CALL id cannot break out of the reply script")
    func toolCallIDIsEscaped() async throws {
        let (engine, recorder) = await boundEngine(configuration: SandboxConfiguration(allowedSandboxToolNames: ["Echo"]))
        await engine.registerTool(ClosureAgentTool(name: "Echo", description: "") { _ in "1" })
        await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"\"); alert(1); (\"","toolName":"Echo","arguments":{}}"#)
        #expect(await waitUntil { recorder.scripts.count == 1 })
        let script = try #require(recorder.scripts.first)
        #expect(script.contains(#"window.__handleAgentResponse("\"); alert(1); (\"", 1, null);"#))
    }

    @Test("Unregistered, unauthorized, and throwing tools surface errors and never run unauthorized code")
    func toolCallFailures() async throws {
        let (engine, recorder) = await boundEngine(configuration: SandboxConfiguration(allowedSandboxToolNames: ["Thrower"]))
        let executed = ScriptRecorder()
        await engine.registerTool(ClosureAgentTool(name: "Denied", description: "", authorizationRequirement: .readOnly) { _ in
            executed.record("Denied")
            return "1"
        })
        await engine.registerTool(ClosureAgentTool(name: "Thrower", description: "") { _ in
            throw SandboxError.timeout("tool")
        })

        await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"a","toolName":"Missing","arguments":{}}"#)
        await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"b","toolName":"Denied","arguments":{}}"#)
        await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"c","toolName":"Thrower","arguments":{}}"#)
        #expect(await waitUntil { recorder.scripts.count == 2 })
        #expect(executed.scripts.isEmpty)

        let scripts = recorder.scripts
        #expect(scripts.contains { $0.contains(#"window.__handleAgentResponse("b", null, "Tool 'Denied' is not authorized for page-originated sandbox calls.");"#) })
        #expect(scripts.contains { $0.contains(#"window.__handleAgentResponse("c", null, "#) })

        let errors = await drainEvents(engine).compactMap { event -> String? in
            if case let .uncaughtError(message, _) = event { return message }
            return nil
        }
        #expect(errors.count == 3)
        #expect(errors.contains("Tool 'Missing' is not registered."))
        #expect(errors.contains("Tool 'Denied' is not authorized for page-originated sandbox calls."))
        #expect(errors.contains { $0.hasPrefix("Tool Thrower execution failed: ") })
    }

    /// Regression test for bug SBX-1: a page could crash the host process by
    /// sending a TOOL_CALL whose `arguments` is a JSON fragment (string, number,
    /// bool, null). `JSONSerialization.data(withJSONObject:)` raises an
    /// Objective-C exception for non-container top-level values, which `try?`
    /// cannot catch.
    @Test("TOOL_CALL with non-container arguments is serialized as a JSON fragment instead of crashing the host",
          arguments: [("\"text\"", "\"text\""), ("42", "42"), ("true", "true"), ("null", "null"), ("[1,\"a\"]", "[1,\"a\"]")])
    func toolCallFragmentArguments(raw: String, expected: String) async {
        let (engine, recorder) = await boundEngine(configuration: SandboxConfiguration(allowedSandboxToolNames: ["Echo"]))
        let received = ScriptRecorder()
        await engine.registerTool(ClosureAgentTool(name: "Echo", description: "") { arguments in
            received.record(arguments)
            return "1"
        })
        await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"f","toolName":"Echo","arguments":\#(raw)}"#)
        #expect(await waitUntil { recorder.scripts.count == 1 })
        #expect(received.scripts == [expected])
        #expect(await drainEvents(engine).last == .toolCall(id: "f", toolName: "Echo", argumentsJSON: expected))
    }

    @Test("At most 32 page tool calls may be outstanding; capacity is returned when calls finish")
    func toolCallConcurrencyLimit() async {
        let (engine, recorder) = await boundEngine(configuration: SandboxConfiguration(allowedSandboxToolNames: ["Slow"]))
        let gate = Gate()
        await engine.registerTool(ClosureAgentTool(name: "Slow", description: "") { _ in
            await gate.wait()
            return "1"
        })
        for index in 0..<33 {
            await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"c\#(index)","toolName":"Slow","arguments":{}}"#)
        }
        #expect(await waitUntil { await gate.entered == 32 })
        var events = await drainEvents(engine)
        #expect(events.filter { if case .toolCall = $0 { return true } else { return false } }.count == 32)
        #expect(events.last == .uncaughtError(message: "Sandbox tool-call concurrency limit exceeded.", stackTrace: nil))
        #expect(!events.contains(.toolCall(id: "c32", toolName: "Slow", argumentsJSON: "{}")))

        await gate.open()
        #expect(await waitUntil { recorder.scripts.count == 32 })
        // Give the engine a turn so the last deferred decrement has landed.
        #expect(await waitUntil {
            await engine.handleIncomingJSON(#"{"type":"TOOL_CALL","id":"again","toolName":"Slow","arguments":{}}"#)
            return await drainEvents(engine).contains(.toolCall(id: "again", toolName: "Slow", argumentsJSON: "{}"))
        })
        #expect(await waitUntil { recorder.scripts.count >= 33 })
        events = await drainEvents(engine)
        #expect(await gate.entered >= 33)
    }

    // MARK: - Events & audit

    @Test("emitEvent delivers in order; the stream keeps only the newest 500 and finishes on deinit")
    func eventStreamBounds() async {
        var engine: SandboxEngine? = SandboxEngine(workspace: SandboxWorkspace(name: "S"))
        let stream = engine!.eventStream
        for index in 0..<600 {
            await engine!.emitEvent(.customMessage(name: "n", payload: "\(index)"))
        }
        engine = nil
        var payloads: [String] = []
        for await event in stream { // terminates only because deinit finishes the stream
            if case let .customMessage(_, payload) = event { payloads.append(payload) }
        }
        #expect(payloads == (100..<600).map(String.init))
    }

    @Test("emitAudit appends in order, bounds the snapshot to the newest 500, and feeds auditStream")
    func auditBounds() async {
        var engine: SandboxEngine? = SandboxEngine(workspace: SandboxWorkspace(name: "A"))
        let stream = engine!.auditStream
        #expect(await engine!.auditRecords().isEmpty)
        let stamp = Date(timeIntervalSince1970: 7)
        for index in 0..<501 {
            await engine!.emitAudit(SandboxAuditRecord(
                event: .customMessage(name: "a", payload: "\(index)"), outcome: .allowed, capability: nil, recordedAt: stamp
            ))
        }
        let snapshot = await engine!.auditRecords()
        #expect(snapshot.count == 500)
        #expect(snapshot.first?.event == .customMessage(name: "a", payload: "1"))
        #expect(snapshot.last?.event == .customMessage(name: "a", payload: "500"))
        engine = nil
        var streamed: [SandboxAuditRecord] = []
        for await record in stream { streamed.append(record) }
        #expect(streamed == snapshot)
    }

    @Test("checkCapability returns the policy decision and emits a matching event and audit record per scope")
    func checkCapability() async {
        let now = Date(timeIntervalSince1970: 9_000)
        let configuration = SandboxConfiguration(
            allowedPermissions: [.storage],
            capabilityGrants: [
                SandboxCapabilityGrant(permission: .storage, scope: .workspaceFile("a.txt"), expiresAt: now),
                SandboxCapabilityGrant(permission: .storage, scope: .scheme("https"))
            ]
        )
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "P"), configuration: configuration)
        #expect(await engine.checkCapability(.storage, scope: .workspaceFile("a.txt"), at: now))
        #expect(await engine.checkCapability(.storage, scope: .workspaceFile("a.txt"), at: now.addingTimeInterval(1)) == false)
        #expect(await engine.checkCapability(.storage, scope: .scheme("https"), at: now))
        #expect(await engine.checkCapability(.storage, at: now) == false) // session scope has no covering grant
        #expect(await engine.checkCapability(.camera, at: now) == false)

        let later = now.addingTimeInterval(1)
        let expectedEvents: [SandboxEvent] = [
            .capabilityDecision(permission: "storage", scope: "file:a.txt", allowed: true, timestamp: now),
            .capabilityDecision(permission: "storage", scope: "file:a.txt", allowed: false, timestamp: later),
            .capabilityDecision(permission: "storage", scope: "scheme:https", allowed: true, timestamp: now),
            .capabilityDecision(permission: "storage", scope: "session", allowed: false, timestamp: now),
            .capabilityDecision(permission: "camera", scope: "session", allowed: false, timestamp: now)
        ]
        #expect(await drainEvents(engine) == [.lifecycle(.initializing)] + expectedEvents)
        let records = await engine.auditRecords()
        #expect(records.map(\.event) == expectedEvents)
        #expect(records.map(\.outcome) == [.allowed, .denied, .allowed, .denied, .denied])
        #expect(records.map(\.capability) == [.storage, .storage, .storage, .storage, .camera])
        #expect(records.map(\.recordedAt) == [now, later, now, now, now])
    }

    // MARK: - WASM loading

    private static let wasmHeader = Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00])
    private static var wasmWorkspace: SandboxWorkspace {
        SandboxWorkspace(name: "W", files: [SandboxFile(path: "mod/a.wasm", data: wasmHeader)])
    }

    @Test("loadWasmModule evaluates a loader for the validated sandbox:// path and audits success")
    func loadWasmSuccess() async throws {
        let (engine, recorder) = await boundEngine(workspace: Self.wasmWorkspace)
        try await engine.loadWasmModule(SandboxWasmModule(path: "/mod/a.wasm"))
        let script = try #require(recorder.scripts.first)
        #expect(recorder.scripts.count == 1)
        #expect(script.contains(#"fetch("sandbox:\/\/app\/mod\/a.wasm")"#))
        #expect(script.contains("WebAssembly.compile(bytes)"))
        let loaded = SandboxEvent.customMessage(name: "wasm-loaded", payload: "mod/a.wasm")
        #expect(await drainEvents(engine).last == loaded)
        let records = await engine.auditRecords()
        #expect(records.count == 1)
        #expect(records.first?.event == loaded)
        #expect(records.first?.outcome == .allowed)
        #expect(records.first?.capability == nil)
    }

    @Test("loadWasmModule rejects invalid modules before evaluation and audits the rejection")
    func loadWasmRejected() async {
        let (engine, recorder) = await boundEngine(workspace: Self.wasmWorkspace)
        await #expect(throws: SandboxWasmError.moduleNotFound("nope.wasm")) {
            try await engine.loadWasmModule(SandboxWasmModule(path: "nope.wasm"))
        }
        await #expect(throws: SandboxWasmError.invalidPath("../a.wasm")) {
            try await engine.loadWasmModule(SandboxWasmModule(path: "../a.wasm"))
        }
        #expect(recorder.scripts.isEmpty)
        let expected: [SandboxEvent] = [
            .uncaughtError(message: "WASM module rejected: WebAssembly module not found in the sandbox workspace: nope.wasm", stackTrace: nil),
            .uncaughtError(message: "WASM module rejected: Invalid WebAssembly module path: ../a.wasm", stackTrace: nil)
        ]
        #expect(Array(await drainEvents(engine).suffix(2)) == expected)
        let records = await engine.auditRecords()
        #expect(records.map(\.event) == expected)
        #expect(records.map(\.outcome) == [.error, .error])

        let disabled = SandboxEngine(workspace: Self.wasmWorkspace, configuration: SandboxConfiguration(enableWebAssembly: false))
        await #expect(throws: SandboxWasmError.webAssemblyDisabled) {
            try await disabled.loadWasmModule(SandboxWasmModule(path: "mod/a.wasm"))
        }
        #expect(await disabled.auditRecords().map(\.outcome) == [.error])
    }

    @Test("loadWasmModule audits evaluator failures, an unbound engine, and honors cancellation")
    func loadWasmFailures() async {
        let failing = SandboxEngine(workspace: Self.wasmWorkspace)
        await failing.bindEvaluator { _ in throw EvaluatorFailure() }
        await #expect(throws: EvaluatorFailure.self) {
            try await failing.loadWasmModule(SandboxWasmModule(path: "mod/a.wasm"))
        }
        var records = await failing.auditRecords()
        #expect(records.count == 1)
        #expect(records.first?.outcome == .error)
        if case let .uncaughtError(message, _)? = records.first?.event {
            #expect(message.hasPrefix("WASM module load failed: "))
        } else {
            Issue.record("Expected an uncaughtError audit event")
        }

        let unbound = SandboxEngine(workspace: Self.wasmWorkspace)
        await #expect(throws: SandboxError.engineDeallocated) {
            try await unbound.loadWasmModule(SandboxWasmModule(path: "mod/a.wasm"))
        }
        records = await unbound.auditRecords()
        #expect(records.map(\.outcome) == [.error])

        let (engine, recorder) = await boundEngine(workspace: Self.wasmWorkspace)
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            try await engine.loadWasmModule(SandboxWasmModule(path: "mod/a.wasm"))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(recorder.scripts.isEmpty)
        #expect(await engine.auditRecords().isEmpty)
    }

    // MARK: - InProcessWebKitExecutionProvider

    @Test("Provider discloses in-process isolation and returns measured results")
    func providerSuccess() async throws {
        let (engine, recorder) = await boundEngine(configuration: SandboxConfiguration(allowedPermissions: [.network]), result: "héllo")
        let provider = InProcessWebKitExecutionProvider(engine: engine)
        #expect(provider.isolationLevel == .inProcessWebKit)
        #expect(provider.isNetworkDependent == false)
        let existential: any SandboxExecutionProvider = provider
        #expect(existential.isolationLevel == .inProcessWebKit)

        let result = try await existential.execute(SandboxExecutionRequest(script: "1+1"))
        #expect(result.output == "héllo")
        #expect(result.isolationLevel == .inProcessWebKit)
        #expect(result.networkAccessPermitted)
        #expect(result.duration >= 0 && result.duration < 5)
        #expect(result.resourceUsage.outputBytes == 6)
        #expect(result.resourceUsage.duration == result.duration)

        let timed = try await provider.execute(SandboxExecutionRequest(script: "2", timeout: 5))
        #expect(timed.output == "héllo")
        #expect(recorder.scripts == ["1+1", "2"])

        let (offlineEngine, _) = await boundEngine()
        let offline = try await InProcessWebKitExecutionProvider(engine: offlineEngine).execute(SandboxExecutionRequest(script: "1"))
        #expect(offline.networkAccessPermitted == false)
    }

    @Test("Provider rejects empty scripts and non-positive or non-finite timeouts without evaluating")
    func providerInvalidRequests() async {
        let (engine, recorder) = await boundEngine()
        let provider = InProcessWebKitExecutionProvider(engine: engine)
        for script in ["", "   ", "\n\t "] {
            await #expect(throws: SandboxError.invalidExecutionRequest("Script must not be empty.")) {
                try await provider.execute(SandboxExecutionRequest(script: script))
            }
        }
        // Regression for bug SBX-3: NaN/infinite timeouts previously passed the
        // `timeout <= 0` guard and trapped inside `Duration.seconds(_:)`.
        for timeout in [0, -1, -Double.infinity, Double.nan, Double.infinity] {
            await #expect(throws: SandboxError.invalidExecutionRequest("Timeout must be greater than zero.")) {
                try await provider.execute(SandboxExecutionRequest(script: "1", timeout: timeout))
            }
        }
        #expect(recorder.scripts.isEmpty)
    }

    @Test("Provider propagates an unbound engine, evaluator errors, and prior cancellation")
    func providerErrors() async {
        let unbound = InProcessWebKitExecutionProvider(engine: SandboxEngine(workspace: SandboxWorkspace(name: "U")))
        await #expect(throws: SandboxError.engineDeallocated) { try await unbound.execute(SandboxExecutionRequest(script: "1")) }
        await #expect(throws: SandboxError.engineDeallocated) { try await unbound.execute(SandboxExecutionRequest(script: "1", timeout: 1)) }

        let failing = SandboxEngine(workspace: SandboxWorkspace(name: "F"))
        await failing.bindEvaluator { _ in throw EvaluatorFailure() }
        let failingProvider = InProcessWebKitExecutionProvider(engine: failing)
        await #expect(throws: EvaluatorFailure.self) { try await failingProvider.execute(SandboxExecutionRequest(script: "1")) }
        await #expect(throws: EvaluatorFailure.self) { try await failingProvider.execute(SandboxExecutionRequest(script: "1", timeout: 2)) }

        let (engine, recorder) = await boundEngine()
        let provider = InProcessWebKitExecutionProvider(engine: engine)
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await provider.execute(SandboxExecutionRequest(script: "1", timeout: 1))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(recorder.scripts.isEmpty)
    }

    @Test("Provider timeout fires for a cancellable evaluator")
    func providerTimeoutCancellable() async {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "T"))
        await engine.bindEvaluator { _ in
            try await Task.sleep(for: .seconds(30))
            return "late"
        }
        let provider = InProcessWebKitExecutionProvider(engine: engine)
        let start = ContinuousClock.now
        await #expect(throws: SandboxError.timeout("script execution")) {
            try await provider.execute(SandboxExecutionRequest(script: "spin()", timeout: 0.1))
        }
        #expect(start.duration(to: .now) < .seconds(10))
    }

    /// Regression test for bug SBX-2: WebKit's `evaluateJavaScript` does not
    /// observe Swift task cancellation, so the timeout must not wait for the
    /// evaluator to return before surfacing `SandboxError.timeout`.
    @Test("Provider timeout is enforced even when the evaluator ignores cancellation")
    func providerTimeoutNonCancellable() async {
        let engine = SandboxEngine(workspace: SandboxWorkspace(name: "T"))
        await engine.bindEvaluator { _ in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + 4) { continuation.resume() }
            }
            return "late"
        }
        let provider = InProcessWebKitExecutionProvider(engine: engine)
        let start = ContinuousClock.now
        await #expect(throws: SandboxError.timeout("script execution")) {
            try await provider.execute(SandboxExecutionRequest(script: "while(true){}", timeout: 0.2))
        }
        #expect(start.duration(to: .now) < .seconds(2))
    }
}
