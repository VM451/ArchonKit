#if os(iOS) && canImport(WebKit) && !LOCAL_STUB
import Testing
import Foundation
import SwiftUI
import UIKit
import WebKit
import ArchonCore
@testable import ArchonSandbox

/// Stand-in for WebKit's private `WKURLSchemeTask` object (external I/O).
/// The handler under test is the real `SandboxURLSchemeHandler`.
private final class FakeSchemeTask: NSObject, WKURLSchemeTask {
    let request: URLRequest
    private(set) var response: HTTPURLResponse?
    private(set) var body = Data()
    private(set) var finished = false
    private(set) var failure: NSError?

    init(_ url: String) { request = URLRequest(url: URL(string: url)!) }
    func didReceive(_ response: URLResponse) { self.response = response as? HTTPURLResponse }
    func didReceive(_ data: Data) { body.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: any Error) { failure = error as NSError }
    var text: String { String(decoding: body, as: UTF8.self) }
}

@MainActor
private func waitUntil(timeout: TimeInterval = 20, _ condition: @MainActor () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(25))
    }
    return await condition()
}

@Suite("Verification: WebKit scheme handler, controller, and hosted views", .serialized)
@MainActor
struct VerificationWebKitIntegrationTests {

    private static let workspace = SandboxWorkspace(
        name: "Web",
        files: [
            SandboxFile(path: "index.html", text: "<!DOCTYPE html><html><head><title>Verified</title></head><body><p id=\"p\">hello</p></body></html>"),
            SandboxFile(path: "data/blob.bin", data: Data([0, 1, 2, 255])),
            SandboxFile(path: "app.js", text: "window.loaded = true;")
        ]
    )

    private func serve(_ url: String, configuration: SandboxConfiguration = .default, workspace: SandboxWorkspace = workspace) -> FakeSchemeTask {
        let handler = SandboxURLSchemeHandler(workspaceProvider: { workspace }, configuration: configuration)
        let task = FakeSchemeTask(url)
        handler.webView(WKWebView(frame: .zero), start: task)
        return task
    }

    // MARK: - SandboxURLSchemeHandler

    @Test("Scheme handler serves workspace files with exact headers and injects the host CSP into HTML")
    func schemeHandlerServes() throws {
        #expect(SandboxURLSchemeHandler.scheme == "sandbox")
        #expect(SandboxURLSchemeHandler.host == "app")

        let binary = serve("sandbox://app/data/blob.bin")
        #expect(binary.finished && binary.failure == nil)
        #expect(binary.body == Data([0, 1, 2, 255]))
        let headers = try #require(binary.response)
        #expect(headers.statusCode == 200)
        #expect(headers.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
        #expect(headers.value(forHTTPHeaderField: "Content-Length") == "4")
        #expect(headers.value(forHTTPHeaderField: "Cache-Control") == "no-cache, no-store, must-revalidate")
        #expect(headers.value(forHTTPHeaderField: "X-Content-Type-Options") == "nosniff")
        #expect(headers.value(forHTTPHeaderField: "ETag") == "\"\(SandboxFile.computeChecksum(for: Data([0, 1, 2, 255])))\"")

        let strict = SandboxConfiguration(customCSP: "default-src 'none'")
        for url in ["sandbox://app/index.html", "sandbox://app/", "sandbox://app", "SANDBOX://APP/index.html"] {
            let html = serve(url, configuration: strict)
            #expect(html.response?.statusCode == 200, "\(url)")
            #expect(html.response?.value(forHTTPHeaderField: "Content-Type") == "text/html; charset=utf-8")
            #expect(html.text.contains("<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'\">"))
            #expect(html.text.contains("<p id=\"p\">hello</p>"))
            #expect(html.response?.value(forHTTPHeaderField: "Content-Length") == "\(html.body.count)")
        }
        // Non-HTML text is served byte-for-byte without CSP rewriting.
        #expect(serve("sandbox://app/app.js", configuration: strict).text == "window.loaded = true;")
    }

    @Test("Scheme handler fails closed with 403 for foreign hosts and traversal, and 404 for missing files",
          arguments: ["sandbox://evil/index.html", "sandbox://app/%2e%2e/index.html", "sandbox://app/a//b", "sandbox://app/a%5Cb"])
    func schemeHandlerDenies(url: String) {
        let task = serve(url)
        #expect(task.failure?.code == 403)
        #expect(task.failure?.domain == "SandboxURLSchemeHandler")
        #expect(task.response == nil)
        #expect(task.body.isEmpty)
        #expect(!task.finished)
    }

