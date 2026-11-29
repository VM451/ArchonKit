import Foundation
import Testing
import ArchonComputerUse

private func roundTrip<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

@Suite("Value type contracts")
struct ValueTypeContractTests {
    @Test("Risk, session state, and page kind raw values are stable wire strings")
    func enumRawValues() throws {
        #expect(ComputerUseRisk.allCases.map(\.rawValue) == ["read", "navigate", "modify", "sensitive", "destructive", "external"])
        #expect(ComputerUseRisk(rawValue: "unknown") == nil)
        let states: [ComputerUseSessionState] = [.idle, .observing, .executing, .paused, .stopped]
        #expect(states.map(\.rawValue) == ["idle", "observing", "executing", "paused", "stopped"])
        #expect(ComputerUseSessionState(rawValue: "running") == nil)
        #expect(BrowserPageKind.web.rawValue == "web")
        #expect(BrowserPageKind.pdf.rawValue == "pdf")
        for risk in ComputerUseRisk.allCases { #expect(try roundTrip(risk) == risk) }
        for state in states { #expect(try roundTrip(state) == state) }
        #expect(try roundTrip(BrowserPageKind.pdf) == .pdf)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ComputerUseRisk.self, from: Data(#""admin""#.utf8))
        }
    }

    @Test("Semantic element and snapshot round-trip every field")
    func semanticRoundTrip() throws {
        let element = SemanticElement(id: "e1", role: "textbox", label: "Name", value: "Ada")
        #expect(element.value == "Ada")
        #expect(SemanticElement(id: "e2", role: "button", label: "Go").value == nil)
        #expect(try roundTrip(element) == element)
        #expect(Set([element, element]).count == 1)

        let captured = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = SemanticSnapshot(screenID: "s", elements: [element], capturedAt: captured, revision: .max)
        let decoded = try roundTrip(snapshot)
        #expect(decoded == snapshot)
        #expect(decoded.revision == UInt64.max)
        #expect(decoded.capturedAt == captured)
        let defaults = SemanticSnapshot(screenID: "d", elements: [])
        #expect(defaults.revision == 0)
        #expect(abs(defaults.capturedAt.timeIntervalSinceNow) < 5)
    }

    @Test("Approval defaults to a 300 s window with inclusive bounds")
    func approvalWindow() throws {
        let issued = Date(timeIntervalSince1970: 1_000)
        let approval = ComputerUseApproval(actionID: "a", issuedAt: issued)
        #expect(approval.expiresAt == issued.addingTimeInterval(300))
        #expect(approval.isValid(at: issued))
        #expect(approval.isValid(at: issued.addingTimeInterval(300)))
        #expect(!approval.isValid(at: issued.addingTimeInterval(-0.001)))
        #expect(!approval.isValid(at: issued.addingTimeInterval(300.001)))
        let custom = ComputerUseApproval(actionID: "a", issuedAt: issued, expiresAt: issued.addingTimeInterval(5))
        #expect(!custom.isValid(at: issued.addingTimeInterval(6)))
        let inverted = ComputerUseApproval(actionID: "a", issuedAt: issued, expiresAt: issued.addingTimeInterval(-1))
        #expect(!inverted.isValid(at: issued))
        #expect(try roundTrip(custom) == custom)
    }

    @Test("Action results and fallback requests round-trip with defaults")
    func resultAndFallbackRoundTrip() throws {
        let result = SemanticActionResult(actionID: "a", succeeded: false)
        #expect(result.message == "")
        #expect(try roundTrip(result) == result)
        let request = ComputerUseFallbackRequest(actionID: "a", reason: "no surface", uncertainty: 0.25)
        #expect(request.maximumAttempts == 1)
        #expect(try roundTrip(request) == request)
        #expect(request != ComputerUseFallbackRequest(actionID: "a", reason: "no surface", uncertainty: 0.25, maximumAttempts: 2))
    }

    @Test("SemanticAction stores every initializer argument")
    func semanticActionFields() async throws {
        let action = SemanticAction(
            id: "a", description: "desc", risk: .external, targetElementID: "t",
            precondition: { $0 == nil },
            verify: { result, _ in result.succeeded }
        ) {
            SemanticActionResult(actionID: "a", succeeded: true, message: "ran")
        }
        #expect(action.id == "a")
        #expect(action.description == "desc")
        #expect(action.risk == .external)
        #expect(action.targetElementID == "t")
        #expect(await action.precondition?(nil) == true)
        let result = try await action.execute()
        #expect(result.message == "ran")
        #expect(await action.verify?(result, nil) == true)
        let bare = SemanticAction(id: "b", description: "", risk: .read) { SemanticActionResult(actionID: "b", succeeded: true) }
        #expect(bare.precondition == nil && bare.verify == nil && bare.targetElementID == nil)
    }

    @Test("Execution limits defaults and clamping")
    func limitsDefaultsAndClamping() throws {
        let defaults = ComputerUseExecutionLimits.default
        #expect(defaults.maximumActionsPerSession == 100)
        #expect(defaults.maximumActionIDLength == 128)
        #expect(defaults.maximumElementsPerSnapshot == 1_000)
        #expect(defaults == ComputerUseExecutionLimits())
        let clamped = ComputerUseExecutionLimits(maximumActionsPerSession: 0, maximumActionIDLength: -1, maximumElementsPerSnapshot: .min)
        #expect(clamped.maximumActionsPerSession == 1)
        #expect(clamped.maximumActionIDLength == 1)
        #expect(clamped.maximumElementsPerSnapshot == 1)
        let custom = ComputerUseExecutionLimits(maximumActionsPerSession: 7, maximumActionIDLength: 9, maximumElementsPerSnapshot: 11)
        #expect(try roundTrip(custom) == custom)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ComputerUseExecutionLimits.self, from: Data(#"{"maximumActionsPerSession":1}"#.utf8))
        }
    }

