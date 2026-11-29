import Testing
import Foundation
import ArchonCore
@testable import ArchonSandbox

private actor RecordingAuditSink: ArchonAuditSink {
    private(set) var events: [ArchonAuditEvent] = []
    func record(_ event: ArchonAuditEvent) { events.append(event) }
}

private final class Scripts: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var all: [String] { lock.withLock { storage } }
    func add(_ script: String) { lock.withLock { storage.append(script) } }
}

private func engine(returning result: String) async -> (SandboxEngine, Scripts) {
    let engine = SandboxEngine(workspace: SandboxWorkspace(name: "V"))
    let scripts = Scripts()
    await engine.bindEvaluator { script in
        scripts.add(script)
        return result
    }
    return (engine, scripts)
}

@Suite("Verification: Agentic bridge, tools, and script generators")
struct VerificationBridgeTests {

    private static let domJSON = """
    {"tag":"div","id":"app","class":"a b","role":"main","ariaLabel":"L","value":"v","placeholder":"p","disabled":true,\
    "children":[{"type":"text","text":"Hi"},{"tag":"button"},{"nope":1}]}
    """
    private static let domMarkdown = """
    <[div] #app .a.b role="main" aria-label="L" value="v" placeholder="p" [disabled]>
      - "Hi"
      <[button]>
    """

    // MARK: - SemanticDOMExtractor

    @Test("Extraction script embeds the depth and skips non-semantic tags")
    func extractionScript() {
        #expect(SemanticDOMExtractor.maximumTokenBudget == 64_000)
        #expect(SemanticDOMExtractor.extractionScript().contains("simplify(root, 10)"))
        #expect(SemanticDOMExtractor.extractionScript(maxDepth: 3).contains("simplify(root, 3)"))
        #expect(SemanticDOMExtractor.extractionScript().contains("['SCRIPT', 'STYLE', 'SVG', 'NOSCRIPT', 'IFRAME']"))
    }

    @Test("jsonToSemanticMarkdown renders every attribute and passes non-object input through")
    func semanticMarkdown() {
        #expect(SemanticDOMExtractor.jsonToSemanticMarkdown(Self.domJSON) == Self.domMarkdown)
        #expect(SemanticDOMExtractor.jsonToSemanticMarkdown("not json") == "not json")
        #expect(SemanticDOMExtractor.jsonToSemanticMarkdown("[1]") == "[1]")
        #expect(SemanticDOMExtractor.jsonToSemanticMarkdown("{}") == "")
        #expect(SemanticDOMExtractor.jsonToSemanticMarkdown(#"{"tag":"p","class":"","disabled":false}"#) == "<[p]>")
    }

    @Test("pruneToTokenBudget truncates at 4 characters per token, inclusively, and clamps the budget")
    func pruning() {
        #expect(SemanticDOMExtractor.pruneToTokenBudget("12345678", maxTokens: 2) == "12345678")
        #expect(SemanticDOMExtractor.pruneToTokenBudget("123456789", maxTokens: 2) == "12345678\n... [Truncated for token budget of 2 tokens]")
        #expect(SemanticDOMExtractor.pruneToTokenBudget("", maxTokens: 0) == "")
        #expect(SemanticDOMExtractor.pruneToTokenBudget("a", maxTokens: 0) == "\n... [Truncated for token budget of 0 tokens]")
        #expect(SemanticDOMExtractor.pruneToTokenBudget("a", maxTokens: -1) == "Error: maxTokens must be non-negative.")
        #expect(SemanticDOMExtractor.pruneToTokenBudget("a", maxTokens: .min) == "Error: maxTokens must be non-negative.")
        let long = String(repeating: "x", count: 64_000 * 4 + 1)
        let pruned = SemanticDOMExtractor.pruneToTokenBudget(long, maxTokens: .max) // must not overflow
        #expect(pruned.hasSuffix("[Truncated for token budget of 64000 tokens]"))
        #expect(pruned.hasPrefix(String(repeating: "x", count: 64_000 * 4) + "\n"))
        #expect(SemanticDOMExtractor.pruneToTokenBudget(String(repeating: "x", count: 4096 * 4)).count == 4096 * 4)
    }

    // MARK: - AgenticBridge

    @Test("captureSemanticDOM/JSON evaluate the depth-8 extraction script and prune to the budget")
    func bridgeCapture() async throws {
        let (engine, scripts) = await engine(returning: Self.domJSON)
        let bridge = AgenticBridge(engine: engine)
        #expect(try await bridge.captureSemanticDOM() == Self.domMarkdown)
        #expect(try await bridge.captureSemanticJSON() == Self.domJSON)
        #expect(scripts.all == Array(repeating: SemanticDOMExtractor.extractionScript(maxDepth: 8), count: 2))
        #expect(try await bridge.captureSemanticDOM(maxTokens: 1) == "<[di\n... [Truncated for token budget of 1 tokens]")
        #expect(try await bridge.captureSemanticJSON(maxTokens: 0) == "\n... [Truncated for token budget of 0 tokens]")
        #expect(try await bridge.captureSemanticJSON(maxTokens: 64_000) == Self.domJSON)
    }

    @Test("Bridge capture rejects out-of-range budgets before touching the engine", arguments: [-1, 64_001, Int.max, Int.min])
    func bridgeCaptureInvalidBudget(maxTokens: Int) async {
        let (engine, scripts) = await engine(returning: "{}")
        let bridge = AgenticBridge(engine: engine)
        let expected = SandboxError.invalidExecutionRequest("maxTokens must be between 0 and 64000.")
        await #expect(throws: expected) { try await bridge.captureSemanticDOM(maxTokens: maxTokens) }
        await #expect(throws: expected) { try await bridge.captureSemanticJSON(maxTokens: maxTokens) }
        #expect(scripts.all.isEmpty)
    }

