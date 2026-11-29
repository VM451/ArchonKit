import Foundation
import Testing
import ArchonComputerUse
import ArchonCore

private struct ContractAllowAll: ComputerUsePermissionPolicy {
    func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { true }
}

private struct ContractNoApproval: ComputerUsePermissionPolicy {
    func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { true }
    func approval(for risk: ComputerUseRisk, action: SemanticAction) async -> ComputerUseApproval? { nil }
}

private struct ContractFixedApproval: ComputerUsePermissionPolicy {
    let issuedOffset: TimeInterval
    let lifetime: TimeInterval
    func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { true }
    func approval(for risk: ComputerUseRisk, action: SemanticAction) async -> ComputerUseApproval? {
        let issued = Date().addingTimeInterval(issuedOffset)
        return ComputerUseApproval(actionID: action.id, issuedAt: issued, expiresAt: issued.addingTimeInterval(lifetime))
    }
}

/// Denies `.destructive` only; used to prove denials do not consume the budget.
private struct ContractDenyDestructive: ComputerUsePermissionPolicy {
    func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { risk != .destructive }
}

private struct ContractFixedSnapshot: ComputerUseObservationProvider {
    let snapshot: SemanticSnapshot
    func captureSnapshot() async throws -> SemanticSnapshot { snapshot }
}

private struct ContractObservationFailure: Error, Equatable {}

private struct ContractFailingObservation: ComputerUseObservationProvider {
    func captureSnapshot() async throws -> SemanticSnapshot { throw ContractObservationFailure() }
}

/// Succeeds for the first `successes` captures, then throws.
private actor ContractCountingObservation: ComputerUseObservationProvider {
    private let snapshot: SemanticSnapshot
    private let successes: Int
    private(set) var captures = 0

    init(snapshot: SemanticSnapshot, successes: Int) {
        self.snapshot = snapshot
        self.successes = successes
    }

    func captureSnapshot() async throws -> SemanticSnapshot {
        captures += 1
        guard captures <= successes else { throw ContractObservationFailure() }
        return SemanticSnapshot(screenID: snapshot.screenID, elements: snapshot.elements, revision: UInt64(captures))
    }
}

private actor ContractAuditSink: ArchonAuditSink {
    private(set) var events: [ArchonAuditEvent] = []
    func record(_ event: ArchonAuditEvent) { events.append(event) }
}

private actor ContractBox<Value: Sendable> {
    private(set) var values: [Value] = []
    func append(_ value: Value) { values.append(value) }
}

