import Foundation
import Testing
import ArchonComputerUse
import ArchonCore

/// In-memory browser host. Mocks only the external browser (CDP/CLI) I/O.
private actor RecordingBrowserHost: BrowserPageProvider {
    enum Call: Equatable { case navigate(String), activate(String), fill(String, String), back }
    private(set) var calls: [Call] = []
    var snapshot: BrowserSnapshot
    var failure: ComputerUseError?

    init(snapshot: BrowserSnapshot) { self.snapshot = snapshot }

    func setSnapshot(_ snapshot: BrowserSnapshot) { self.snapshot = snapshot }
    func setFailure(_ failure: ComputerUseError?) { self.failure = failure }

    func currentSnapshot() async throws -> BrowserSnapshot {
        if let failure { throw failure }
        return snapshot
    }
    func navigate(to url: URL) async throws {
        if let failure { throw failure }
        calls.append(.navigate(url.absoluteString))
    }
    func activate(ref: String) async throws {
        if let failure { throw failure }
        calls.append(.activate(ref))
    }
    func fill(ref: String, text: String) async throws {
        if let failure { throw failure }
        calls.append(.fill(ref, text))
    }
    func back() async throws { calls.append(.back) }
}

/// In-memory desktop host. Mocks only the external AX/driver I/O.
private actor RecordingDesktopHost: DesktopWindowProvider {
    enum Call: Equatable { case activate(String, String), type(String, String, String) }
    private(set) var calls: [Call] = []
    private(set) var snapshotRequests: [String] = []
    let windows: [DesktopWindow]
    let elementsByWindow: [String: [DesktopElementSnapshot]]

    init(windows: [DesktopWindow], elementsByWindow: [String: [DesktopElementSnapshot]]) {
        self.windows = windows
        self.elementsByWindow = elementsByWindow
    }

    func listWindows() async throws -> [DesktopWindow] { windows }
    func snapshot(window: DesktopWindow) async throws -> DesktopSnapshot {
        snapshotRequests.append(window.windowID)
        guard let elements = elementsByWindow[window.windowID] else { throw ComputerUseError.observationUnavailable }
        return DesktopSnapshot(window: window, elements: elements)
    }
    func activate(token: String, window: DesktopWindow) async throws { calls.append(.activate(token, window.windowID)) }
    func typeText(_ text: String, token: String, window: DesktopWindow) async throws {
        calls.append(.type(text, token, window.windowID))
    }
    nonisolated func verify(window: DesktopWindow, predicate: (DesktopSnapshot) -> Bool) async throws -> Bool {
        let current = try await snapshot(window: window)
        return predicate(current)
    }
}

private struct AdapterAllowAll: ComputerUsePermissionPolicy {
    func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { true }
}

private actor AdapterAuditSink: ArchonAuditSink {
    private(set) var events: [ArchonAuditEvent] = []
    func record(_ event: ArchonAuditEvent) { events.append(event) }
}

private let exampleURL = URL(string: "https://example.com/form")!
private let blank = URL(string: "about:blank")!

@Suite("Browser adapter contracts")
struct BrowserAdapterContractTests {
    @Test("Bridge forwards preflight, activate, and fill verbatim")
    func bridgeForwarding() async throws {
        let host = RecordingBrowserHost(snapshot: BrowserSnapshot(title: "T", url: exampleURL))
        let bridge = BrowserSemanticBridge(provider: host, pageURL: exampleURL)
        try await bridge.preflight(url: URL(string: "https://example.com/next?q=1")!)
        try await bridge.activate(ref: "@e1")
        try await bridge.fill(ref: "@e2", text: "héllo \"world\"")
        #expect(await host.calls == [.navigate("https://example.com/next?q=1"), .activate("@e1"), .fill("@e2", "héllo \"world\"")])
    }