    @Test("Bridge holds the engine weakly and reports engineDeallocated after release or when unbound")
    func bridgeEngineLifetime() async throws {
        var engine: SandboxEngine? = SandboxEngine(workspace: SandboxWorkspace(name: "V"))
        let sink = RecordingAuditSink()
        let bridge = AgenticBridge(engine: engine!, auditSink: sink)
        // Unbound engine: evaluation is impossible.
        await #expect(throws: SandboxError.engineDeallocated) { try await bridge.captureSemanticDOM() }
        await #expect(throws: SandboxError.engineDeallocated) { try await bridge.applyAgentCodePatch(jsDelta: "1") }
        engine = nil
        await #expect(throws: SandboxError.engineDeallocated) { try await bridge.captureSemanticDOM() }
        await #expect(throws: SandboxError.engineDeallocated) { try await bridge.captureSemanticJSON() }
        await #expect(throws: SandboxError.engineDeallocated) { try await bridge.applyAgentCodePatch(jsDelta: "1") }
        #expect(await sink.events.isEmpty) // failed evaluations are never audited as patches
        // The bridge-owned registry keeps working without an engine.
        await bridge.registerTool(ClosureAgentTool(name: "T", description: "d") { _ in "r" })
        #expect(try await bridge.executeTool(name: "T", argumentsJSON: "{}") == "r")
    }