private actor ContractGate {
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var entered = false

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { enteredContinuation = $0 }
    }

    func enterAndWait() async {
        entered = true
        enteredContinuation?.resume()
        enteredContinuation = nil
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private struct ContractHostError: Error, Equatable {
    let code: Int
}

private func succeed(_ id: String, message: String = "") -> SemanticAction {
    SemanticAction(id: id, description: id, risk: .navigate) {
        SemanticActionResult(actionID: id, succeeded: true, message: message)
    }
}

private let homeSnapshot = SemanticSnapshot(
    screenID: "home",
    elements: [SemanticElement(id: "compose", role: "button", label: "Compose")]
)

@Suite("Controller contract: registry")
struct ControllerRegistryContractTests {
    @Test("Unregistered valid IDs throw actionNotFound")
    func unregisteredActionNotFound() async {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        await #expect(throws: ComputerUseError.actionNotFound("missing.action")) {
            try await controller.execute(actionID: "missing.action")
        }
    }

    @Test("Invalid IDs are refused by execute before lookup")
    func invalidExecuteIDIsLimitsExceeded() async {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        for bad in ["", "a b", "../x", "x/y", "$(rm)", String(repeating: "a", count: 129)] {
            await #expect(throws: ComputerUseError.limitsExceeded(bad)) {
                try await controller.execute(actionID: bad)
            }
        }
    }

    @Test("Re-registering an ID replaces the earlier action")
    func reRegistrationReplaces() async throws {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(succeed("screen.open", message: "first")))
        #expect(await controller.register(succeed("screen.open", message: "second")))
        #expect(await controller.availableActions().count == 1)
        let result = try await controller.execute(actionID: "screen.open")
        #expect(result.message == "second")
    }

    @Test("removeAction unregisters; availableActions is sorted by ID")
    func removeAndList() async {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        for id in ["c.one", "a.one", "b.one"] { #expect(await controller.register(succeed(id))) }
        #expect(await controller.availableActions().map(\.id) == ["a.one", "b.one", "c.one"])
        await controller.removeAction(id: "b.one")
        await controller.removeAction(id: "never.registered")
        #expect(await controller.isRegistered(id: "b.one") == false)
        #expect(await controller.availableActions().map(\.id) == ["a.one", "c.one"])
        await #expect(throws: ComputerUseError.actionNotFound("b.one")) {
            try await controller.execute(actionID: "b.one")
        }
    }

    @Test("executionLimits exposes the configured limits")
    func executionLimitsProperty() async {
        let limits = ComputerUseExecutionLimits(maximumActionsPerSession: 3, maximumActionIDLength: 8, maximumElementsPerSnapshot: 9)
        let controller = ComputerUseController(limits: limits)
        #expect(await controller.executionLimits == limits)
        #expect(await ComputerUseController().executionLimits == .default)
    }

    @Test("Custom ID length limit applies to register and execute")
    func customIDLengthLimit() async {
        let controller = ComputerUseController(
            permissionPolicy: ContractAllowAll(),
            limits: ComputerUseExecutionLimits(maximumActionIDLength: 4)
        )
        #expect(await controller.register(succeed("abcd")))
        #expect(await controller.register(succeed("abcde")) == false)
        await #expect(throws: ComputerUseError.limitsExceeded("abcde")) {
            try await controller.execute(actionID: "abcde")
        }
    }

    @Test("Descriptor registration: modify+ needs verify; read installs no precondition")
    func descriptorRegistration() async throws {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        let modify = SemanticActionDescriptor(id: "doc.edit", description: "Edit", risk: .modify)
        #expect(await controller.register(descriptor: modify, execute: {
            SemanticActionResult(actionID: "doc.edit", succeeded: true)
        }) == false)
        #expect(await controller.isRegistered(id: "doc.edit") == false)
        #expect(await controller.register(descriptor: modify, execute: {
            SemanticActionResult(actionID: "doc.edit", succeeded: true)
        }, verify: { result, _ in result.succeeded }))

        let read = SemanticActionDescriptor(id: "doc.read", description: "Read", risk: .read)
        #expect(await controller.register(descriptor: read, execute: {
            SemanticActionResult(actionID: "doc.read", succeeded: true, message: "ok")
        }))
        let registered = try #require(await controller.availableActions().first { $0.id == "doc.read" })
        #expect(registered.precondition == nil)
        #expect(registered.targetElementID == nil)
        #expect(registered.description == "Read")
        #expect(registered.risk == .read)
        #expect(try await controller.execute(actionID: "doc.read").message == "ok")
        #expect(try await controller.execute(actionID: "doc.edit").succeeded)
    }

    @Test("Descriptor targetRole precondition reads the last observed snapshot")
    func descriptorTargetRoleUsesLastSnapshot() async throws {
        let controller = ComputerUseController(
            observationProvider: ContractFixedSnapshot(snapshot: homeSnapshot),
            permissionPolicy: ContractAllowAll()
        )
        let descriptor = SemanticActionDescriptor(id: "compose.open", description: "Open", risk: .navigate, targetRole: "button")
        #expect(await controller.register(descriptor: descriptor, execute: {
            SemanticActionResult(actionID: "compose.open", succeeded: true)
        }))
        // No observation yet: the precondition sees nil and fails closed.
        await #expect(throws: ComputerUseError.staleObservation("compose.open")) {
            try await controller.execute(actionID: "compose.open")
        }
        _ = try await controller.observe()
        #expect(try await controller.execute(actionID: "compose.open").succeeded)
    }
}