    @Test("Bridge maps every element field and uses the live page URL as screenID")
    func bridgeMapsFields() async throws {
        let host = RecordingBrowserHost(snapshot: BrowserSnapshot(
            title: "T",
            url: URL(string: "https://example.com/after-redirect")!,
            elements: [
                BrowserElementSnapshot(ref: "@e1", role: "textbox", label: "Email", value: "a@b.c", url: "ignored"),
                BrowserElementSnapshot(ref: "@e2", role: "button", label: "Send")
            ]
        ))
        let bridge = BrowserSemanticBridge(provider: host, pageURL: exampleURL)
        let semantic = try await bridge.captureSnapshot()
        #expect(semantic.screenID == "https://example.com/after-redirect")
        #expect(semantic.elements == [
            SemanticElement(id: "@e1", role: "textbox", label: "Email", value: "a@b.c"),
            SemanticElement(id: "@e2", role: "button", label: "Send")
        ])
        #expect(semantic.revision == 0)
    }

    @Test("Bridge propagates host errors from snapshot and verbs")
    func bridgePropagatesErrors() async {
        let host = RecordingBrowserHost(snapshot: BrowserSnapshot(title: "T", url: exampleURL))
        await host.setFailure(.verificationFailed("host down"))
        let bridge = BrowserSemanticBridge(provider: host, pageURL: exampleURL)
        await #expect(throws: ComputerUseError.verificationFailed("host down")) { try await bridge.captureSnapshot() }
        await #expect(throws: ComputerUseError.verificationFailed("host down")) { try await bridge.preflight(url: exampleURL) }
        await #expect(throws: ComputerUseError.verificationFailed("host down")) { try await bridge.activate(ref: "@e1") }
        await #expect(throws: ComputerUseError.verificationFailed("host down")) { try await bridge.fill(ref: "@e1", text: "x") }
        #expect(await host.calls.isEmpty)
    }

    @Test("Browser catalog descriptors: IDs, descriptions, roles, approvals")
    func browserCatalogFields() {
        let nav = BrowserActionCatalog.navigate(url: exampleURL)
        #expect(nav.id == "browser.navigate")
        #expect(nav.description == "Navigate browser to https://example.com/form")
        #expect(nav.targetRole == nil && !nav.requiresApproval && nav.postconditionID == nil)
        let activate = BrowserActionCatalog.activate(ref: "e7")
        #expect(activate.id == "browser.activate" && activate.description == "Activate browser element @e7")
        #expect(activate.requiresApproval)
        let fill = BrowserActionCatalog.fill(ref: "e8")
        #expect(fill.id == "browser.fill" && fill.risk == .modify && fill.targetRole == "textbox" && fill.requiresApproval)
        #expect(fill.description == "Fill browser field @e8")
        #expect(fill.requiresPostcondition)
        let back = BrowserActionCatalog.back()
        #expect(back.id == "browser.back" && back.risk == .navigate && back.description == "Browser back")
        #expect(!back.requiresPostcondition && back.targetRole == nil)
        #expect(BrowserActionCatalog.navigate(url: exampleURL, id: "nav.custom").id == "nav.custom")
        #expect(BrowserActionCatalog.activate(ref: "e1", id: "act.custom").id == "act.custom")
        #expect(BrowserActionCatalog.fill(ref: "e1", id: "fill.custom").id == "fill.custom")
        #expect(BrowserActionCatalog.back(id: "back.custom").id == "back.custom")
    }

    @Test("Parser: invalid JSON and non-object roots fall back to an empty page")
    func parserInvalidInput() throws {
        for raw in ["", "not json", "[1,2,3]", "\"string\"", "null"] {
            let snap = try BrowserSnapshotParser.parse(data: Data(raw.utf8), fallbackURL: blank)
            #expect(snap.title == "")
            #expect(snap.url == blank)
            #expect(snap.elements.isEmpty)
            #expect(snap.kind == .web)
        }
    }

    @Test("Parser: defaults for missing ref, role, label; name fallback; elements preferred over tree")
    func parserDefaults() throws {
        let json = """
        {"title":7,"url":"","elements":[{"role":"link","name":"Docs"},{"ref":"@e9","label":"L","value":"V"},{}],
         "tree":[{"ref":"@t1","role":"button","label":"ignored"}]}
        """
        let snap = try BrowserSnapshotParser.parse(data: Data(json.utf8), fallbackURL: exampleURL)
        #expect(snap.title == "")
        #expect(snap.url == exampleURL)
        #expect(snap.elements == [
            BrowserElementSnapshot(ref: "@e0", role: "link", label: "Docs"),
            BrowserElementSnapshot(ref: "@e9", role: "unknown", label: "L", value: "V"),
            BrowserElementSnapshot(ref: "@e2", role: "unknown", label: "")
        ])
    }

    @Test("Parser: observed drift limits (kind always web, element url dropped, wrong types ignored)")
    func parserObservedLimits() throws {
        let json = """
        {"title":"Doc","url":"https://example.com/a.pdf","kind":"pdf",
         "elements":[{"ref":"@e1","role":"link","label":"L","url":"https://example.com/x","value":5}],"extra":true}
        """
        let snap = try BrowserSnapshotParser.parse(data: Data(json.utf8), fallbackURL: blank)
        #expect(snap.title == "Doc")
        #expect(snap.url.absoluteString == "https://example.com/a.pdf")
        #expect(snap.kind == .web)
        #expect(snap.elements.first?.url == nil)
        #expect(snap.elements.first?.value == nil)
    }

    @Test("Parser handles large element lists linearly")
    func parserLargeInput() throws {
        let items = (0..<5_000).map { #"{"ref":"@e\#($0)","role":"cell","label":"c\#($0)"}"# }.joined(separator: ",")
        let snap = try BrowserSnapshotParser.parse(data: Data(#"{"elements":[\#(items)]}"#.utf8), fallbackURL: blank)
        #expect(snap.elements.count == 5_000)
        #expect(snap.elements.last?.ref == "@e4999")
    }

    @Test("Integration: bridge + catalog + controller run activate → verify on a fresh snapshot")
    func browserEndToEnd() async throws {
        let host = RecordingBrowserHost(snapshot: BrowserSnapshot(
            title: "Form", url: exampleURL,
            elements: [BrowserElementSnapshot(ref: "@e1", role: "button", label: "Submit")]
        ))
        let bridge = BrowserSemanticBridge(provider: host, pageURL: exampleURL)
        let sink = AdapterAuditSink()
        let controller = ComputerUseController(observationProvider: bridge, permissionPolicy: AdapterAllowAll(), auditSink: sink)
        let catalog = ComputerUseCatalog(actions: [
            BrowserActionCatalog.activate(ref: "@e1"),
            SemanticActionDescriptor(id: "browser.fill", description: "Fill", risk: .modify, targetRole: "textbox")
        ])
        let outcomes = await catalog.register(
            on: controller,
            execute: { descriptor in
                try await bridge.activate(ref: "@e1")
                await host.setSnapshot(BrowserSnapshot(
                    title: "Done", url: URL(string: "https://example.com/done")!,
                    elements: [BrowserElementSnapshot(ref: "@e5", role: "status", label: "Submitted")]
                ))
                return SemanticActionResult(actionID: descriptor.id, succeeded: true)
            },
            verifiers: [:]
        )
        // modify+ descriptors without a resolvable postcondition are refused.
        #expect(outcomes == ["browser.activate": false, "browser.fill": false])

        let activate = BrowserActionCatalog.activate(ref: "@e1")
        #expect(await controller.register(
            descriptor: activate,
            execute: {
                try await bridge.activate(ref: "@e1")
                await host.setSnapshot(BrowserSnapshot(
                    title: "Done", url: URL(string: "https://example.com/done")!,
                    elements: [BrowserElementSnapshot(ref: "@e5", role: "status", label: "Submitted")]
                ))
                return SemanticActionResult(actionID: activate.id, succeeded: true)
            },
            verify: { _, snapshot in
                snapshot?.screenID == "https://example.com/done" &&
                    snapshot?.elements.contains { $0.label == "Submitted" } == true
            }
        ))
        _ = try await controller.observe()
        let result = try await controller.execute(actionID: "browser.activate")
        #expect(result.succeeded)
        #expect(await host.calls == [.activate("@e1")])
        #expect(await controller.lastSnapshot?.screenID == "https://example.com/done")
        #expect(await sink.events.map(\.outcome) == ["succeeded"])
        // The button is gone from the fresh state: a second activate fails stale.
        await #expect(throws: ComputerUseError.staleObservation("browser.activate")) {
            try await controller.execute(actionID: "browser.activate")
        }
        #expect(await host.calls.count == 1)
    }
}