    /// Regression test for bug SBX-8: the 404 document reflected the
    /// percent-decoded request path as raw HTML and carried no CSP, so page
    /// content could navigate to `sandbox://app/<markup>` and run script in
    /// the sandbox origin with no content security policy.
    @Test("The 404 document escapes the requested path and carries the host CSP")
    func schemeHandlerNotFound() throws {
        let strict = SandboxConfiguration(customCSP: "default-src 'none'")
        let plain = serve("sandbox://app/missing.txt", configuration: strict)
        #expect(plain.response?.statusCode == 404)
        #expect(plain.finished && plain.failure == nil)
        #expect(plain.response?.value(forHTTPHeaderField: "Content-Type") == "text/html; charset=utf-8")
        #expect(plain.response?.value(forHTTPHeaderField: "Content-Length") == "\(plain.body.count)")
        #expect(plain.text.contains("<code>missing.txt</code>"))

        let hostile = serve("sandbox://app/%3Cimg%20src=x%20onerror=%22alert(1)%22%3E&amp", configuration: strict)
        #expect(hostile.response?.statusCode == 404)
        #expect(!hostile.text.contains("<img"))
        #expect(hostile.text.contains("&lt;img src=x onerror=&quot;alert(1)&quot;&gt;&amp;amp"))
        #expect(hostile.text.contains("<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'\">"))
    }

    @Test("updateWorkspaceProvider swaps the served workspace; a stopped task receives nothing")
    func schemeHandlerProviderAndStop() {
        let handler = SandboxURLSchemeHandler(workspaceProvider: { Self.workspace })
        let webView = WKWebView(frame: .zero)
        let before = FakeSchemeTask("sandbox://app/new.txt")
        handler.webView(webView, start: before)
        #expect(before.response?.statusCode == 404)

        handler.updateWorkspaceProvider { SandboxWorkspace(name: "N", fileMap: ["new.txt": "fresh"], entryPointPath: "new.txt") }
        let after = FakeSchemeTask("sandbox://app/")
        handler.webView(webView, start: after)
        #expect(after.response?.statusCode == 200)
        #expect(after.text == "fresh")

        // stop() for a task that already finished (or never started) is a harmless no-op.
        handler.webView(webView, stop: after)
        handler.webView(webView, stop: FakeSchemeTask("sandbox://app/never"))
        #expect(after.finished)
    }

    // MARK: - SandboxViewController

    @Test("Controller mirrors engine events: readiness, errors, bounded logs and audit records, clearing")
    func controllerState() async {
        let configuration = SandboxConfiguration(allowedPermissions: [.storage])
        let controller = SandboxViewController(workspace: Self.workspace, configuration: configuration)
        #expect(controller.isLoading)
        #expect(!controller.isReady)
        #expect(controller.errorMessage == nil)
        #expect(controller.workspace == Self.workspace)
        #expect(controller.configuration == configuration)
        #expect(controller.engine.configuration == configuration)
        #expect(controller.webView == nil)
        #expect(await waitUntil { controller.logs == [.lifecycle(.initializing)] })

        await controller.engine.emitEvent(.lifecycle(.error))
        #expect(await waitUntil { !controller.isLoading })
        #expect(!controller.isReady)
        await controller.engine.bindEvaluator { _ in "" }
        #expect(await waitUntil { controller.isReady })
        await controller.engine.emitEvent(.uncaughtError(message: "boom", stackTrace: nil))
        #expect(await waitUntil { controller.errorMessage == "boom" })

        for index in 0..<250 {
            await controller.engine.emitEvent(.customMessage(name: "n", payload: "\(index)"))
            await controller.engine.checkCapability(index.isMultiple(of: 2) ? .storage : .camera)
        }
        await controller.engine.checkCapability(.location) // sentinel: last record once the stream is drained
        #expect(await waitUntil { controller.auditRecords.last?.capability == .location })
        #expect(controller.auditRecords.count == 200)
        #expect(controller.logs.count == 200)
        #expect(controller.auditRecords.last?.outcome == .denied)
        #expect(controller.auditRecords.contains { $0.capability == .storage && $0.outcome == .allowed })

        controller.clearLogs()
        controller.clearAuditRecords()
        #expect(controller.logs.isEmpty)
        #expect(controller.auditRecords.isEmpty)
        #expect(controller.errorMessage == "boom") // clearing logs does not reset the last error

        let fresh = SandboxViewController(workspace: Self.workspace)
        #expect(fresh.configuration == .default)
        await fresh.bootstrap()
        #expect(!fresh.isLoading && fresh.isReady)
    }