@Suite("Controller contract: execution")
struct ControllerExecutionContractTests {
    @Test("Default controller uses the read-only policy")
    func defaultPolicyIsReadOnly() async throws {
        let controller = ComputerUseController()
        #expect(await controller.register(SemanticAction(id: "record.edit", description: "Edit", risk: .modify) {
            SemanticActionResult(actionID: "record.edit", succeeded: true)
        }))
        #expect(await controller.register(succeed("record.view")))
        await #expect(throws: ComputerUseError.permissionDenied("record.edit")) {
            try await controller.execute(actionID: "record.edit")
        }
        #expect(try await controller.execute(actionID: "record.view").succeeded)
    }

    @Test("Read-only policy allows exactly read and navigate", arguments: ComputerUseRisk.allCases)
    func readOnlyPolicyMatrix(risk: ComputerUseRisk) async {
        let policy = ReadOnlyComputerUsePolicy()
        let action = SemanticAction(id: "x", description: "x", risk: risk) {
            SemanticActionResult(actionID: "x", succeeded: true)
        }
        let allowed = await policy.allows(risk, action: action)
        #expect(allowed == (risk == .read || risk == .navigate))
        let approval = await policy.approval(for: risk, action: action)
        #expect((approval != nil) == allowed)
        if let approval {
            #expect(approval.actionID == "x")
            #expect(approval.expiresAt.timeIntervalSince(approval.issuedAt) == 300)
            #expect(approval.isValid())
        }
        #expect(await policy.allowsFallback(ComputerUseFallbackRequest(actionID: "x", reason: "r", uncertainty: 0)) == false)
    }

    @Test("A nil approval from the policy is denied and audited")
    func nilApprovalDenied() async {
        let sink = ContractAuditSink()
        let controller = ComputerUseController(permissionPolicy: ContractNoApproval(), auditSink: sink)
        #expect(await controller.register(succeed("screen.open")))
        await #expect(throws: ComputerUseError.permissionDenied("screen.open")) {
            try await controller.execute(actionID: "screen.open")
        }
        let events = await sink.events
        #expect(events.count == 1)
        #expect(events.first?.category == "computer-use")
        #expect(events.first?.outcome == "denied")
        #expect(events.first?.metadata["risk"] == "navigate")
    }

    @Test("Approvals issued in the future or already expired are denied")
    func invalidApprovalWindowsDenied() async {
        for policy in [ContractFixedApproval(issuedOffset: 60, lifetime: 300), ContractFixedApproval(issuedOffset: -120, lifetime: 60)] {
            let controller = ComputerUseController(permissionPolicy: policy)
            #expect(await controller.register(succeed("screen.open")))
            await #expect(throws: ComputerUseError.permissionDenied("screen.open")) {
                try await controller.execute(actionID: "screen.open")
            }
        }
    }

    @Test("Targeted actions without an observation provider fail closed")
    func targetedWithoutProvider() async {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(SemanticAction(id: "compose.open", description: "Open", risk: .navigate, targetElementID: "compose") {
            SemanticActionResult(actionID: "compose.open", succeeded: true)
        }))
        await #expect(throws: ComputerUseError.observationUnavailable) {
            try await controller.execute(actionID: "compose.open")
        }
        #expect(await controller.state == .idle)
    }

    @Test("Targeted actions fail stale when the element is missing or the precondition rejects")
    func targetedStaleCases() async throws {
        let controller = ComputerUseController(
            observationProvider: ContractFixedSnapshot(snapshot: homeSnapshot),
            permissionPolicy: ContractAllowAll()
        )
        let executed = ExecutionCounter()
        #expect(await controller.register(SemanticAction(id: "missing.target", description: "x", risk: .navigate, targetElementID: "absent") {
            await executed.increment()
            return SemanticActionResult(actionID: "missing.target", succeeded: true)
        }))
        #expect(await controller.register(SemanticAction(
            id: "rejected.target", description: "x", risk: .navigate, targetElementID: "compose",
            precondition: { snapshot in snapshot?.revision == 99 }
        ) {
            await executed.increment()
            return SemanticActionResult(actionID: "rejected.target", succeeded: true)
        }))
        await #expect(throws: ComputerUseError.staleObservation("missing.target")) {
            try await controller.execute(actionID: "missing.target")
        }
        await #expect(throws: ComputerUseError.staleObservation("rejected.target")) {
            try await controller.execute(actionID: "rejected.target")
        }
        #expect(await executed.count == 0)
        #expect(await controller.lastSnapshot == homeSnapshot)
        #expect(await controller.state == .idle)
    }

    @Test("Untargeted preconditions receive lastSnapshot (nil before any observation)")
    func untargetedPreconditionReceivesLastSnapshot() async throws {
        let seen = ContractBox<String?>()
        let controller = ComputerUseController(
            observationProvider: ContractFixedSnapshot(snapshot: homeSnapshot),
            permissionPolicy: ContractAllowAll()
        )
        #expect(await controller.register(SemanticAction(
            id: "probe", description: "x", risk: .read,
            precondition: { snapshot in
                await seen.append(snapshot?.screenID)
                return true
            }
        ) {
            SemanticActionResult(actionID: "probe", succeeded: true)
        }))
        _ = try await controller.execute(actionID: "probe")
        _ = try await controller.execute(actionID: "probe")
        // First call: no prior observation. Second call: the post-action observation of the first.
        #expect(await seen.values == [nil, "home"])
    }

    @Test("Unsuccessful host results fail as verificationFailed and do not consume budget")
    func unsuccessfulResult() async throws {
        let sink = ContractAuditSink()
        let controller = ComputerUseController(
            permissionPolicy: ContractAllowAll(),
            auditSink: sink,
            limits: ComputerUseExecutionLimits(maximumActionsPerSession: 1)
        )
        #expect(await controller.register(SemanticAction(id: "doc.fail", description: "x", risk: .read) {
            SemanticActionResult(actionID: "doc.fail", succeeded: false, message: "nope")
        }))
        #expect(await controller.register(succeed("doc.ok")))
        await #expect(throws: ComputerUseError.verificationFailed("doc.fail")) {
            try await controller.execute(actionID: "doc.fail")
        }
        #expect(await controller.state == .idle)
        #expect(try await controller.execute(actionID: "doc.ok").succeeded)
        await #expect(throws: ComputerUseError.limitsExceeded("doc.ok")) {
            try await controller.execute(actionID: "doc.ok")
        }
        #expect(await sink.events.map(\.outcome) == ["succeeded"])
    }

    @Test("Host execute errors propagate unchanged and reset state")
    func hostErrorPropagates() async throws {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(SemanticAction(id: "doc.throw", description: "x", risk: .read) {
            throw ContractHostError(code: 42)
        }))
        await #expect(throws: ContractHostError(code: 42)) {
            try await controller.execute(actionID: "doc.throw")
        }
        #expect(await controller.state == .idle)
        #expect(await controller.register(succeed("doc.next")))
        #expect(try await controller.execute(actionID: "doc.next").succeeded)
    }

    @Test("Denied actions do not consume the session budget")
    func deniedDoesNotConsumeBudget() async throws {
        let controller = ComputerUseController(
            permissionPolicy: ContractDenyDestructive(),
            limits: ComputerUseExecutionLimits(maximumActionsPerSession: 1)
        )
        #expect(await controller.register(SemanticAction(id: "doc.delete", description: "x", risk: .destructive) {
            SemanticActionResult(actionID: "doc.delete", succeeded: true)
        }))
        #expect(await controller.register(succeed("doc.open")))
        for _ in 0..<3 {
            await #expect(throws: ComputerUseError.permissionDenied("doc.delete")) {
                try await controller.execute(actionID: "doc.delete")
            }
        }
        #expect(try await controller.execute(actionID: "doc.open").succeeded)
    }

    @Test("Budget is shared by execute, start, and resume")
    func budgetSharedAcrossEntryPoints() async throws {
        let controller = ComputerUseController(
            permissionPolicy: ContractAllowAll(),
            limits: ComputerUseExecutionLimits(maximumActionsPerSession: 3)
        )
        #expect(await controller.register(succeed("a.b")))
        _ = try await controller.execute(actionID: "a.b")
        _ = try await controller.start(actionID: "a.b")
        _ = try await controller.resume(actionID: "a.b")
        await #expect(throws: ComputerUseError.limitsExceeded("a.b")) {
            try await controller.start(actionID: "a.b")
        }
    }

    @Test("Post-action observation feeds verify; its failure fails verification")
    func postActionObservation() async throws {
        let observation = ContractCountingObservation(snapshot: homeSnapshot, successes: 1)
        let received = ContractBox<UInt64?>()
        let controller = ComputerUseController(observationProvider: observation, permissionPolicy: ContractAllowAll())
        #expect(await controller.register(SemanticAction(
            id: "doc.save", description: "x", risk: .modify,
            verify: { _, snapshot in
                await received.append(snapshot?.revision)
                return true
            }
        ) {
            SemanticActionResult(actionID: "doc.save", succeeded: true)
        }))
        _ = try await controller.execute(actionID: "doc.save")
        #expect(await received.values == [1])
        #expect(await controller.lastSnapshot?.revision == 1)

        await #expect(throws: ComputerUseError.verificationFailed("doc.save")) {
            try await controller.execute(actionID: "doc.save")
        }
        #expect(await observation.captures == 2)
        #expect(await received.values == [1])
        #expect(await controller.state == .idle)
    }

    @Test("verify receives a nil snapshot when no observation provider exists")
    func verifyWithoutProvider() async throws {
        let received = ContractBox<Bool>()
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(SemanticAction(
            id: "doc.save", description: "x", risk: .modify,
            verify: { result, snapshot in
                await received.append(snapshot == nil)
                return result.message == "saved"
            }
        ) {
            SemanticActionResult(actionID: "doc.save", succeeded: true, message: "saved")
        }))
        #expect(try await controller.execute(actionID: "doc.save").message == "saved")
        #expect(await received.values == [true])
    }
}