@Suite("Desktop adapter contracts")
struct DesktopAdapterContractTests {
    private static let main = DesktopWindow(pid: 10, windowID: "w-main", appIdentifier: "com.example.app", title: "Main")
    private static let other = DesktopWindow(pid: 11, windowID: "w-other", appIdentifier: "com.example.other", title: "Other")

    private func host(windows: [DesktopWindow]) -> RecordingDesktopHost {
        RecordingDesktopHost(windows: windows, elementsByWindow: [
            "w-main": [DesktopElementSnapshot(token: "@e1", role: "button", label: "OK", value: "v")],
            "w-other": [DesktopElementSnapshot(token: "@e9", role: "textbox", label: "Field")]
        ])
    }

    @Test("Window-scoped capture targets the exact window and maps fields")
    func windowScopedCapture() async throws {
        let host = host(windows: [Self.main, Self.other])
        let bridge = DesktopSemanticBridge(provider: host)
        let semantic = try await bridge.captureSnapshot(window: Self.other)
        #expect(semantic.screenID == "com.example.other/w-other")
        #expect(semantic.elements == [SemanticElement(id: "@e9", role: "textbox", label: "Field")])
        #expect(await host.snapshotRequests == ["w-other"])
    }

    @Test("Provider capture uses the first listed window; none listed fails closed")
    func providerCapture() async throws {
        let host = host(windows: [Self.main, Self.other])
        let semantic = try await DesktopSemanticBridge(provider: host).captureSnapshot()
        #expect(semantic.screenID == "com.example.app/w-main")
        #expect(semantic.elements.first?.value == "v")

        let empty = DesktopSemanticBridge(provider: self.host(windows: []))
        await #expect(throws: ComputerUseError.observationUnavailable) { try await empty.captureSnapshot() }
    }

