import Foundation
import Testing
import ArchonComputerUse

private struct RegressionAllowAll: ComputerUsePermissionPolicy {
    func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { true }
}

/// Policy that issues a currently valid approval bound to a different action ID.
private struct MismatchedApprovalPolicy: ComputerUsePermissionPolicy {
    func allows(_ risk: ComputerUseRisk, action: SemanticAction) async -> Bool { true }
    func approval(for risk: ComputerUseRisk, action: SemanticAction) async -> ComputerUseApproval? {
        ComputerUseApproval(actionID: "some.other.action")
    }
}

private struct RegressionFixedSnapshot: ComputerUseObservationProvider {
    let snapshot: SemanticSnapshot
    func captureSnapshot() async throws -> SemanticSnapshot { snapshot }
}

private actor RegressionGate {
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

/// Regression tests for bugs found during the zero-trust verification pass.
/// See Documentation/verification/ArchonComputerUse.md ("Bugs fixed").
@Suite("Verification regressions")
struct VerificationRegressionTests {
    private static let snapshot = SemanticSnapshot(
        screenID: "home",
        elements: [SemanticElement(id: "compose", role: "button", label: "Compose")]
    )

    @Test("BUG-1: observe() on a stopped controller keeps it stopped")
    func observeDoesNotClearStoppedState() async throws {
        let controller = ComputerUseController(
            observationProvider: RegressionFixedSnapshot(snapshot: Self.snapshot),
            permissionPolicy: RegressionAllowAll()
        )
        #expect(await controller.register(SemanticAction(id: "tap", description: "Tap", risk: .navigate) {
            SemanticActionResult(actionID: "tap", succeeded: true)
        }))
        await controller.stop()

        let observed = try await controller.observe()

        #expect(observed.screenID == "home")
        #expect(await controller.state == .stopped)
        await #expect(throws: ComputerUseError.stopped) {
            try await controller.execute(actionID: "tap")
        }
        let resumed = try await controller.resume(actionID: "tap")
        #expect(resumed.succeeded)
        #expect(await controller.state == .idle)
    }

    @Test("BUG-1: a host observe() during an in-flight action does not cancel it")
    func concurrentObserveDoesNotCancelInFlightAction() async throws {
        let gate = RegressionGate()
        let controller = ComputerUseController(
            observationProvider: RegressionFixedSnapshot(snapshot: Self.snapshot),
            permissionPolicy: RegressionAllowAll()
        )
        #expect(await controller.register(SemanticAction(id: "slow", description: "Slow", risk: .navigate) {
            await gate.enterAndWait()
            return SemanticActionResult(actionID: "slow", succeeded: true)
        }))

        let execution = Task { try await controller.execute(actionID: "slow") }
        await gate.waitUntilEntered()
        #expect(await controller.state == .executing)
        _ = try await controller.observe()
        #expect(await controller.state == .executing)
        await gate.release()

        let result = try await execution.value
        #expect(result.succeeded)
        #expect(await controller.state == .idle)
    }

    @Test("BUG-2: decoded execution limits keep the >= 1 clamp")
    func decodedLimitsAreClamped() throws {
        let json = #"{"maximumActionsPerSession":0,"maximumActionIDLength":-4,"maximumElementsPerSnapshot":-1}"#
        let limits = try JSONDecoder().decode(ComputerUseExecutionLimits.self, from: Data(json.utf8))
        #expect(limits == ComputerUseExecutionLimits(
            maximumActionsPerSession: 0,
            maximumActionIDLength: -4,
            maximumElementsPerSnapshot: -1
        ))
        #expect(limits.maximumActionsPerSession == 1)
        #expect(limits.maximumActionIDLength == 1)
        #expect(limits.maximumElementsPerSnapshot == 1)
    }

    @Test("BUG-3: an approval issued for a different action ID is refused")
    func mismatchedApprovalIsRefused() async throws {
        let executed = ExecutionCounter()
        let controller = ComputerUseController(permissionPolicy: MismatchedApprovalPolicy())
        #expect(await controller.register(SemanticAction(id: "record.delete", description: "Delete", risk: .destructive) {
            await executed.increment()
            return SemanticActionResult(actionID: "record.delete", succeeded: true)
        }))

        await #expect(throws: ComputerUseError.permissionDenied("record.delete")) {
            try await controller.execute(actionID: "record.delete")
        }
        #expect(await executed.count == 0)
    }

    @Test("Pause during a host verify closure prevents a successful result")
    func pauseDuringVerifyFailsClosed() async throws {
        let gate = RegressionGate()
        let controller = ComputerUseController(
            observationProvider: RegressionFixedSnapshot(snapshot: Self.snapshot),
            permissionPolicy: RegressionAllowAll()
        )
        #expect(await controller.register(SemanticAction(
            id: "doc.save",
            description: "Save",
            risk: .modify,
            verify: { _, _ in
                await gate.enterAndWait()
                return true
            }
        ) {
            SemanticActionResult(actionID: "doc.save", succeeded: true)
        }))

        let execution = Task { try await controller.execute(actionID: "doc.save") }
        await gate.waitUntilEntered()
        await controller.pause()
        await gate.release()

        await #expect(throws: ComputerUseError.actionCancelled("doc.save")) {
            try await execution.value
        }
        #expect(await controller.state == .paused)
    }
}

actor ExecutionCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}