@Suite("Controller contract: observation")
struct ControllerObservationContractTests {
    @Test("observe() without a provider throws observationUnavailable")
    func observeWithoutProvider() async {
        let controller = ComputerUseController()
        await #expect(throws: ComputerUseError.observationUnavailable) {
            try await controller.observe()
        }
        #expect(await controller.state == .idle)
        #expect(await controller.lastSnapshot == nil)
    }

    @Test("Provider errors propagate and leave the session idle")
    func providerErrorPropagates() async {
        let controller = ComputerUseController(observationProvider: ContractFailingObservation())
        await #expect(throws: ContractObservationFailure()) {
            try await controller.observe()
        }
        #expect(await controller.state == .idle)
    }

    @Test("Snapshot element limit is inclusive; oversize does not replace lastSnapshot")
    func snapshotLimitBoundary() async throws {
        let exact = SemanticSnapshot(screenID: "grid", elements: (0..<3).map { SemanticElement(id: "e\($0)", role: "cell", label: "c") })
        let controller = ComputerUseController(
            observationProvider: ContractFixedSnapshot(snapshot: exact),
            limits: ComputerUseExecutionLimits(maximumElementsPerSnapshot: 3)
        )
        #expect(try await controller.observe().elements.count == 3)
        #expect(await controller.lastSnapshot == exact)

        let tooBig = SemanticSnapshot(screenID: "big", elements: (0..<4).map { SemanticElement(id: "e\($0)", role: "cell", label: "c") })
        let small = ComputerUseController(
            observationProvider: ContractFixedSnapshot(snapshot: tooBig),
            limits: ComputerUseExecutionLimits(maximumElementsPerSnapshot: 3)
        )
        await #expect(throws: ComputerUseError.limitsExceeded("snapshot.big")) {
            try await small.observe()
        }
        #expect(await small.lastSnapshot == nil)
        #expect(await small.state == .idle)
    }
}