    @Test("Bridge forwards activate/typeText and verifies from a fresh snapshot")
    func forwardingAndVerify() async throws {
        let host = host(windows: [Self.main])
        let bridge = DesktopSemanticBridge(provider: host)
        try await bridge.activate(token: "@e1", window: Self.main)
        try await bridge.typeText("hi there", token: "@e1", window: Self.main)
        #expect(await host.calls == [.activate("@e1", "w-main"), .type("hi there", "@e1", "w-main")])
        #expect(try await bridge.verify(window: Self.main) { $0.elements.contains { $0.label == "OK" } })
        #expect(try await bridge.verify(window: Self.main) { $0.elements.isEmpty } == false)
        #expect(await host.snapshotRequests == ["w-main", "w-main"])
        let unknown = DesktopWindow(pid: 99, windowID: "gone", appIdentifier: "x", title: "x")
        await #expect(throws: ComputerUseError.observationUnavailable) {
            try await bridge.verify(window: unknown) { _ in true }
        }
    }

    @Test("Desktop catalog descriptors: IDs, descriptions, roles, approvals")
    func desktopCatalogFields() {
        let click = DesktopActionCatalog.click(token: "@e5")
        #expect(click.id == "desktop.click" && click.description == "Click desktop element @e5")
        #expect(click.targetRole == "button" && click.requiresApproval)
        let type = DesktopActionCatalog.typeText()
        #expect(type.id == "desktop.typeText" && type.risk == .modify && type.targetRole == "textbox")
        #expect(type.requiresApproval && type.requiresPostcondition && type.description == "Type text into desktop field")
        let nav = DesktopActionCatalog.navigate(windowID: "w1")
        #expect(nav.id == "desktop.navigate" && nav.description == "Focus desktop window w1")
        #expect(!nav.requiresApproval && nav.targetRole == nil)
        #expect(DesktopActionCatalog.click(token: "t", id: "c.custom").id == "c.custom")
        #expect(DesktopActionCatalog.typeText(id: "t.custom").id == "t.custom")
        #expect(DesktopActionCatalog.navigate(windowID: "w", id: "n.custom").id == "n.custom")
    }

    @Test("Desktop parser: token/ref fallback, defaults, empty-token skip, invalid input")
    func desktopParser() throws {
        let json = """
        {"tree":[{"ref":"@r1","role":"button","label":"A"},{"token":"@t2","value":"V"},{"role":"x"},{"token":"","ref":"@r9"}]}
        """
        let snap = try DesktopSnapshotParser.parse(data: Data(json.utf8), window: Self.main)
        #expect(snap.window == Self.main)
        #expect(snap.elements == [
            DesktopElementSnapshot(token: "@r1", role: "button", label: "A"),
            DesktopElementSnapshot(token: "@t2", role: "unknown", label: "", value: "V")
        ])
        let both = """
        {"elements":[{"token":"@e1"}],"tree":[{"token":"@t1"}]}
        """
        #expect(try DesktopSnapshotParser.parse(data: Data(both.utf8), window: Self.main).elements.map(\.token) == ["@e1"])
        for raw in ["", "{", "[]", "42"] {
            #expect(try DesktopSnapshotParser.parse(data: Data(raw.utf8), window: Self.main).elements.isEmpty)
        }
    }

    @Test("Integration: desktop bridge drives a click through the controller with approval and verify")
    func desktopEndToEnd() async throws {
        let host = host(windows: [Self.main])
        let bridge = DesktopSemanticBridge(provider: host)
        let controller = ComputerUseController(observationProvider: bridge, permissionPolicy: AdapterAllowAll())
        let click = DesktopActionCatalog.click(token: "@e1")
        let execute: @Sendable (SemanticActionDescriptor) async throws -> SemanticActionResult = { descriptor in
            try await bridge.activate(token: "@e1", window: Self.main)
            return SemanticActionResult(actionID: descriptor.id, succeeded: true, message: "clicked")
        }
        // Catalog click has no postconditionID, so the throwing variant refuses it.
        await #expect(throws: ComputerUseError.invalidDescriptor("desktop.click")) {
            try await ComputerUseCatalog(actions: [click]).registerOrThrow(on: controller, execute: execute)
        }
        var verified = click
        verified.postconditionID = "still-ok"
        try await ComputerUseCatalog(actions: [verified]).registerOrThrow(
            on: controller,
            execute: execute,
            verifiers: ["still-ok": ComputerUsePostcondition(id: "still-ok") { result, snapshot in
                result.message == "clicked" && snapshot?.screenID == "com.example.app/w-main"
            }]
        )
        _ = try await controller.observe()
        let result = try await controller.execute(actionID: "desktop.click")
        #expect(result.message == "clicked")
        #expect(await host.calls == [.activate("@e1", "w-main")])
    }
}