    @Test("Action-ID allowlist: length is UTF-8 bytes; only alphanumerics and .-_")
    func actionIDAllowlist() {
        let limits = ComputerUseExecutionLimits(maximumActionIDLength: 4)
        #expect(limits.isValidActionID("ab.d"))
        #expect(limits.isValidActionID("a-_9"))
        #expect(!limits.isValidActionID("abcde"))
        #expect(!limits.isValidActionID(""))
        // "é" is 2 UTF-8 bytes: 3 scalars but 5 bytes exceeds 4.
        #expect(limits.isValidActionID("éa"))
        #expect(!limits.isValidActionID("ééa"))
        let wide = ComputerUseExecutionLimits.default
        for bad in ["a b", "a/b", "a\\b", "a:b", "a$b", "a;b", "a\nb", "a\u{0}b", "@e1", "a*b", "a?b", "a'b", "a\"b"] {
            #expect(!wide.isValidActionID(bad), "\(bad.debugDescription) must be refused")
        }
        #expect(wide.isValidActionID(String(repeating: "a", count: 128)))
        #expect(!wide.isValidActionID(String(repeating: "a", count: 129)))
        // Observed: CharacterSet.alphanumerics admits non-ASCII letters/digits.
        #expect(wide.isValidActionID("ไทย"))
    }

    @Test("Every error case has a distinct description that names the subject")
    func errorDescriptions() {
        let cases: [(ComputerUseError, String?)] = [
            (.actionNotFound("x1"), "x1"), (.permissionDenied("x2"), "x2"), (.observationUnavailable, nil),
            (.approvalRequired("x3"), "x3"), (.staleObservation("x4"), "x4"), (.verificationFailed("x5"), "x5"),
            (.actionCancelled("x6"), "x6"), (.limitsExceeded("x7"), "x7"), (.invalidDescriptor("x8"), "x8"), (.stopped, nil)
        ]
        let descriptions = cases.map { $0.0.errorDescription ?? "" }
        #expect(Set(descriptions).count == cases.count)
        #expect(descriptions.allSatisfy { !$0.isEmpty })
        for (error, subject) in cases {
            #expect(error.localizedDescription == error.errorDescription)
            if let subject { #expect(error.errorDescription?.hasSuffix(subject) == true) }
        }
        #expect(ComputerUseError.actionNotFound("a") != .actionNotFound("b"))
        #expect(ComputerUseError.actionNotFound("a") != .permissionDenied("a"))
    }

    @Test("Descriptor defaults and postcondition requirement per risk")
    func descriptorDefaults() async {
        let descriptor = SemanticActionDescriptor(id: "a", description: "d", risk: .sensitive)
        #expect(descriptor.targetRole == nil)
        #expect(descriptor.requiresApproval == false)
        #expect(descriptor.postconditionID == nil)
        var mutated = descriptor
        mutated.risk = .read
        #expect(!mutated.requiresPostcondition)
        #expect(mutated != descriptor)
        let condition = ComputerUsePostcondition(id: "p") { result, snapshot in result.succeeded && snapshot == nil }
        #expect(condition.id == "p")
        #expect(await condition.verify(SemanticActionResult(actionID: "a", succeeded: true), nil))
        #expect(await condition.verify(SemanticActionResult(actionID: "a", succeeded: false), nil) == false)
    }

    @Test("Browser and desktop snapshot value types keep their fields")
    func adapterValueTypes() throws {
        let element = BrowserElementSnapshot(ref: "@e1", role: "link", label: "Docs", value: "v", url: "https://example.com/docs")
        #expect(try roundTrip(element) == element)
        #expect(BrowserElementSnapshot(ref: "@e2", role: "r", label: "l").url == nil)
        let page = BrowserSnapshot(title: "T", url: URL(string: "https://example.com")!)
        #expect(page.kind == .web)
        #expect(page.elements.isEmpty)
        #expect(BrowserSnapshot(title: "P", url: URL(string: "file:///a.pdf")!, kind: .pdf).kind == .pdf)

        let window = DesktopWindow(pid: 42, windowID: "w", appIdentifier: "com.example", title: "Main")
        #expect(try roundTrip(window) == window)
        #expect(Set([window, window]).count == 1)
        let token = DesktopElementSnapshot(token: "@e3", role: "button", label: "OK")
        #expect(token.value == nil)
        #expect(try roundTrip(token) == token)
        let desktop = DesktopSnapshot(window: window)
        #expect(desktop.window == window)
        #expect(desktop.elements.isEmpty)
    }
}