@Suite("Controller contract: lifecycle and concurrency")
struct ControllerLifecycleContractTests {
    @Test("pause() while idle is a no-op")
    func pauseWhileIdle() async {
        let controller = ComputerUseController()
        await controller.pause()
        #expect(await controller.state == .idle)
    }

    @Test("stop() while idle refuses execute and start until resume")
    func stopWhileIdle() async throws {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(succeed("a.b")))
        await controller.stop()
        #expect(await controller.state == .stopped)
        await #expect(throws: ComputerUseError.stopped) { try await controller.start(actionID: "a.b") }
        await #expect(throws: ComputerUseError.stopped) { try await controller.execute(actionID: "a.b") }
        #expect(try await controller.resume(actionID: "a.b").succeeded)
        #expect(await controller.state == .idle)
    }

    @Test("pause() cancels the host task, fails the action, and resume re-executes")
    func pauseCancelsCooperativeTask() async throws {
        let gate = ContractGate()
        let sawCancellation = ContractBox<Bool>()
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(SemanticAction(id: "slow", description: "x", risk: .navigate) {
            await gate.enterAndWait()
            await sawCancellation.append(Task.isCancelled)
            return SemanticActionResult(actionID: "slow", succeeded: true)
        }))
        #expect(await controller.register(succeed("fast")))

        let execution = Task { try await controller.execute(actionID: "slow") }
        await gate.waitUntilEntered()
        await controller.pause()
        #expect(await controller.state == .paused)
        await gate.release()
        await #expect(throws: ComputerUseError.actionCancelled("slow")) { try await execution.value }
        #expect(await sawCancellation.values == [true])
        #expect(await controller.state == .paused)

        #expect(try await controller.resume(actionID: "fast").succeeded)
        #expect(await controller.state == .idle)
    }

    @Test("A fresh execute after pause supersedes the pause")
    func executeAfterPause() async throws {
        let gate = ContractGate()
        let controller = ComputerUseController(
            observationProvider: ContractFixedSnapshot(snapshot: homeSnapshot),
            permissionPolicy: ContractAllowAll()
        )
        #expect(await controller.register(SemanticAction(id: "slow", description: "x", risk: .navigate) {
            await gate.enterAndWait()
            return SemanticActionResult(actionID: "slow", succeeded: true)
        }))
        #expect(await controller.register(SemanticAction(id: "targeted", description: "x", risk: .navigate, targetElementID: "compose") {
            SemanticActionResult(actionID: "targeted", succeeded: true)
        }))
        let execution = Task { try await controller.execute(actionID: "slow") }
        await gate.waitUntilEntered()
        await controller.pause()
        await gate.release()
        _ = try? await execution.value
        #expect(await controller.state == .paused)
        #expect(try await controller.execute(actionID: "targeted").succeeded)
        #expect(await controller.state == .idle)
    }

    @Test("resume(actionID:) on an idle controller is a plain execute")
    func resumeWhileIdle() async throws {
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(succeed("a.b", message: "m")))
        #expect(try await controller.resume(actionID: "a.b").message == "m")
        #expect(await controller.state == .idle)
    }

    @Test("Concurrent executions while one runs are all rejected; the runner succeeds")
    func manyConcurrentExecutionsRejected() async throws {
        let gate = ContractGate()
        let runs = ExecutionCounter()
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(SemanticAction(id: "slow", description: "x", risk: .navigate) {
            await runs.increment()
            await gate.enterAndWait()
            return SemanticActionResult(actionID: "slow", succeeded: true)
        }))
        #expect(await controller.register(succeed("other")))

        let first = Task { try await controller.execute(actionID: "slow") }
        await gate.waitUntilEntered()
        let rejected = await withTaskGroup(of: Bool.self) { group in
            for index in 0..<16 {
                let id = index.isMultiple(of: 2) ? "slow" : "other"
                group.addTask {
                    do {
                        _ = try await controller.execute(actionID: id)
                        return false
                    } catch let error as ComputerUseError {
                        return error == .actionCancelled(id)
                    } catch {
                        return false
                    }
                }
            }
            var count = 0
            for await wasRejected in group where wasRejected { count += 1 }
            return count
        }
        #expect(rejected == 16)
        await gate.release()
        #expect(try await first.value.succeeded)
        #expect(await runs.count == 1)
        #expect(await controller.state == .idle)
    }

    @Test("Stop during an in-flight action allows a new execution after resume")
    func stopThenResumeWhileOldTaskPending() async throws {
        let gate = ContractGate()
        let controller = ComputerUseController(permissionPolicy: ContractAllowAll())
        #expect(await controller.register(SemanticAction(id: "slow", description: "x", risk: .navigate) {
            await gate.enterAndWait()
            return SemanticActionResult(actionID: "slow", succeeded: true)
        }))
        #expect(await controller.register(succeed("fast")))
        let execution = Task { try await controller.execute(actionID: "slow") }
        await gate.waitUntilEntered()
        await controller.stop()
        #expect(try await controller.resume(actionID: "fast").succeeded)
        await gate.release()
        await #expect(throws: ComputerUseError.actionCancelled("slow")) { try await execution.value }
        #expect(await controller.state == .idle)
    }
}