    // MARK: - Hosted views (live WKWebView)

    private func host<Content: View>(_ view: Content) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func evaluate(_ controller: SandboxViewController, _ script: String) async throws -> String {
        try await controller.engine.evaluateScript(script)
    }

    @Test("Hosted NativeSandboxRepresentable loads the entry point in a real WKWebView and enforces policy end to end")
    func hostedRepresentable() async throws {
        let workspace = SandboxWorkspace(name: "Live", files: [
            SandboxFile(path: "index.html", text: """
            <!DOCTYPE html><html><head><title>Live</title></head><body><p id="p">hello</p>
            <script>console.warn('from-page');</script></body></html>
            """),
            SandboxFile(path: "mod.wasm", data: Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]))
        ])
        let controller = SandboxViewController(
            workspace: workspace,
            configuration: SandboxConfiguration(isInspectable: false, allowedSandboxToolNames: ["Echo"])
        )
        let window = host(NativeSandboxRepresentable(controller: controller))
        defer { window.isHidden = true }

        #expect(await waitUntil { controller.webView != nil && controller.isReady })
        let webView = try #require(controller.webView)
        #expect(webView.isInspectable == false)
        #expect(webView.configuration.websiteDataStore.isPersistent == false) // storage not granted
        #expect(webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically == false)
        #expect(await waitUntil { (try? await evaluate(controller, "document.title")) == "Live" })
        #expect(webView.url?.absoluteString == "sandbox://app/index.html")

        // Evaluator result conversion: strings pass through, other values are described, null/undefined become "".
        #expect(try await evaluate(controller, "document.getElementById('p').textContent") == "hello")
        #expect(try await evaluate(controller, "1 + 2") == "3")
        #expect(try await evaluate(controller, "undefined") == "")
        await #expect(throws: (any Error).self) { try await evaluate(controller, "throw new Error('x')") }

        // The host CSP is live in the document.
        #expect(try await evaluate(controller, "document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]').content")
                == SandboxCSPBuilder.buildPolicy(configuration: controller.configuration))

        // Bridge: page console output reaches the controller through the real message handler.
        #expect(await waitUntil { controller.logs.contains { if case .consoleLog(.warning, "from-page", _) = $0 { return true } else { return false } } })

        // Capability guards from the bootstrap script are active.
        #expect(try await evaluate(controller, "(function(){ try { window.localStorage; return 'allowed'; } catch (e) { return e.name; } })()") == "NotAllowedError")
        #expect(try await evaluate(controller, "String(window.open('https://example.com'))") == "null")

        // DOM patching and semantic capture against the real DOM.
        let patch = try await controller.engine.applyDOMPatch(selector: "#p", html: "patched", mode: .innerHTML)
        #expect(patch.contains("\"success\":true"))
        #expect(try await evaluate(controller, "document.getElementById('p').textContent") == "patched")
        #expect(try await controller.engine.applyDOMPatch(selector: "#missing", html: "x").contains("Target element not found: #missing"))
        _ = try await controller.engine.applyCSSPatch("#p { display: none; }")
        #expect(try await evaluate(controller, "getComputedStyle(document.getElementById('p')).display") == "none")
        #expect(try await controller.engine.applyJSPatch("return 6 * 7;").contains("\"result\":\"42\""))
        #expect(try await controller.engine.dispatchFunctionCall(name: "Math.max", args: ["1", "5"]) == "5")
        let bridge = AgenticBridge(engine: controller.engine)
        #expect(try await bridge.captureSemanticDOM().contains("<[p] #p>"))
        let agentPatch = try await bridge.applyAgentCodePatch(jsDelta: "throw new Error('nope');")
        #expect(!agentPatch.isSuccess)
        #expect(agentPatch.rawOutput.contains("Error: nope"))

        // Page-originated tool call round trip through the JS bridge.
        await controller.engine.registerTool(ClosureAgentTool(name: "Echo", description: "") { arguments in arguments })
        _ = try await evaluate(controller, """
        window.__reply = 'pending';
        window.__handleAgentResponse = function(id, result, error) { window.__reply = id + '|' + JSON.stringify(result) + '|' + error; };
        window.SwiftSandboxBridge.postMessage({ type: 'TOOL_CALL', id: 't1', toolName: 'Echo', arguments: { k: 'v' } });
        'started'
        """)
        #expect(await waitUntil { (try? await evaluate(controller, "window.__reply")) == #"t1|{"k":"v"}|null"# })

        // Navigation policy: a remote URL is cancelled and the document stays put.
        _ = try? await evaluate(controller, "window.location.href = 'https://example.com/'; 'x'")
        try await Task.sleep(for: .milliseconds(500))
        #expect(webView.url?.absoluteString == "sandbox://app/index.html")
        #expect(try await evaluate(controller, "document.title") == "Live")
    }

    /// Regression test for bug SBX-9: the loader script evaluated to a
    /// Promise, which `WKWebView.evaluateJavaScript` rejects ("unsupported
    /// type"), so every load through the product's own evaluator failed.
    @Test("loadWasmModule compiles a workspace module in a real WKWebView and reports compile failures")
    func hostedWasmLoad() async throws {
        let header: [UInt8] = [0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]
        let workspace = SandboxWorkspace(name: "Wasm", files: [
            SandboxFile(path: "index.html", text: "<!DOCTYPE html><html><head><title>W</title></head><body></body></html>"),
            SandboxFile(path: "ok.wasm", data: Data(header)),
            SandboxFile(path: "bad.wasm", data: Data(header + [0xFF, 0xFF, 0xFF, 0xFF]))
        ])
        let controller = SandboxViewController(workspace: workspace)
        let window = host(NativeSandboxRepresentable(controller: controller))
        defer { window.isHidden = true }
        #expect(await waitUntil { (try? await evaluate(controller, "document.title")) == "W" })

        try await controller.engine.loadWasmModule(SandboxWasmModule(path: "ok.wasm"))
        let loaded = await controller.engine.auditRecords().last
        #expect(loaded?.outcome == .allowed)
        #expect(loaded?.event == .customMessage(name: "wasm-loaded", payload: "ok.wasm"))

        await #expect(throws: (any Error).self) {
            try await controller.engine.loadWasmModule(SandboxWasmModule(path: "bad.wasm"))
        }
        #expect(await controller.engine.auditRecords().last?.outcome == .error)
        // The loader leaves no bookkeeping behind in the page.
        #expect(try await evaluate(controller, "Object.keys(window).filter(k => k.toLowerCase().includes('wasm')).length") == "0")
    }

    @Test("ArchonSandboxView, the developer overlay, and the disclosure view render when hosted")
    func hostedViews() async {
        #expect(SandboxDeveloperOverlay.Tab.allCases == [.console, .dom, .files, .audit])
        #expect(SandboxDeveloperOverlay.Tab.allCases.map(\.rawValue) == ["Console", "DOM Tree", "Files", "Audit"])
        #expect(SandboxDeveloperOverlay.Tab.allCases.map(\.id) == ["Console", "DOM Tree", "Files", "Audit"])
        #expect(SandboxDeveloperOverlay.Tab(rawValue: "Files") == .files)
        #expect(SandboxDeveloperOverlay.Tab(rawValue: "files") == nil)

        func webViews(in view: UIView) -> [WKWebView] {
            (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(webViews(in:))
        }
        let sandboxWindow = host(SandboxView(workspace: Self.workspace, configuration: .developer))
        defer { sandboxWindow.isHidden = true }
        #expect(await waitUntil {
            sandboxWindow.layoutIfNeeded()
            return webViews(in: sandboxWindow).count == 1
        })
        #expect(await waitUntil { webViews(in: sandboxWindow).first?.url?.absoluteString == "sandbox://app/index.html" })
        #expect(webViews(in: sandboxWindow).first?.isInspectable == true)

        let controller = SandboxViewController(workspace: Self.workspace, configuration: .developer)
        let overlay = SandboxDeveloperOverlay(controller: controller)
        #expect(overlay.controller === controller)
        let overlayWindow = host(overlay)
        defer { overlayWindow.isHidden = true }
        let disclosureWindow = host(SandboxIsolationDisclosureView(configuration: .developer))
        defer { disclosureWindow.isHidden = true }
        for window in [overlayWindow, disclosureWindow] {
            let root = window.rootViewController!.view!
            let fitted = root.sizeThatFits(CGSize(width: 390, height: 844))
            #expect(fitted.width > 0 && fitted.height > 0)
        }
    }
}

#endif