@Suite("Catalog contracts")
struct CatalogContractTests {
    private struct EchoBridge: ComputerUseAppIntentBridge {
        func descriptor(for intentID: String) -> SemanticActionDescriptor? {
            intentID.hasPrefix("Known") ? SemanticActionDescriptor(id: "intent.\(intentID)", description: intentID, risk: .read) : nil
        }
    }

    @Test("Empty catalogs register nothing; bridging preserves intent order and duplicates")
    func emptyAndBridgeOrder() async throws {
        let controller = ComputerUseController(permissionPolicy: AdapterAllowAll())
        #expect(await ComputerUseCatalog().register(on: controller) { _ in SemanticActionResult(actionID: "", succeeded: true) }.isEmpty)
        try await ComputerUseCatalog().registerOrThrow(on: controller) { _ in SemanticActionResult(actionID: "", succeeded: true) }
        #expect(await controller.availableActions().isEmpty)
        let bridged = ComputerUseCatalog(bridging: EchoBridge(), intentIDs: ["KnownB", "Nope", "KnownA", "KnownB"])
        #expect(bridged.actions.map(\.id) == ["intent.KnownB", "intent.KnownA", "intent.KnownB"])
        #expect(ComputerUseCatalog(bridging: EchoBridge(), intentIDs: []).actions.isEmpty)
    }

    @Test("Shared execute closure receives the matching descriptor")
    func executeReceivesDescriptor() async throws {
        let controller = ComputerUseController(permissionPolicy: AdapterAllowAll())
        let catalog = ComputerUseCatalog(actions: [
            SemanticActionDescriptor(id: "a.read", description: "Alpha", risk: .read),
            SemanticActionDescriptor(id: "b.read", description: "Beta", risk: .navigate)
        ])
        let outcomes = await catalog.register(on: controller) { descriptor in
            SemanticActionResult(actionID: descriptor.id, succeeded: true, message: descriptor.description)
        }
        #expect(outcomes == ["a.read": true, "b.read": true])
        #expect(try await controller.execute(actionID: "a.read").message == "Alpha")
        #expect(try await controller.execute(actionID: "b.read").message == "Beta")
    }

    @Test("registerOrThrow keeps descriptors registered before the first refusal")
    func registerOrThrowPartial() async {
        let controller = ComputerUseController(permissionPolicy: AdapterAllowAll())
        let catalog = ComputerUseCatalog(actions: [
            SemanticActionDescriptor(id: "first.ok", description: "", risk: .read),
            SemanticActionDescriptor(id: "bad id", description: "", risk: .read),
            SemanticActionDescriptor(id: "never.reached", description: "", risk: .read)
        ])
        await #expect(throws: ComputerUseError.invalidDescriptor("bad id")) {
            try await catalog.registerOrThrow(on: controller) { d in SemanticActionResult(actionID: d.id, succeeded: true) }
        }
        #expect(await controller.isRegistered(id: "first.ok"))
        #expect(await controller.isRegistered(id: "never.reached") == false)
    }

    @Test("Unresolvable postcondition IDs refuse modify+ but not read descriptors")
    func unresolvedPostcondition() async {
        let controller = ComputerUseController(permissionPolicy: AdapterAllowAll())
        let catalog = ComputerUseCatalog(actions: [
            SemanticActionDescriptor(id: "r.ok", description: "", risk: .read, postconditionID: "missing"),
            SemanticActionDescriptor(id: "x.ext", description: "", risk: .external, postconditionID: "missing")
        ])
        let outcomes = await catalog.register(
            on: controller,
            execute: { d in SemanticActionResult(actionID: d.id, succeeded: true) },
            verifiers: ["other": ComputerUsePostcondition(id: "other") { _, _ in true }]
        )
        #expect(outcomes == ["r.ok": true, "x.ext": false])
    }
}