@Suite("Controller contract: visual fallback")
struct ControllerFallbackContractTests {
    private struct OptIn: ComputerUsePermissionPolicy {
        func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { true }
        func allowsFallback(_ request: ComputerUseFallbackRequest) async -> Bool { true }
    }

    @Test("Uncertainty bounds 0 and 1 are inclusive; infinities are refused")
    func uncertaintyBoundaries() async throws {
        let sink = ContractAuditSink()
        let controller = ComputerUseController(permissionPolicy: OptIn(), auditSink: sink)
        try await controller.requestFallback(ComputerUseFallbackRequest(actionID: "login", reason: "r", uncertainty: 0))
        try await controller.requestFallback(ComputerUseFallbackRequest(actionID: "login", reason: "r", uncertainty: 1))
        for bad in [Double.infinity, -Double.infinity, -0.0001, 1.0001] {
            await #expect(throws: ComputerUseError.limitsExceeded("login")) {
                try await controller.requestFallback(ComputerUseFallbackRequest(actionID: "login", reason: "r", uncertainty: bad))
            }
        }
        let events = await sink.events
        #expect(events.map(\.outcome) == ["approved", "approved"])
        #expect(events.allSatisfy { $0.action == "fallback.login" && $0.metadata["maximumAttempts"] == "1" })
    }

    @Test("Negative attempt counts are refused without auditing")
    func negativeAttempts() async {
        let sink = ContractAuditSink()
        let controller = ComputerUseController(permissionPolicy: OptIn(), auditSink: sink)
        await #expect(throws: ComputerUseError.limitsExceeded("login")) {
            try await controller.requestFallback(ComputerUseFallbackRequest(actionID: "login", reason: "r", uncertainty: 0.2, maximumAttempts: -3))
        }
        #expect(await sink.events.isEmpty)
    }
}