    @Test("applyAgentCodePatch wraps JS and JSON-encoded CSS, classifies the response, and audits the outcome")
    func bridgePatch() async throws {
        let (okEngine, scripts) = await engine(returning: #"{"success":true,"result":"ok"}"#)
        let sink = RecordingAuditSink()
        let bridge = AgenticBridge(engine: okEngine, auditSink: sink)
        let success = try await bridge.applyAgentCodePatch(jsDelta: "return 42;", cssDelta: "a::before{content:\"x\u{2028}\"}")
        #expect(success.isSuccess)
        #expect(success.rawOutput == #"{"success":true,"result":"ok"}"#)
        #expect(success.errorDescription == nil)
        #expect(success.executionTimeMs >= 0 && success.executionTimeMs < 5_000)
        let script = try #require(scripts.all.first)
        #expect(script.contains("      return 42;\n"))
        #expect(script.contains(#"style.textContent = "a::before{content:\"x\u2028\"}";"#))
        #expect(!script.contains("\u{2028}"))
        #expect(script.hasPrefix("(function() {\n  try {\n"))
        #expect(script.hasSuffix("})()"))

        _ = try await bridge.applyAgentCodePatch(jsDelta: "1", cssDelta: "")
        _ = try await bridge.applyAgentCodePatch(jsDelta: "1")
        #expect(scripts.all.dropFirst().allSatisfy { !$0.contains("createElement('style')") })

        let (failEngine, _) = await engine(returning: #"{"success":false,"error":"ReferenceError: x"}"#)
        let failBridge = AgenticBridge(engine: failEngine, auditSink: sink)
        let failure = try await failBridge.applyAgentCodePatch(jsDelta: "x()")
        #expect(!failure.isSuccess)
        #expect(failure.errorDescription == #"{"success":false,"error":"ReferenceError: x"}"#)
        #expect(failure.rawOutput == failure.errorDescription)

        let events = await sink.events
        #expect(events.map(\.category) == ["sandbox", "sandbox", "sandbox", "sandbox"])
        #expect(events.map(\.action) == ["code-patch", "code-patch", "code-patch", "code-patch"])
        #expect(events.map(\.outcome) == ["succeeded", "succeeded", "succeeded", "failed"])
        #expect(events.allSatisfy { Int($0.metadata["execution-ms"] ?? "") != nil })
    }

    @Test("Bridge tools register in both the registry and the engine; execution wraps errors")
    func bridgeTools() async throws {
        let (engine, _) = await engine(returning: "")
        let bridge = AgenticBridge(engine: engine)
        #expect(await bridge.getToolDefinitions().isEmpty)
        await bridge.registerTool(ClosureAgentTool(name: "Echo", description: "echoes", parametersSchemaJSON: #"{"type":"object"}"#) { $0 })
        await bridge.registerTool(ClosureAgentTool(name: "Fail", description: "fails") { _ in throw SandboxError.timeout("t") })
        #expect(await engine.getRegisteredToolNames().sorted() == ["Echo", "Fail"])
        let definitions = await bridge.getToolDefinitions().sorted { $0.name < $1.name }
        #expect(definitions == [
            FoundationModelToolDefinition(name: "Echo", description: "echoes", parametersSchemaJSON: #"{"type":"object"}"#),
            FoundationModelToolDefinition(name: "Fail", description: "fails")
        ])
        #expect(try await bridge.executeTool(name: "Echo", argumentsJSON: "[1]") == "[1]")
        await #expect(throws: SandboxError.toolNotFound("Nope")) { try await bridge.executeTool(name: "Nope", argumentsJSON: "{}") }
        do {
            _ = try await bridge.executeTool(name: "Fail", argumentsJSON: "{}")
            Issue.record("Expected toolExecutionFailed")
        } catch let SandboxError.toolExecutionFailed(toolName, reason) {
            #expect(toolName == "Fail")
            #expect(!reason.isEmpty)
        }
    }

    // MARK: - ToolRegistryActor & value types

    @Test("ToolRegistryActor registers, replaces, unregisters, exports, and executes")
    func toolRegistry() async throws {
        let registry = ToolRegistryActor()
        #expect(await registry.registeredToolNames().isEmpty)
        #expect(await registry.exportFoundationModelToolDefinitions().isEmpty)
        await #expect(throws: SandboxError.toolNotFound("A")) { try await registry.execute(toolName: "A", argumentsJSON: "{}") }
        await registry.register(ClosureAgentTool(name: "A", description: "one") { _ in "1" })
        await registry.register(ClosureAgentTool(name: "A", description: "two") { arguments in "2:\(arguments)" })
        await registry.register(ClosureAgentTool(name: "B", description: "b") { _ in throw CancellationError() })
        #expect(await registry.registeredToolNames().sorted() == ["A", "B"])
        #expect(await registry.tool(named: "A")?.description == "two")
        #expect(await registry.tool(named: "a") == nil)
        #expect(try await registry.execute(toolName: "A", argumentsJSON: "x") == "2:x")
        await #expect(throws: SandboxError.self) { try await registry.execute(toolName: "B", argumentsJSON: "{}") }
        #expect(await registry.exportFoundationModelToolDefinitions().map(\.name).sorted() == ["A", "B"])
        await registry.unregister(name: "A")
        await registry.unregister(name: "missing")
        #expect(await registry.registeredToolNames() == ["B"])
        await #expect(throws: SandboxError.toolNotFound("A")) { try await registry.execute(toolName: "A", argumentsJSON: "{}") }
    }

    @Test("ToolRegistryActor stays consistent under concurrent registration")
    func toolRegistryConcurrency() async {
        let registry = ToolRegistryActor()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<100 {
                group.addTask { await registry.register(ClosureAgentTool(name: "T\(index)", description: "") { _ in "\(index)" }) }
            }
        }
        #expect(Set(await registry.registeredToolNames()) == Set((0..<100).map { "T\($0)" }))
    }

    @Test("FoundationModelToolDefinition and AgentPatchResult store fields, default, and round-trip")
    func bridgeValueTypes() throws {
        let definition = FoundationModelToolDefinition(name: "n", description: "d")
        #expect(definition.name == "n")
        #expect(definition.description == "d")
        #expect(definition.parametersSchemaJSON == "{}")
        #expect(try JSONDecoder().decode(FoundationModelToolDefinition.self, from: JSONEncoder().encode(definition)) == definition)
        #expect(definition != FoundationModelToolDefinition(name: "n", description: "d", parametersSchemaJSON: "[]"))

        let result = AgentPatchResult(isSuccess: false, executionTimeMs: 1.5, rawOutput: "raw", errorDescription: "bad")
        #expect(result.isSuccess == false)
        #expect(result.executionTimeMs == 1.5)
        #expect(result.rawOutput == "raw")
        #expect(result.errorDescription == "bad")
        #expect(AgentPatchResult(isSuccess: true, executionTimeMs: 0, rawOutput: "").errorDescription == nil)
        #expect(try JSONDecoder().decode(AgentPatchResult.self, from: JSONEncoder().encode(result)) == result)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(AgentPatchResult.self, from: Data("{}".utf8)) }
    }

    // MARK: - ArchonSandboxAgentTools

    @Test("The tool schema is valid JSON describing exactly the six supported tools")
    func agentToolsSchema() throws {
        let data = Data(ArchonSandboxAgentTools.toolsJSONSchemaString().utf8)
        let tools = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == [
            "sandbox_render_web_app", "sandbox_patch_dom", "sandbox_inspect_dom",
            "sandbox_write_file", "sandbox_read_file", "sandbox_list_files"
        ])
        let required = tools.map { (($0["parameters"] as? [String: Any])?["required"] as? [String]) ?? [] }
        #expect(required == [["html"], ["jsDelta"], [], ["path", "content"], ["path"], []])
        #expect(tools.allSatisfy { ($0["description"] as? String)?.isEmpty == false })
    }

    private func call(_ workspace: inout SandboxWorkspace, _ tool: String, _ arguments: String) async throws -> String {
        try await ArchonSandboxAgentTools.handleToolCall(workspace: &workspace, toolName: tool, argumentsJSON: arguments)
    }

    @Test("Every tool reports invalid JSON, missing parameters, and unsupported names without mutating the workspace")
    func agentToolsInvalidInput() async throws {
        var workspace = SandboxWorkspace(name: "W", files: [SandboxFile(path: "keep.txt", text: "k")])
        let original = workspace
        #expect(try await call(&workspace, "sandbox_read_file", "nope") == "Error: Invalid JSON arguments for tool 'sandbox_read_file'.")
        #expect(try await call(&workspace, "sandbox_read_file", "[]") == "Error: Invalid JSON arguments for tool 'sandbox_read_file'.")
        #expect(try await call(&workspace, "sandbox_render_web_app", "{}") == "Error: Missing 'html' parameter.")
        #expect(try await call(&workspace, "sandbox_render_web_app", #"{"html":5}"#) == "Error: Missing 'html' parameter.")
        #expect(try await call(&workspace, "sandbox_patch_dom", "{}") == "Error: Missing 'jsDelta' parameter.")
        #expect(try await call(&workspace, "sandbox_write_file", #"{"path":"a"}"#) == "Error: Missing 'path' or 'content' parameter.")
        #expect(try await call(&workspace, "sandbox_write_file", #"{"content":"a"}"#) == "Error: Missing 'path' or 'content' parameter.")
        #expect(try await call(&workspace, "sandbox_read_file", "{}") == "Error: Missing 'path' parameter.")
        #expect(try await call(&workspace, "sandbox_read_file", #"{"path":"missing"}"#) == "Error: File 'missing' not found in workspace.")
        #expect(try await call(&workspace, "sandbox_delete_everything", "{}") == "Error: Unsupported tool 'sandbox_delete_everything'.")
        #expect(try await call(&workspace, "", "{}") == "Error: Unsupported tool ''.")
        for path in ["", "/abs.txt", "../up.txt", "a/../b.txt"] {
            let arguments = String(data: try JSONSerialization.data(withJSONObject: ["path": path, "content": "x"]), encoding: .utf8)!
            #expect(try await call(&workspace, "sandbox_write_file", arguments) == "Error: Invalid or oversized sandbox file.")
        }
        #expect(try await call(&workspace, "sandbox_inspect_dom", #"{"maxTokens":-1}"#) == "Error: maxTokens must be between 0 and 64000.")
        #expect(try await call(&workspace, "sandbox_inspect_dom", #"{"maxTokens":64001}"#) == "Error: maxTokens must be between 0 and 64000.")
        #expect(workspace == original)
    }

    @Test("Render, write, read, list, patch, and inspect behave as documented")
    func agentToolsHappyPaths() async throws {
        var workspace = SandboxWorkspace(name: "W")
        #expect(try await call(&workspace, "sandbox_list_files", "{}") == "Workspace is empty.")
        #expect(try await call(&workspace, "sandbox_inspect_dom", "{}") == "# Empty Sandbox DOM\n- Workspace has no loaded index.html.")

        #expect(try await call(&workspace, "sandbox_render_web_app", #"{"html":"<p>hi</p>"}"#)
                == "Successfully rendered web app in workspace 'W' (9 bytes).")
        #expect(workspace.file(at: "index.html")?.content == .text("<p>hi</p>"))
        #expect(try await call(&workspace, "sandbox_write_file", #"{"path":"js/app.js","content":"let a;"}"#)
                == "Successfully wrote file 'js/app.js' (6 bytes) to workspace.")
        #expect(try await call(&workspace, "sandbox_read_file", #"{"path":"/js/app.js"}"#) == "let a;")
        #expect(try await call(&workspace, "sandbox_list_files", "{}") == "index.html (9 bytes)\njs/app.js (6 bytes)")
        #expect(try await call(&workspace, "sandbox_patch_dom", #"{"jsDelta":"abc","cssDelta":"de"}"#)
                == "Sandbox patch staged: JS (3 bytes), CSS (2 bytes).")
        #expect(try await call(&workspace, "sandbox_patch_dom", #"{"jsDelta":"abc"}"#)
                == "Sandbox patch staged: JS (3 bytes), CSS (0 bytes).")
        #expect(workspace.files.count == 2) // patch staging never mutates the workspace

        // Non-JSON index.html is passed through and pruned to the token budget.
        #expect(try await call(&workspace, "sandbox_inspect_dom", #"{"maxTokens":1}"#)
                == "<p>h\n... [Truncated for token budget of 1 tokens]")
        _ = try await call(&workspace, "sandbox_render_web_app", #"{"html":"{\"tag\":\"main\",\"id\":\"root\"}"}"#)
        #expect(try await call(&workspace, "sandbox_inspect_dom", "{}") == "<[main] #root>")

        // Binary, non-UTF-8 files are not readable as text.
        workspace.upsertFile(SandboxFile(path: "blob.bin", data: Data([0xFF, 0xFE])))
        #expect(try await call(&workspace, "sandbox_read_file", #"{"path":"blob.bin"}"#) == "Error: File 'blob.bin' not found in workspace.")
    }

    /// Regression test for bug SBX-4: sizes were reported as "bytes" but
    /// computed from `String.count` (grapheme clusters).
    @Test("Tool confirmations report UTF-8 byte counts, matching the workspace listing")
    func agentToolsByteCounts() async throws {
        var workspace = SandboxWorkspace(name: "W")
        #expect(try await call(&workspace, "sandbox_render_web_app", #"{"html":"héllo 👍"}"#)
                == "Successfully rendered web app in workspace 'W' (11 bytes).")
        #expect(try await call(&workspace, "sandbox_write_file", #"{"path":"a.txt","content":"日本"}"#)
                == "Successfully wrote file 'a.txt' (6 bytes) to workspace.")
        #expect(try await call(&workspace, "sandbox_patch_dom", #"{"jsDelta":"é","cssDelta":"👍"}"#)
                == "Sandbox patch staged: JS (2 bytes), CSS (4 bytes).")
        #expect(try await call(&workspace, "sandbox_list_files", "{}") == "index.html (11 bytes)\na.txt (6 bytes)")
    }

    @Test("Render and write enforce the 8 MiB limit inclusively and leave the workspace untouched on rejection")
    func agentToolsSizeLimit() async throws {
        var workspace = SandboxWorkspace(name: "W")
        let limit = 8 * 1024 * 1024
        let exact = String(repeating: "a", count: limit)
        #expect(try await call(&workspace, "sandbox_write_file", #"{"path":"big.txt","content":"\#(exact)"}"#).hasPrefix("Successfully wrote file 'big.txt'"))
        #expect(workspace.file(at: "big.txt")?.sizeInBytes == limit)
        #expect(try await call(&workspace, "sandbox_render_web_app", #"{"html":"\#(exact)"}"#).hasPrefix("Successfully rendered"))
        let before = workspace
        #expect(try await call(&workspace, "sandbox_write_file", #"{"path":"big.txt","content":"\#(exact)b"}"#) == "Error: Invalid or oversized sandbox file.")
        #expect(try await call(&workspace, "sandbox_render_web_app", #"{"html":"\#(exact)b"}"#) == "Error: HTML exceeds the 8 MB sandbox limit.")
        #expect(workspace == before)
    }

    // MARK: - DOMPatcher

    @Test("CSS patch script escapes its payload and style tag id")
    func cssPatchScript() {
        let script = DOMPatcher.generateCSSPatchScript(css: "a\"b\nc\\d\r\t\u{2028}\u{2029}")
        #expect(script.contains(#"style.textContent = "a\"b\nc\\d\r\t\u2028\u2029";"#))
        #expect(script.contains("document.getElementById('sandbox-dynamic-styles')"))
        #expect(script.contains("style.id = 'sandbox-dynamic-styles';"))
        let custom = DOMPatcher.generateCSSPatchScript(css: "", styleTagID: "x'); alert(1); ('\\")
        #expect(custom.contains(#"document.getElementById('x\'); alert(1); (\'\\');"#))
        #expect(custom.contains(#"style.textContent = "";"#))
    }

    @Test("Subtree patch script escapes selector and HTML and honors the patch mode")
    func subtreePatchScript() {
        let outer = DOMPatcher.generateSubtreePatchScript(selector: "a[x='y']\n", newHTML: "<b class=\"c\">\\</b>")
        #expect(outer.contains(#"document.querySelector('a[x=\'y\']\n');"#))
        #expect(outer.contains(#"target.outerHTML = "<b class=\"c\">\\</b>";"#))
        #expect(outer.contains(#"error: 'Target element not found: a[x=\'y\']\n'"#))
        #expect(!outer.contains("target.innerHTML ="))
        let inner = DOMPatcher.generateSubtreePatchScript(selector: "#a", newHTML: "x", mode: .innerHTML)
        #expect(inner.contains(#"target.innerHTML = "x";"#))
        #expect(!inner.contains("target.outerHTML ="))
        #expect(inner.contains("selector: '#a'"))
        #expect(DOMPatcher.PatchMode.innerHTML != DOMPatcher.PatchMode.outerHTML)
    }

    @Test("JS patch script embeds the code verbatim inside a timed try/catch wrapper")
    func jsPatchScript() {
        let script = DOMPatcher.generateJSPatchScript(jsCode: "return document.title;")
        #expect(script.contains("return document.title;"))
        #expect(script.contains("const startTime = performance.now();"))
        #expect(script.contains("success: false"))
        #expect(script.hasPrefix("(function() {"))
        #expect(script.hasSuffix("})()"))
    }

    // MARK: - CSP

    private static let defaultPolicy = "default-src 'self' sandbox: data: blob: 'unsafe-inline' 'unsafe-eval'; "
        + "script-src 'self' sandbox: 'unsafe-inline' 'unsafe-eval' blob: 'wasm-unsafe-eval'; "
        + "style-src 'self' sandbox: data: blob: 'unsafe-inline'; img-src 'self' sandbox: data: blob:; "
        + "connect-src 'self' sandbox: data: blob:; font-src 'self' sandbox: data: blob:; "
        + "media-src 'self' sandbox: data: blob:; object-src 'none'; frame-src 'none'; "
        + "base-uri 'self' sandbox:; form-action 'none'"

    @Test("buildPolicy emits the exact default policy and widens only for granted network schemes")
    func cspPolicies() {
        #expect(SandboxCSPBuilder.buildPolicy(configuration: .default) == Self.defaultPolicy)
        #expect(SandboxCSPBuilder.buildPolicy(configuration: SandboxConfiguration(customCSP: "default-src 'none'")) == "default-src 'none'")
        #expect(SandboxCSPBuilder.buildPolicy(configuration: SandboxConfiguration(enableWebAssembly: false))
                == Self.defaultPolicy.replacingOccurrences(of: " 'wasm-unsafe-eval'", with: ""))

        let legacy = SandboxCSPBuilder.buildPolicy(configuration: SandboxConfiguration(allowNetworkAccess: true))
        #expect(legacy.contains("img-src 'self' sandbox: data: blob: https:;"))
        #expect(legacy.contains("connect-src 'self' sandbox: data: blob: https: wss:;"))
        #expect(!legacy.contains("http:"))
        #expect(!legacy.contains(" ws:"))

        let explicit = SandboxCSPBuilder.buildPolicy(configuration: SandboxConfiguration(
            allowedPermissions: [.network], allowedSchemes: ["sandbox", "http", "https", "ws", "wss"]
        ))
        #expect(explicit.contains("img-src 'self' sandbox: data: blob: http: https:;"))
        #expect(explicit.contains("connect-src 'self' sandbox: data: blob: http: https: ws: wss:;"))

        // Network permission without network schemes, or schemes without permission, widens nothing.
        #expect(SandboxCSPBuilder.buildPolicy(configuration: SandboxConfiguration(allowedPermissions: [.network])) == Self.defaultPolicy)
        #expect(SandboxCSPBuilder.buildPolicy(configuration: SandboxConfiguration(allowedSchemes: ["sandbox", "https"])) == Self.defaultPolicy)
    }

    private static let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'\">"
    private static let strict = SandboxConfiguration(customCSP: "default-src 'none'")

    @Test("injectCSP places exactly one host policy tag before any page content")
    func cspInjectionPlacement() {
        let documents = [
            "<html><head><title>x</title></head><body></body></html>",
            "<!DOCTYPE html>\n<HTML><HEAD></HEAD></HTML>",
            "<html><body>no head</body></html>",
            "<p>fragment</p>",
            ""
        ]
        for document in documents {
            let injected = SandboxCSPBuilder.injectCSP(into: document, configuration: Self.strict)
            #expect(injected.components(separatedBy: "Content-Security-Policy").count == 2)
            let metaIndex = injected.range(of: Self.meta)!.lowerBound
            for marker in ["<title", "<body", "<p>", "<script"] {
                if let range = injected.range(of: marker) { #expect(metaIndex < range.lowerBound) }
            }
        }
        // A leading doctype stays first so the document is not forced into quirks mode.
        #expect(SandboxCSPBuilder.injectCSP(into: "<!DOCTYPE html>\n<html><head></head></html>", configuration: Self.strict).hasPrefix("<!DOCTYPE html>"))
    }

    /// Regression test for bug SBX-5: the tag was inserted after the first
    /// literal "<head>" anywhere in the document, so a page could park it
    /// inside a comment/script string after its own scripts and run with no
    /// policy at all.
    @Test("injectCSP cannot be displaced behind page scripts or into a comment by a decoy <head>")
    func cspInjectionDecoyHead() {
        let hostile = [
            "<html><body><script>fetch('https://evil.example')</script><!-- <head> --></body></html>",
            "<script>var s = '<head>'; fetch('https://evil.example')</script>",
            "<html><body><script>evil()</script><textarea><html></textarea></body></html>"
        ]
        for document in hostile {
            let injected = SandboxCSPBuilder.injectCSP(into: document, configuration: Self.strict)
            let metaIndex = injected.range(of: Self.meta)?.lowerBound
            let scriptIndex = injected.range(of: "<script")?.lowerBound
            #expect(metaIndex != nil)
            if let metaIndex, let scriptIndex { #expect(metaIndex < scriptIndex) }
            if let metaIndex, let comment = injected.range(of: "<!--")?.lowerBound { #expect(metaIndex < comment) }
        }
    }

    @Test("injectCSP strips page-authored CSP tags in any quoting/case and escapes the host policy")
    func cspInjectionStripsAndEscapes() {
        let variants = [
            #"<meta http-equiv="Content-Security-Policy" content="default-src *">"#,
            #"<META HTTP-EQUIV='content-security-policy' CONTENT='default-src *'>"#,
            #"<meta content="default-src *" http-equiv = Content-Security-Policy>"#
        ]
        for variant in variants {
            let injected = SandboxCSPBuilder.injectCSP(into: "<html><head>\(variant)</head></html>", configuration: Self.strict)
            #expect(!injected.contains("default-src *"))
            #expect(injected.contains(Self.meta))
        }
        let escaped = SandboxCSPBuilder.injectCSP(into: "<p>", configuration: SandboxConfiguration(customCSP: "a \"b\" & c"))
        #expect(escaped.contains("content=\"a &quot;b&quot; &amp; c\">"))
    }

    // MARK: - Script bridge

    @Test("Bootstrap script wires the message handler and all bridge message types")
    func bootstrapScriptWiring() {
        #expect(SandboxScriptBridge.handlerName == "sandboxBridge")
        let script = SandboxScriptBridge.generateBootstrapScript()
        #expect(script == SandboxScriptBridge.generateBootstrapScript(configuration: .default))
        #expect(script.contains("window.webkit.messageHandlers.sandboxBridge.postMessage(payload);"))
        #expect(script.contains("window.SwiftSandboxBridge = {"))
        for type in ["CONSOLE", "UNCAUGHT_ERROR", "TOOL_CALL", "CUSTOM_MESSAGE", "REGISTER_TOOL", "DOM_MUTATION"] {
            #expect(script.contains("type: '\(type)'"))
        }
    }

    @Test("Each capability guard is present by default and removed only by its own permission")
    func bootstrapScriptGuards() {
        let markers: [(String, [ArchonPermission])] = [
            ("Sandbox storage is not enabled.", [.storage]),
            ("Sandbox clipboard is not enabled.", [.clipboard]),
            ("Sandbox camera and microphone access is not enabled.", [.camera, .microphone]),
            ("Sandbox location is not enabled.", [.location]),
            ("window.open = function() { return null; };", [.externalURL])
        ]
        let denied = SandboxScriptBridge.generateBootstrapScript()
        for (marker, _) in markers { #expect(denied.contains(marker)) }
        for permission in ArchonPermission.allCases {
            let script = SandboxScriptBridge.generateBootstrapScript(configuration: SandboxConfiguration(allowedPermissions: [permission]))
            for (marker, lifting) in markers {
                #expect(script.contains(marker) == !lifting.contains(permission), "\(permission) vs \(marker)")
            }
        }
        // The legacy network flag lifts no JavaScript guard.
        let legacy = SandboxScriptBridge.generateBootstrapScript(configuration: SandboxConfiguration(allowNetworkAccess: true))
        for (marker, _) in markers { #expect(legacy.contains(marker)) }
    }

    // MARK: - Request gate

    @Test("Request gate normalizes allowed sandbox:// paths")
    func requestGateAllows() {
        func gate(_ scheme: String?, _ host: String?, _ path: String, entry: String = "index.html", max: Int = 512) -> String? {
            SandboxRequestGate.workspacePath(scheme: scheme, host: host, path: path, entryPointPath: entry, maximumPathLength: max)
        }
        #expect(SandboxRequestGate.allowedHost == "app")
        #expect(gate("sandbox", "app", "/js/app.js") == "js/app.js")
        #expect(gate("SANDBOX", "APP", "/a.txt") == "a.txt")
        #expect(gate("sandbox", nil, "/a.txt") == "a.txt")
        #expect(gate("sandbox", "", "a.txt") == "a.txt")
        #expect(gate("sandbox", "app", "") == "index.html")
        #expect(gate("sandbox", "app", "/", entry: "main/start.html") == "main/start.html")
        #expect(gate("sandbox", "app", "/a%20b.txt") == "a b.txt")
        #expect(gate("sandbox", "app", "/" + String(repeating: "a", count: 511)) == String(repeating: "a", count: 511)) // boundary
        #expect(gate("sandbox", "app", "/abc", max: 4) == "abc")
    }

    @Test("Request gate fails closed for foreign schemes/hosts, traversal, and overlong input")
    func requestGateDenies() {
        func gate(_ scheme: String?, _ host: String?, _ path: String, entry: String = "index.html", max: Int = 512) -> String? {
            SandboxRequestGate.workspacePath(scheme: scheme, host: host, path: path, entryPointPath: entry, maximumPathLength: max)
        }
        #expect(gate(nil, "app", "/a") == nil)
        #expect(gate("https", "app", "/a") == nil)
        #expect(gate("file", nil, "/etc/passwd") == nil)
        #expect(gate("sandbox", "evil", "/a") == nil)
        #expect(gate("sandbox", "app.evil", "/a") == nil)
        for path in ["/../a", "/a/../b", "/./a", "/a//b", "//a", "/a/", "/%2e%2e/a", "/a/%2E%2E", "/a\\b", "/a%5Cb", "/a%00b", "/%2Fetc"] {
            #expect(gate("sandbox", "app", path) == nil, "\(path) must be denied")
        }
        #expect(gate("sandbox", "app", "/" + String(repeating: "a", count: 512)) == nil)
        #expect(gate("sandbox", "app", "/abcd", max: 4) == nil)
        #expect(gate("sandbox", "app", "/", entry: "") == nil)
        #expect(gate("sandbox", "app", "/", entry: "/abs.html") == nil)
        #expect(gate("sandbox", "app", "/", entry: "../up.html") == nil)
    }
}

@Suite("Verification: Sync, chunking, queue, and CRDT")
struct VerificationSyncTests {

    // MARK: - AssetChunkManager

    @Test("chunkData splits on exact boundaries with correct descriptors")
    func chunking() throws {
        #expect(AssetChunkManager.defaultChunkSize == 750 * 1024)
        #expect(AssetChunkManager.chunkData(Data()).isEmpty)
        let data = Data((0..<10).map { UInt8($0) })
        let exact = AssetChunkManager.chunkData(data, chunkSize: 5)
        #expect(exact.map(\.chunkData) == [Data([0, 1, 2, 3, 4]), Data([5, 6, 7, 8, 9])])
        #expect(exact.map(\.descriptor.chunkIndex) == [0, 1])
        #expect(exact.map(\.descriptor.totalChunks) == [2, 2])
        #expect(exact.map(\.descriptor.byteCount) == [5, 5])
        #expect(exact[0].descriptor.checksum == SandboxFile.computeChecksum(for: Data([0, 1, 2, 3, 4])))
        let uneven = AssetChunkManager.chunkData(data, chunkSize: 4)
        #expect(uneven.map(\.descriptor.byteCount) == [4, 4, 2])
        #expect(AssetChunkManager.chunkData(data, chunkSize: 10).count == 1)
        #expect(AssetChunkManager.chunkData(data, chunkSize: 1_000).map(\.chunkData) == [data])
        #expect(AssetChunkManager.chunkData(data, chunkSize: 1).count == 10)
        #expect(AssetChunkManager.chunkData(Data(count: AssetChunkManager.defaultChunkSize + 1)).map(\.descriptor.byteCount) == [AssetChunkManager.defaultChunkSize, 1])

        let descriptor = exact[1].descriptor
        #expect(try JSONDecoder().decode(AssetChunkManager.ChunkDescriptor.self, from: JSONEncoder().encode(descriptor)) == descriptor)
        #expect(descriptor != exact[0].descriptor)
    }

    /// Regression test for bug SBX-6: a non-positive chunk size trapped
    /// (division by zero converted to Int / negative range).
    @Test("chunkData falls back to the default chunk size for non-positive sizes instead of trapping", arguments: [0, -1, Int.min])
    func chunkingNonPositiveSize(chunkSize: Int) throws {
        let data = Data((0..<32).map { UInt8($0) })
        let chunks = AssetChunkManager.chunkData(data, chunkSize: chunkSize)
        #expect(chunks.count == 1)
        #expect(try AssetChunkManager.reassembleChunks(chunks) == data)
    }

    @Test("reassembleChunks restores shuffled chunks and detects corrupted payloads")
    func reassembly() throws {
        let data = Data((0..<1_000).map { UInt8($0 % 251) })
        let chunks = AssetChunkManager.chunkData(data, chunkSize: 64)
        #expect(chunks.count == 16)
        #expect(try AssetChunkManager.reassembleChunks(chunks.shuffled()) == data)
        #expect(try AssetChunkManager.reassembleChunks([]) == Data())
        var corrupted = chunks
        corrupted[3].chunkData[0] ^= 0xFF
        #expect(throws: SandboxError.self) { try AssetChunkManager.reassembleChunks(corrupted) }
    }

    /// Regression test for bug SBX-7: missing, duplicated, or inconsistent
    /// chunks were concatenated silently, yielding truncated or doubled
    /// assets that passed "verification".
    @Test("reassembleChunks rejects missing, duplicated, and inconsistent chunk sets")
    func reassemblyIntegrity() {
        let data = Data((0..<100).map { UInt8($0) })
        let chunks = AssetChunkManager.chunkData(data, chunkSize: 30)
        #expect(chunks.count == 4)
        func expectFailure(_ candidate: [(descriptor: AssetChunkManager.ChunkDescriptor, chunkData: Data)], _ label: Comment) {
            #expect(throws: SandboxError.self, label) { try AssetChunkManager.reassembleChunks(candidate) }
        }
        expectFailure(Array(chunks.dropLast()), "missing last chunk")
        expectFailure(Array(chunks.dropFirst()), "missing first chunk")
        expectFailure([chunks[0], chunks[1], chunks[3]], "missing middle chunk")
        expectFailure(chunks + [chunks[1]], "duplicated chunk")
        expectFailure([chunks[0], chunks[1], chunks[1], chunks[3]], "duplicate replacing a chunk")
        let other = AssetChunkManager.chunkData(data, chunkSize: 50)
        expectFailure([chunks[0], other[1]], "chunks from different chunkings")
        let lying = AssetChunkManager.ChunkDescriptor(
            chunkIndex: 0, totalChunks: 1, checksum: SandboxFile.computeChecksum(for: Data([1, 2])), byteCount: 99
        )
        expectFailure([(lying, Data([1, 2]))], "byteCount mismatch")
    }

    // MARK: - SyncOfflineQueue

    @Test("QueuedOperation starts ready with zero retries and round-trips")
    func queuedOperation() throws {
        let workspaceID = UUID()
        let operation = SyncOfflineQueue.QueuedOperation(workspaceID: workspaceID)
        #expect(operation.workspaceID == workspaceID)
        #expect(operation.retryCount == 0)
        #expect(abs(operation.timestamp.timeIntervalSinceNow) < 5)
        #expect(operation.nextRetryDate <= Date())
        #expect(operation.id != SyncOfflineQueue.QueuedOperation(workspaceID: workspaceID).id)
        var mutated = operation
        mutated.retryCount = 3
        #expect(mutated != operation)
        #expect(try JSONDecoder().decode(SyncOfflineQueue.QueuedOperation.self, from: JSONEncoder().encode(operation)).id == operation.id)
    }

    @Test("Queue lifecycle: enqueue dedupes, failure defers, explicit retry delay is honored, completion removes")
    func queueLifecycle() async throws {
        let queue = SyncOfflineQueue()
        #expect(await queue.pendingCount == 0)
        #expect(await queue.readyOperations().isEmpty)
        let first = UUID(), second = UUID()
        await queue.enqueue(workspaceID: first)
        await queue.enqueue(workspaceID: second)
        await queue.enqueue(workspaceID: first)
        #expect(await queue.pendingCount == 2)
        let ready = await queue.readyOperations()
        #expect(ready.map(\.workspaceID) == [first, second])
        let firstOperation = try #require(ready.first)

        await queue.markFailed(id: firstOperation.id) // default backoff: 2 s
        #expect(await queue.readyOperations().map(\.workspaceID) == [second])
        #expect(await queue.pendingCount == 2)
        await queue.markFailed(id: firstOperation.id, retryAfterSeconds: 0)
        let retried = try #require(await queue.readyOperations().first { $0.id == firstOperation.id })
        #expect(retried.retryCount == 2)

        await queue.markFailed(id: firstOperation.id, retryAfterSeconds: 3_600)
        #expect(await queue.readyOperations().map(\.workspaceID) == [second])
        // Re-enqueueing a deferred workspace makes it ready again but keeps its identity and retry history.
        await queue.enqueue(workspaceID: first)
        let reenqueued = try #require(await queue.readyOperations().first { $0.workspaceID == first })
        #expect(reenqueued.id == firstOperation.id)
        #expect(reenqueued.retryCount == 3)

        await queue.markFailed(id: UUID()) // unknown ids are ignored
        await queue.markCompleted(id: UUID())
        #expect(await queue.pendingCount == 2)
        await queue.markCompleted(id: firstOperation.id)
        #expect(await queue.readyOperations().map(\.workspaceID) == [second])
        await queue.clear()
        #expect(await queue.pendingCount == 0)
        await queue.clear()
        #expect(await queue.readyOperations().isEmpty)
    }

    @Test("Concurrent enqueues of distinct and duplicate workspaces are deduplicated exactly")
    func queueConcurrency() async {
        let queue = SyncOfflineQueue()
        let ids = (0..<50).map { _ in UUID() }
        await withTaskGroup(of: Void.self) { group in
            for id in ids + ids + ids {
                group.addTask { await queue.enqueue(workspaceID: id) }
            }
        }
        #expect(await queue.pendingCount == 50)
        #expect(Set(await queue.readyOperations().map(\.workspaceID)) == Set(ids))
    }

    // MARK: - WorkspaceCRDT

    @Test("MergeResult stores its fields")
    func mergeResult() {
        let workspace = SandboxWorkspace(name: "M")
        let result = WorkspaceCRDT.MergeResult(
            mergedWorkspace: workspace, filesAdded: ["a"], filesUpdated: ["b"], filesPreserved: ["c"], conflictsResolved: 2
        )
        #expect(result.mergedWorkspace == workspace)
        #expect(result.filesAdded == ["a"])
        #expect(result.filesUpdated == ["b"])
        #expect(result.filesPreserved == ["c"])
        #expect(result.conflictsResolved == 2)
        #expect(result != WorkspaceCRDT.MergeResult(mergedWorkspace: workspace, filesAdded: [], filesUpdated: [], filesPreserved: [], conflictsResolved: 0))
    }

    @Test("merge applies per-file last-write-wins, keeps local-only files, and resolves workspace fields by recency")
    func mergeSemantics() {
        let old = Date(timeIntervalSince1970: 100), new = Date(timeIntervalSince1970: 200)
        let id = UUID()
        let local = SandboxWorkspace(
            id: id, name: "Local",
            files: [
                SandboxFile(path: "z-local-only.txt", text: "L", lastModified: old),
                SandboxFile(path: "same.txt", text: "same", lastModified: old),
                SandboxFile(path: "remote-newer.txt", text: "l1", lastModified: old),
                SandboxFile(path: "local-newer.txt", text: "l2", lastModified: new),
                SandboxFile(path: "tie.txt", text: "l3", lastModified: new)
            ],
            entryPointPath: "local.html", metadata: ["shared": "local", "localOnly": "1"],
            createdAt: new, lastModified: old
        )
        let remote = SandboxWorkspace(
            id: UUID(), name: "Remote",
            files: [
                SandboxFile(path: "same.txt", text: "same", lastModified: new),
                SandboxFile(path: "remote-newer.txt", text: "r1", lastModified: new),
                SandboxFile(path: "local-newer.txt", text: "r2", lastModified: old),
                SandboxFile(path: "tie.txt", text: "r3", lastModified: new),
                SandboxFile(path: "a-remote-only.bin", data: Data([0xFF]), lastModified: old)
            ],
            entryPointPath: "remote.html", metadata: ["shared": "remote", "remoteOnly": "2"],
            createdAt: old, lastModified: new
        )
        let result = WorkspaceCRDT.merge(local: local, remote: remote)
        #expect(result.filesAdded == ["a-remote-only.bin"])
        #expect(result.filesUpdated == ["remote-newer.txt"])
        #expect(result.filesPreserved == ["same.txt", "local-newer.txt", "tie.txt"])
        #expect(result.conflictsResolved == 3)
        let merged = result.mergedWorkspace
        #expect(merged.files.map(\.path) == ["a-remote-only.bin", "local-newer.txt", "remote-newer.txt", "same.txt", "tie.txt", "z-local-only.txt"])
        #expect(merged.file(at: "remote-newer.txt")?.content == .text("r1"))
        #expect(merged.file(at: "local-newer.txt")?.content == .text("l2"))
        #expect(merged.file(at: "tie.txt")?.content == .text("l3"))
        #expect(merged.file(at: "same.txt")?.lastModified == old) // identical content keeps the local copy
        #expect(merged.file(at: "a-remote-only.bin")?.content == .binary(Data([0xFF])))
        #expect(merged.id == id)
        #expect(merged.name == "Remote")
        #expect(merged.entryPointPath == "remote.html")
        #expect(merged.metadata == ["shared": "remote", "localOnly": "1", "remoteOnly": "2"])
        #expect(merged.createdAt == old)
        #expect(merged.lastModified == new)

        // With the recency reversed, local workspace-level fields win and remote only fills gaps.
        let reversed = WorkspaceCRDT.merge(local: remote, remote: local).mergedWorkspace
        #expect(reversed.name == "Remote")
        #expect(reversed.entryPointPath == "remote.html")
        #expect(reversed.metadata == ["shared": "remote", "localOnly": "1", "remoteOnly": "2"])
        #expect(reversed.id == remote.id)
        // Documented limitation: equal file timestamps keep the *local* side, so the two replicas do not converge.
        #expect(reversed.file(at: "tie.txt")?.content == .text("r3"))
    }

    @Test("merge is idempotent and merging with an empty replica is the identity on files")
    func mergeIdentity() {
        let workspace = SandboxWorkspace.defaultTemplate(name: "I")
        let selfMerge = WorkspaceCRDT.merge(local: workspace, remote: workspace)
        #expect(selfMerge.mergedWorkspace == workspace)
        #expect(selfMerge.conflictsResolved == 0)
        #expect(selfMerge.filesPreserved == ["index.html"])
        let empty = SandboxWorkspace(id: workspace.id, name: "E", createdAt: workspace.createdAt, lastModified: .distantPast)
        let withEmpty = WorkspaceCRDT.merge(local: workspace, remote: empty)
        #expect(withEmpty.mergedWorkspace == workspace)
        #expect(withEmpty.filesAdded.isEmpty && withEmpty.filesUpdated.isEmpty && withEmpty.filesPreserved.isEmpty)
        let fromEmpty = WorkspaceCRDT.merge(local: empty, remote: workspace)
        #expect(fromEmpty.filesAdded == ["index.html"])
        #expect(fromEmpty.mergedWorkspace.files == workspace.files)
        #expect(fromEmpty.mergedWorkspace.name == workspace.name)
    }
}
