import Foundation
import Testing
@testable import ArchonCore
#if canImport(Darwin)
import Darwin
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

private let gib: UInt64 = 1_073_741_824
private let mib: UInt64 = 1_048_576

private func device(
    _ platform: ArchonPlatform,
    physical: UInt64,
    available: UInt64,
    loaded: UInt64 = 0
) -> ArchonDeviceCapabilities {
    ArchonDeviceCapabilities(
        platform: platform,
        osVersion: ArchonOSVersion(major: 27),
        physicalMemoryBytes: physical,
        availableMemoryBytes: available,
        processorCount: 8,
        deviceArchitecture: "arm64",
        supportsAppleFoundationModels: false,
        supportsCoreAI: false,
        loadedModelMemoryBytes: loaded
    )
}

private func roundTrip<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

private final class RecordingLogger: ArchonLogger, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [(ArchonLogLevel, String)] = []
    func log(_ level: ArchonLogLevel, message: String) {
        lock.lock(); storage.append((level, message)); lock.unlock()
    }
    var entries: [(ArchonLogLevel, String)] {
        lock.lock(); defer { lock.unlock() }; return storage
    }
}

private actor RecordingAuditSink: ArchonAuditSink {
    private(set) var events: [ArchonAuditEvent] = []
    func record(_ event: ArchonAuditEvent) { events.append(event) }
}

/// Test double for an external model provider; ArchonCore ships only the protocol.
private struct CapturingStructuredProvider: ArchonStructuredOutputProvider {
    let prompts = PromptLog()
    let json: String
    func generateStructuredOutput<T: Decodable & Sendable>(prompt: String, responseSchema: T.Type) async throws -> T {
        await prompts.append(prompt, String(describing: responseSchema))
        return try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
}

private actor PromptLog {
    private(set) var entries: [(String, String)] = []
    func append(_ prompt: String, _ schema: String) { entries.append((prompt, schema)) }
}

private struct SlowStructuredProvider: ArchonStructuredOutputProvider {
    func generateStructuredOutput<T: Decodable & Sendable>(prompt: String, responseSchema: T.Type) async throws -> T {
        try await Task.sleep(nanoseconds: 30_000_000_000)
        throw ArchonCoreError.invalidConfiguration("unreachable")
    }
}

private struct Pair: Codable, Equatable, Sendable { let a: Int; let b: String }

// MARK: - Enumerations, value types, Codable contracts

struct ArchonCoreValueContractTests {
    @Test("Enum cases and raw values are stable wire identifiers")
    func enumRawValues() {
        #expect(ArchonPermission.allCases.map(\.rawValue) == ["network", "storage", "clipboard", "camera", "microphone", "location", "externalURL"])
        #expect(ArchonCapabilityState.allCases.map(\.rawValue) == ["available", "unavailable", "restricted", "unsupported", "degraded"])
        #expect(ArchonNetworkBoundary.allCases.map(\.rawValue) == ["local", "hostApprovedRemote", "denied"])
        #expect(ArchonPlatform.allCases.map(\.rawValue) == ["iOS", "iPadOS", "macOS", "visionOS"])
        #expect(ArchonModelRuntime.allCases.map(\.rawValue) == ["coreAI", "foundationModels", "mlx", "remote", "unknown"])
        #expect(ArchonModelTask.allCases.map(\.rawValue) == ["textGeneration", "vision", "audio", "embedding", "imageGeneration", "classification", "unknown"])
        #expect(ArchonThermalState.allCases.map(\.rawValue) == ["nominal", "fair", "serious", "critical", "unknown"])
        #expect(ArchonMemoryBudgetConfidence.allCases.map(\.rawValue) == ["observedHeadroom", "platformHeuristic"])
        let levels: [ArchonLogLevel] = [.debug, .info, .warning, .error]
        #expect(levels.map(\.rawValue) == ["debug", "info", "warning", "error"])
        #expect(ArchonLogLevel(rawValue: "trace") == nil)
        #expect(ArchonPermission(rawValue: "Camera") == nil) // case-sensitive
    }

    @Test("Every enum round-trips through JSON and rejects unknown raw values")
    func enumCodable() throws {
        for value in ArchonPermission.allCases { #expect(try roundTrip(value) == value) }
        for value in ArchonCapabilityState.allCases { #expect(try roundTrip(value) == value) }
        for value in ArchonNetworkBoundary.allCases { #expect(try roundTrip(value) == value) }
        for value in ArchonPlatform.allCases { #expect(try roundTrip(value) == value) }
        for value in ArchonModelRuntime.allCases { #expect(try roundTrip(value) == value) }
        for value in ArchonModelTask.allCases { #expect(try roundTrip(value) == value) }
        for value in ArchonThermalState.allCases { #expect(try roundTrip(value) == value) }
        for value in ArchonMemoryBudgetConfidence.allCases { #expect(try roundTrip(value) == value) }
        for value in [ArchonLogLevel.debug, .info, .warning, .error] { #expect(try roundTrip(value) == value) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ArchonPlatform.self, from: Data(#""watchOS""#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ArchonPermission.self, from: Data(#""admin""#.utf8)) }
    }

    @Test("ArchonCore namespace is uninhabited")
    func namespaceIsUninhabited() {
        #expect(MemoryLayout<ArchonCore>.size == 0)
        #expect(String(describing: ArchonCore.self) == "ArchonCore")
    }

    @Test("Capability identity, hashing, and Codable")
    func capabilityValue() throws {
        let a = ArchonCapability(id: "x", description: "d")
        #expect(a.id == "x" && a.description == "d")
        #expect(a == ArchonCapability(id: "x", description: "d"))
        #expect(a != ArchonCapability(id: "x", description: "other"))
        #expect(Set([a, ArchonCapability(id: "x", description: "d")]).count == 1)
        #expect(try roundTrip(a) == a)
    }

    @Test("Capability status defaults, availability per state, and Codable")
    func capabilityStatusValue() throws {
        let before = Date()
        let status = ArchonCapabilityStatus(capability: ArchonCapability(id: "s", description: "d"), state: .available)
        let after = Date()
        #expect(status.requiredPermissions.isEmpty)
        #expect(status.reason == nil)
        #expect(status.observedAt >= before && status.observedAt <= after)
        for state in ArchonCapabilityState.allCases {
            let s = ArchonCapabilityStatus(capability: status.capability, state: state)
            #expect(s.isAvailable == (state == .available), "state \(state)")
        }
        let full = ArchonCapabilityStatus(
            capability: status.capability, state: .restricted,
            requiredPermissions: [.camera, .location], reason: "MDM",
            observedAt: Date(timeIntervalSince1970: 42)
        )
        #expect(try roundTrip(full) == full)
    }

    @Test("Capability errors expose localizedDescription and distinguish payloads")
    func capabilityErrorEquality() {
        let error: Error = ArchonCapabilityError.unavailable(id: "a", reason: "r")
        #expect(error.localizedDescription == "ArchonKit capability is unavailable: a. r")
        #expect(ArchonCapabilityError.notRegistered("a") != .notRegistered("b"))
        #expect(ArchonCapabilityError.unavailable(id: "a", reason: nil) != .unavailable(id: "a", reason: "r"))
        #expect(ArchonCapabilityError.permissionsRequired(id: "a", permissions: []).errorDescription
            == "ArchonKit capability requires permission before use: a []")
        let all = ArchonCapabilityError.permissionsRequired(id: "a", permissions: Set(ArchonPermission.allCases))
        #expect(all.errorDescription == "ArchonKit capability requires permission before use: a [camera, clipboard, externalURL, location, microphone, network, storage]")
    }

    @Test("Core errors expose localizedDescription for every platform")
    func coreErrorDescriptions() {
        for platform in ArchonPlatform.allCases {
            let error: Error = ArchonCoreError.unsupportedPlatform(platform)
            #expect(error.localizedDescription == "Unsupported platform: \(platform.rawValue)")
        }
        #expect(ArchonCoreError.invalidIdentifier("a") != .invalidConfiguration("a"))
        #expect(ArchonCoreError.invalidIdentifier("").errorDescription == "Invalid ArchonKit identifier: ")
    }

    @Test("Error.isCancellation is limited to task and URL cancellation")
    func cancellationClassification() {
        #expect((URLError(.cancelled) as NSError).isCancellation)
        #expect(!NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut).isCancellation)
        #expect(!NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError).isCancellation)
        #expect(!ArchonCapabilityError.notRegistered("x").isCancellation)
        #expect(!ArchonNetworkPolicyError.invalidURL.isCancellation)
    }

    @Test("OS version Codable, hashing, sorting, and host conversion")
    func osVersionValue() throws {
        let v = ArchonOSVersion(major: 27, minor: 4, patch: 1)
        #expect(try roundTrip(v) == v)
        #expect(Set([v, ArchonOSVersion(major: 27, minor: 4, patch: 1)]).count == 1)
        let sorted = [ArchonOSVersion(major: 27, minor: 10), ArchonOSVersion(major: 27, minor: 2), ArchonOSVersion(major: 26, minor: 99, patch: 99)].sorted()
        #expect(sorted.map(\.stringValue) == ["26.99.99", "27.2.0", "27.10.0"]) // numeric, not lexical
        #expect(ArchonOSVersion(major: 0).stringValue == "0.0.0")
        let host = ProcessInfo.processInfo.operatingSystemVersion
        let converted = ArchonOSVersion(host)
        #expect(converted.major == host.majorVersion && converted.minor == host.minorVersion && converted.patch == host.patchVersion)
    }

    @Test("Model capabilities defaults and Codable")
    func modelCapabilitiesValue() throws {
        let defaults = ArchonModelCapabilities()
        #expect(defaults.tasks == [.textGeneration])
        #expect(defaults.supportsStreaming)
        #expect(!defaults.supportsToolCalling)
        #expect(!defaults.supportsStructuredOutput)
        let custom = ArchonModelCapabilities(tasks: [.vision, .embedding], supportsStreaming: false, supportsToolCalling: true, supportsStructuredOutput: true)
        #expect(custom.tasks == [.vision, .embedding] && !custom.supportsStreaming && custom.supportsToolCalling && custom.supportsStructuredOutput)
        #expect(try roundTrip(custom) == custom)
        #expect(ArchonModelCapabilities(tasks: []).tasks.isEmpty)
    }

    @Test("Model memory budget stores fields, converts GB, and round-trips")
    func modelMemoryBudgetValue() throws {
        let budget = ArchonModelMemoryBudget(
            predictedProcessLimitBytes: 4 * gib, currentProcessHeadroomBytes: 3 * gib,
            applicationGrowthReserveBytes: 1, runtimeReserveBytes: 2, dynamicSafetyReserveBytes: 3,
            loadedModelMemoryBytes: 4, recommendedModelMemoryBytes: gib / 2, confidence: .observedHeadroom
        )
        #expect(budget.predictedProcessLimitGB == 4.0)
        #expect(budget.recommendedModelMemoryGB == 0.5)
        #expect(budget.currentProcessHeadroomBytes == 3 * gib)
        #expect(budget.applicationGrowthReserveBytes == 1 && budget.runtimeReserveBytes == 2 && budget.dynamicSafetyReserveBytes == 3 && budget.loadedModelMemoryBytes == 4)
        #expect(budget.confidence == .observedHeadroom)
        #expect(try roundTrip(budget) == budget)
        let zero = ArchonModelMemoryBudget(predictedProcessLimitBytes: 0, currentProcessHeadroomBytes: 0, applicationGrowthReserveBytes: 0, runtimeReserveBytes: 0, dynamicSafetyReserveBytes: 0, loadedModelMemoryBytes: 0, recommendedModelMemoryBytes: 0, confidence: .platformHeuristic)
        #expect(zero.predictedProcessLimitGB == 0 && zero.recommendedModelMemoryGB == 0)
        let maxed = ArchonModelMemoryBudget(predictedProcessLimitBytes: .max, currentProcessHeadroomBytes: .max, applicationGrowthReserveBytes: 0, runtimeReserveBytes: 0, dynamicSafetyReserveBytes: 0, loadedModelMemoryBytes: 0, recommendedModelMemoryBytes: .max, confidence: .platformHeuristic)
        #expect(maxed.predictedProcessLimitGB.isFinite && maxed.predictedProcessLimitGB > 1.7e10)
    }

    @Test("Device capabilities init defaults, Codable round trip, and decode errors")
    func deviceCapabilitiesCodable() throws {
        let d = ArchonDeviceCapabilities(
            platform: .iPadOS, osVersion: ArchonOSVersion(major: 27, minor: 1),
            physicalMemoryBytes: 8 * gib, availableMemoryBytes: 3 * gib, processorCount: 10,
            deviceArchitecture: "arm64", supportsAppleFoundationModels: true, supportsCoreAI: true
        )
        #expect(d.thermalState == .nominal && d.loadedModelMemoryBytes == 0)
        #expect(d.processorCount == 10 && d.deviceArchitecture == "arm64" && d.supportsAppleFoundationModels && d.supportsCoreAI)
        #expect(try roundTrip(d) == d)
        let hot = ArchonDeviceCapabilities(
            platform: .macOS, osVersion: ArchonOSVersion(major: 27), physicalMemoryBytes: 1,
            availableMemoryBytes: 1, processorCount: 1, deviceArchitecture: "x86_64",
            supportsAppleFoundationModels: false, supportsCoreAI: false,
            thermalState: .critical, loadedModelMemoryBytes: 7
        )
        let decodedHot = try roundTrip(hot)
        #expect(decodedHot.thermalState == .critical && decodedHot.loadedModelMemoryBytes == 7)

        let missingPlatform = #"{"osVersion":{"major":27,"minor":0,"patch":0},"physicalMemoryBytes":1,"availableMemoryBytes":1,"processorCount":1,"deviceArchitecture":"arm64","supportsAppleFoundationModels":false,"supportsCoreAI":false}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ArchonDeviceCapabilities.self, from: Data(missingPlatform.utf8)) }
        let badThermal = #"{"platform":"macOS","osVersion":{"major":27,"minor":0,"patch":0},"physicalMemoryBytes":1,"availableMemoryBytes":1,"processorCount":1,"deviceArchitecture":"arm64","supportsAppleFoundationModels":false,"supportsCoreAI":false,"thermalState":"melting"}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ArchonDeviceCapabilities.self, from: Data(badThermal.utf8)) }
        let negativeMemory = #"{"platform":"macOS","osVersion":{"major":27,"minor":0,"patch":0},"physicalMemoryBytes":-1,"availableMemoryBytes":1,"processorCount":1,"deviceArchitecture":"arm64","supportsAppleFoundationModels":false,"supportsCoreAI":false}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ArchonDeviceCapabilities.self, from: Data(negativeMemory.utf8)) }
    }

    @Test("Probe identifiers have stable string values")
    func probeIdentifierValues() {
        #expect(ArchonCapabilityProbeID.agentHandoff == "archon.agent.handoff")
        #expect(ArchonCapabilityProbeID.agentGuardrails == "archon.agent.guardrails")
        #expect(ArchonCapabilityProbeID.agentEval == "archon.agent.eval")
        #expect(ArchonCapabilityProbeID.contextTokenProfiles == "archon.context.token-profiles")
        #expect(ArchonCapabilityProbeID.contextSummarization == "archon.context.summarization")
        #expect(ArchonCapabilityProbeID.contextContributorLatency == "archon.context.contributor-latency")
    }
}

// MARK: - Logging, audit, and redaction

struct ArchonCoreAuditContractTests {
    @Test("ArchonLogger conformers receive level and message; NoOp is usable as an existential")
    func loggerContract() {
        let recorder = RecordingLogger()
        let loggers: [any ArchonLogger] = [recorder, NoOpArchonLogger()]
        for logger in loggers {
            logger.log(.warning, message: "disk low")
            logger.log(.debug, message: "")
        }
        #expect(recorder.entries.map(\.0) == [.warning, .debug])
        #expect(recorder.entries.map(\.1) == ["disk low", ""])
    }

    @Test("ArchonAuditSink conformers receive events in order; NoOp sink accepts any event")
    func auditSinkContract() async {
        let sink = RecordingAuditSink()
        let sinks: [any ArchonAuditSink] = [sink, NoOpArchonAuditSink()]
        let first = ArchonAuditEvent(category: "net", action: "open", outcome: "allowed", metadata: ["token": "t"])
        let second = ArchonAuditEvent(category: "net", action: "close", outcome: "ok")
        for s in sinks {
            await s.record(first)
            await s.record(second)
        }
        let events = await sink.events
        #expect(events.map(\.action) == ["open", "close"])
        #expect(events.first?.metadata["token"] == "<redacted>")
    }

    @Test("Audit event defaults: unique ids, current timestamp, Identifiable, Codable round trip")
    func auditEventDefaults() throws {
        let before = Date()
        let a = ArchonAuditEvent(category: "c", action: "a", outcome: "o")
        let b = ArchonAuditEvent(category: "c", action: "a", outcome: "o")
        let after = Date()
        #expect(a.id != b.id)
        #expect(a.createdAt >= before && a.createdAt <= after)
        #expect(a.metadata.isEmpty)
        #expect(a.category == "c" && a.action == "a" && a.outcome == "o")
        let fixed = ArchonAuditEvent(id: UUID(), category: "c", action: "a", outcome: "o", metadata: ["k": "v", "password": "p"], createdAt: Date(timeIntervalSince1970: 1))
        let decoded = try roundTrip(fixed)
        #expect(decoded == fixed)
        #expect(decoded.metadata == ["k": "v", "password": "<redacted>"])
    }

    @Test("Decoding an audit event re-applies redaction to untrusted metadata")
    func auditEventDecodeRedacts() throws {
        let json = #"{"id":"6B1F2C1E-8E7A-4D0C-9E3B-1A2B3C4D5E6F","category":"net","action":"request","outcome":"allowed","metadata":{"Authorization":"Bearer leaked","provider":"local","refresh_token":"r"},"createdAt":0}"#
        let event = try JSONDecoder().decode(ArchonAuditEvent.self, from: Data(json.utf8))
        #expect(event.metadata["Authorization"] == "<redacted>")
        #expect(event.metadata["refresh_token"] == "<redacted>")
        #expect(event.metadata["provider"] == "local")
        #expect(event.id == UUID(uuidString: "6B1F2C1E-8E7A-4D0C-9E3B-1A2B3C4D5E6F"))
        #expect(event.createdAt == Date(timeIntervalSinceReferenceDate: 0))
        let missing = #"{"id":"6B1F2C1E-8E7A-4D0C-9E3B-1A2B3C4D5E6F","category":"net","action":"request","metadata":{},"createdAt":0}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ArchonAuditEvent.self, from: Data(missing.utf8)) }
    }

    @Test("Redactor is key-based: conservative on substrings, never inspects values")
    func redactorCharacterization() {
        let out = ArchonRedactor.redact([
            "tokenizer": "bpe",            // substring "token" -> redacted (fail-safe over-redaction)
            "set-cookie": "a=b",
            "x-session-secret-hint": "h",
            "note": "Bearer sk-live-123", // secret-shaped value under a benign key passes through
            "PASSWORD": "p",
        ])
        #expect(out["tokenizer"] == "<redacted>")
        #expect(out["set-cookie"] == "<redacted>")
        #expect(out["x-session-secret-hint"] == "<redacted>")
        #expect(out["note"] == "Bearer sk-live-123")
        #expect(out["PASSWORD"] == "<redacted>")
        #expect(Set(out.keys) == ["tokenizer", "set-cookie", "x-session-secret-hint", "note", "PASSWORD"])
    }

    @Test("Redactor preserves cardinality on large inputs")
    func redactorLargeInput() {
        var input: [String: String] = [:]
        for i in 0..<5_000 { input["key-\(i)"] = "v\(i)"; input["token-\(i)"] = "s\(i)" }
        let out = ArchonRedactor.redact(input)
        #expect(out.count == 10_000)
        #expect(out.filter { $0.value == "<redacted>" }.count == 5_000)
        #expect(out["key-4999"] == "v4999")
    }
}

// MARK: - Capability registry

struct ArchonCapabilityRegistryContractTests {
    private func status(_ id: String, _ state: ArchonCapabilityState = .available, _ perms: Set<ArchonPermission> = [], _ description: String = "d") -> ArchonCapabilityStatus {
        ArchonCapabilityStatus(capability: ArchonCapability(id: id, description: description), state: state, requiredPermissions: perms, observedAt: Date(timeIntervalSince1970: 0))
    }

    @Test("Initial duplicate identifiers keep the last status")
    func duplicateInit() async throws {
        let registry = ArchonCapabilityRegistry(statuses: [status("x", .unavailable), status("x", .available, [], "winner")])
        #expect(await registry.allStatuses().count == 1)
        let required = try await registry.require("x")
        #expect(required.capability.description == "winner")
    }

    @Test("Empty registry has no statuses and lookups return nil")
    func emptyRegistry() async {
        let registry = ArchonCapabilityRegistry()
        #expect(await registry.allStatuses().isEmpty)
        #expect(await registry.status(for: "x") == nil)
    }

    @Test("Lookup identifiers are exact: padded or differently cased ids are not registered")
    func exactIdentifiers() async {
        let registry = ArchonCapabilityRegistry(statuses: [status("cap")])
        for id in [" cap", "cap ", "CAP"] {
            await #expect(throws: ArchonCapabilityError.notRegistered(id)) { try await registry.require(id) }
        }
    }

    @Test("require returns the registered status unchanged")
    func requireReturnsStatus() async throws {
        let original = status("p", .available, [.storage])
        let registry = ArchonCapabilityRegistry(statuses: [original])
        let returned = try await registry.require("p", grantedPermissions: [.storage])
        #expect(returned == original)
    }

    @Test("Every non-available state fails closed even with all permissions granted")
    func nonAvailableStatesFailClosed() async {
        for state in ArchonCapabilityState.allCases where state != .available {
            let registry = ArchonCapabilityRegistry(statuses: [ArchonCapabilityStatus(capability: ArchonCapability(id: "s", description: "d"), state: state, reason: "why-\(state)")])
            await #expect(throws: ArchonCapabilityError.unavailable(id: "s", reason: "why-\(state)")) {
                try await registry.require("s", grantedPermissions: Set(ArchonPermission.allCases))
            }
        }
    }

    @Test("Unavailability is reported before missing permissions")
    func errorPrecedence() async {
        let registry = ArchonCapabilityRegistry(statuses: [status("s", .restricted, [.camera])])
        await #expect(throws: ArchonCapabilityError.unavailable(id: "s", reason: nil)) { try await registry.require("s") }
    }

    @Test("registerAvailable stores permissions and reason and replaces earlier state")
    func registerAvailableDetails() async throws {
        let registry = ArchonCapabilityRegistry(statuses: [status("probe", .unsupported)])
        await registry.registerAvailable(id: "probe", description: "Probe", requiredPermissions: [.network], reason: "host verified")
        let stored = await registry.status(for: "probe")
        #expect(stored?.state == .available)
        #expect(stored?.capability.description == "Probe")
        #expect(stored?.requiredPermissions == [.network])
        #expect(stored?.reason == "host verified")
        await #expect(throws: ArchonCapabilityError.permissionsRequired(id: "probe", permissions: [.network])) { try await registry.require("probe") }
        _ = try await registry.require("probe", grantedPermissions: [.network])
    }

    @Test("Concurrent register, remove, and require calls are serialized by the actor")
    func concurrentMutation() async throws {
        let registry = ArchonCapabilityRegistry()
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask { await registry.registerAvailable(id: "cap.\(i)", description: "\(i)") }
            }
        }
        #expect(await registry.allStatuses().count == 200)
        let successes = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<200 {
                group.addTask {
                    if i.isMultiple(of: 2) { await registry.remove(id: "cap.\(i)"); return false }
                    return (try? await registry.require("cap.\(i)")) != nil
                }
            }
            var count = 0
            for await ok in group where ok { count += 1 }
            return count
        }
        #expect(successes == 100)
        let remaining = await registry.allStatuses().map(\.capability.id)
        #expect(remaining.count == 100)
        #expect(remaining == remaining.sorted())
        #expect(remaining.allSatisfy { Int($0.dropFirst(4))! % 2 == 1 })
    }
}

// MARK: - Device capabilities and memory budget

struct ArchonDeviceBudgetContractTests {
    static let tierCases: [(ArchonPlatform, UInt64, UInt64)] = [
        (.iOS, 3 * gib, 1_610_612_736),
        (.iOS, 4 * gib, 1_610_612_736),
        (.iOS, 4 * gib + 1, 2_147_483_648),
        (.iOS, 6 * gib, 2_415_919_104),
        (.iOS, 6 * gib + 1, 3_221_225_472),
        (.iOS, 8 * gib, 4_294_967_296),
        (.iOS, 12 * gib, 4_294_967_296),
        (.iOS, 12 * gib + 1, 5_368_709_120),
        (.iOS, 16 * gib, 5_368_709_120),
        (.iPadOS, 16 * gib, 5_368_709_120),
        (.visionOS, 8 * gib, 3_435_973_836),
        (.visionOS, 16 * gib, 6_442_450_944),
        (.visionOS, 32 * gib, 6_442_450_944),
        (.macOS, 1 * gib, 536_870_912),
        (.macOS, 2 * gib, 1_073_741_824),
        (.macOS, 8 * gib, 6_442_450_944),
        (.macOS, 16 * gib, 12_884_901_888),
        (.macOS, 64 * gib, 51_539_607_552),
    ]

    @Test("Process envelope follows platform RAM tiers at exact boundaries", arguments: tierCases)
    func predictedLimitTiers(platform: ArchonPlatform, physical: UInt64, expected: UInt64) {
        #expect(device(platform, physical: physical, available: 0).modelMemoryBudget.predictedProcessLimitBytes == expected)
    }

    @Test("macOS envelope never shrinks as physical RAM grows across the 2 GiB boundary")
    func macOSEnvelopeIsMonotonic() {
        let atBoundary = device(.macOS, physical: 2 * gib, available: 0).modelMemoryBudget.predictedProcessLimitBytes
        let justAbove = device(.macOS, physical: 2 * gib + 1, available: 0).modelMemoryBudget.predictedProcessLimitBytes
        let threeGiB = device(.macOS, physical: 3 * gib, available: 0).modelMemoryBudget.predictedProcessLimitBytes
        #expect(atBoundary == gib)
        #expect(justAbove >= atBoundary)
        #expect(threeGiB == 3 * gib / 2)
        for platform in ArchonPlatform.allCases {
            var previous: UInt64 = 0
            for step in stride(from: UInt64(0), through: 64 * gib, by: Int(64 * mib)) {
                let limit = device(platform, physical: step, available: 0).modelMemoryBudget.predictedProcessLimitBytes
                #expect(limit >= previous, "\(platform) limit shrank at \(step) bytes")
                previous = limit
            }
        }
    }

    @Test("Reserve floors and fractions per platform")
    func reserveFloors() {
        let small = [(ArchonPlatform.iOS, 256 * mib, gib / 2), (.iPadOS, 256 * mib, gib / 2), (.visionOS, 384 * mib, 3 * gib / 4), (.macOS, 512 * mib, gib)]
        for (platform, runtime, appFloor) in small {
            let b = device(platform, physical: 2 * gib, available: 0).modelMemoryBudget
            #expect(b.runtimeReserveBytes == runtime, "\(platform)")
            #expect(b.applicationGrowthReserveBytes == appFloor, "\(platform)")
            #expect(b.dynamicSafetyReserveBytes == runtime, "\(platform) minimum safety reserve")
        }
        let big = device(.macOS, physical: 64 * gib, available: 0).modelMemoryBudget
        #expect(big.applicationGrowthReserveBytes == UInt64(Double(64 * gib) * 0.10))
        #expect(big.dynamicSafetyReserveBytes == UInt64(Double(big.predictedProcessLimitBytes) * 0.10))
    }

    @Test("Zero physical memory yields a zero, non-trapping budget")
    func zeroPhysicalMemory() {
        for platform in ArchonPlatform.allCases {
            let b = device(platform, physical: 0, available: 0, loaded: .max).modelMemoryBudget
            #expect(b.predictedProcessLimitBytes == 0)
            #expect(b.currentProcessHeadroomBytes == 0)
            #expect(b.recommendedModelMemoryBytes == 0)
            #expect(b.loadedModelMemoryBytes == .max)
        }
    }

    @Test("Observed headroom is clamped to the predicted envelope; dynamic budget can be the binding limit")
    func headroomAndDynamicBudget() {
        let roomy = device(.macOS, physical: 16 * gib, available: 15 * gib).modelMemoryBudget
        #expect(roomy.currentProcessHeadroomBytes == roomy.predictedProcessLimitBytes)
        let tight = device(.macOS, physical: 16 * gib, available: 2 * gib).modelMemoryBudget
        #expect(tight.currentProcessHeadroomBytes == 2 * gib)
        #expect(tight.recommendedModelMemoryBytes == 2 * gib - tight.runtimeReserveBytes - tight.dynamicSafetyReserveBytes)
    }

    @Test("Recommended budget is bounded by headroom and never grows with loaded model memory")
    func budgetInvariants() {
        for platform in ArchonPlatform.allCases {
            for physical in [2 * gib, 4 * gib, 8 * gib, 16 * gib, 128 * gib] {
                for available in [0, gib / 2, 3 * gib, physical] {
                    var previous = UInt64.max
                    for loaded in stride(from: UInt64(0), through: 8 * gib, by: Int(gib / 2)) {
                        let d = device(platform, physical: physical, available: available, loaded: loaded)
                        let b = d.modelMemoryBudget
                        #expect(b.recommendedModelMemoryBytes <= b.currentProcessHeadroomBytes)
                        #expect(b.recommendedModelMemoryBytes <= b.predictedProcessLimitBytes)
                        #expect(b.recommendedModelMemoryBytes <= previous)
                        #expect(d.recommendedModelMemoryBytes == b.recommendedModelMemoryBytes)
                        previous = b.recommendedModelMemoryBytes
                    }
                }
            }
        }
    }

    #if os(macOS)
    @Test("On a macOS host the budget confidence is always platformHeuristic")
    func macOSConfidence() {
        for platform in ArchonPlatform.allCases {
            #expect(device(platform, physical: 8 * gib, available: 4 * gib).modelMemoryBudget.confidence == .platformHeuristic)
        }
    }

    @Test("On a macOS host deviceDisplayName falls back to the value's platform name")
    func macOSDisplayNames() throws {
        var info = utsname()
        try #require(uname(&info) == 0)
        let machine = withUnsafePointer(to: info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: info.machine)) { String(cString: $0) }
        }
        try #require(["arm64", "x86_64"].contains(machine), "macOS uname machine is \(machine)")
        let expected: [ArchonPlatform: String] = [.iOS: "iPhone", .iPadOS: "iPad", .macOS: "Mac", .visionOS: "Apple Vision Pro"]
        for platform in ArchonPlatform.allCases {
            #expect(device(platform, physical: gib, available: 0).deviceDisplayName == expected[platform])
        }
    }

    @Test("ArchonDeviceCapabilities.current reflects the macOS host")
    func currentHostContract() {
        let current = ArchonDeviceCapabilities.current
        let info = ProcessInfo.processInfo
        #expect(current.platform == .macOS)
        #expect(current.osVersion == ArchonOSVersion(info.operatingSystemVersion))
        #expect(current.physicalMemoryBytes == info.physicalMemory)
        #expect(current.availableMemoryBytes == info.physicalMemory / 2)
        #expect(current.processorCount == info.activeProcessorCount)
        #expect(current.loadedModelMemoryBytes == 0)
        #expect(current.deviceDisplayName == "Mac")
        #if arch(arm64)
        #expect(current.deviceArchitecture == "arm64")
        #else
        #expect(current.deviceArchitecture == "x86_64")
        #endif
        let expectedThermal: ArchonThermalState = switch info.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .unknown
        }
        #expect(current.thermalState == expectedThermal)
        #if canImport(FoundationModels)
        #expect(current.supportsAppleFoundationModels == SystemLanguageModel.default.isAvailable)
        #endif
        #if canImport(CoreAI) && arch(arm64)
        // The package deployment target is macOS 27, so the availability check is satisfied at compile time.
        #expect(current.supportsCoreAI)
        #else
        #expect(!current.supportsCoreAI)
        #endif
        #expect(current.modelMemoryBudget.confidence == .platformHeuristic)
        #expect(current.recommendedModelMemoryBytes <= current.modelMemoryBudget.predictedProcessLimitBytes)
    }
    #endif
}

// MARK: - Network policy

struct ArchonNetworkPolicyContractTests {
    @Test("Policy initializer defaults and presets")
    func policyPresets() {
        #expect(ArchonNetworkPolicy() == .publicInternet)
        #expect(!ArchonNetworkPolicy.publicInternet.allowsHTTP && !ArchonNetworkPolicy.publicInternet.allowsLocalNetwork)
        #expect(ArchonNetworkPolicy.localDevelopment.allowsHTTP && ArchonNetworkPolicy.localDevelopment.allowsLocalNetwork)
        #expect(ArchonNetworkPolicy(allowsHTTP: true) != ArchonNetworkPolicy(allowsLocalNetwork: true))
    }

    @Test("HTTP and local-network switches are independent")
    func independentSwitches() throws {
        let httpOnly = ArchonNetworkPolicy(allowsHTTP: true, allowsLocalNetwork: false)
        try httpOnly.validate(URL(string: "http://example.com/")!)
        #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) { try httpOnly.validate(URL(string: "http://localhost:8080/")!) }
        let localOnly = ArchonNetworkPolicy(allowsHTTP: false, allowsLocalNetwork: true)
        try localOnly.validate(URL(string: "https://192.168.1.10/")!)
        try localOnly.validate(URL(string: "https://printer.local/")!)
        #expect(throws: ArchonNetworkPolicyError.invalidURL) { try localOnly.validate(URL(string: "http://192.168.1.10/")!) }
    }

    @Test("Reserved IPv4 ranges are rejected at their exact boundaries", arguments: [
        ("0.0.0.0", true), ("100.63.255.255", false), ("100.64.0.0", true), ("100.127.255.255", true),
        ("100.128.0.0", false), ("126.255.255.255", false), ("127.0.0.1", true), ("169.253.0.1", false),
        ("169.254.0.1", true), ("192.0.2.1", true), ("192.169.0.1", false), ("198.17.0.1", false),
        ("198.18.0.1", true), ("198.19.255.255", true), ("198.20.0.1", false), ("203.0.113.5", true),
        ("223.255.255.255", false), ("224.0.0.0", true), ("255.255.255.255", true), ("8.8.8.8", false),
    ])
    func ipv4Boundaries(address: String, isPrivate: Bool) throws {
        let url = URL(string: "https://\(address)/")!
        if isPrivate {
            #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) { try ArchonNetworkPolicy.publicInternet.validate(url) }
        } else {
            try ArchonNetworkPolicy.publicInternet.validate(url)
        }
        try ArchonNetworkPolicy.localDevelopment.validate(url)
    }

    @Test("IPv6 literals: ULA, link-local, mapped IPv4, and global addresses")
    func ipv6Literals() throws {
        for host in ["[fc00::1]", "[fd12:3456::1]", "[fe80::1]", "[febf::1]", "[::ffff:10.0.0.1]", "[::ffff:127.0.0.1]", "[::ffff:192.168.1.1]"] {
            #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress, "\(host)") {
                try ArchonNetworkPolicy.publicInternet.validate(URL(string: "https://\(host)/")!)
            }
        }
        try ArchonNetworkPolicy.publicInternet.validate(URL(string: "https://[2606:4700:4700::1111]/")!)
        try ArchonNetworkPolicy.publicInternet.validate(URL(string: "https://[::ffff:8.8.8.8]/")!)
        try ArchonNetworkPolicy.publicInternet.validate(URL(string: "https://[fec0::1]/")!) // deprecated site-local is not classified (documented limitation)
    }

    @Test("Host parsing: userinfo, case, trailing dots, and lookalike domains")
    func hostParsing() throws {
        let policy = ArchonNetworkPolicy.publicInternet
        try policy.validate(URL(string: "https://user:pass@example.com/")!)
        try policy.validate(URL(string: "https://localhost.example.com/")!)
        try policy.validate(URL(string: "https://1e100.net/")!)
        try policy.validate(URL(string: "https://10.example.com/")!)
        for raw in ["https://example.com@127.0.0.1/", "https://LOCALHOST/", "https://localhost./", "https://Printer.LOCAL/", "https://a.b.localhost/"] {
            #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress, "\(raw)") { try policy.validate(URL(string: raw)!) }
        }
        #expect(throws: ArchonNetworkPolicyError.invalidURL) { try policy.validate(URL(string: "https://./")!) }
        #expect(throws: ArchonNetworkPolicyError.invalidURL) { try policy.validate(URL(string: "file:///etc/passwd")!) }
        #expect(throws: ArchonNetworkPolicyError.invalidURL) { try policy.validate(URL(string: "/relative/path")!) }
    }

    @Test("Shorthand numeric IPv4 hosts that resolve to loopback/private are rejected", arguments: [
        "127.1", "127.0.1", "0x7f000001", "0x7f.0.0.1", "0x7F.1", "0177.0.0.1", "010.0.0.1", "2130706433", "0x0a000001", "192.168.1.01",
    ])
    func numericShorthandRejected(host: String) {
        #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) {
            try ArchonNetworkPolicy.publicInternet.validate(URL(string: "https://\(host)/")!)
        }
    }

    #if canImport(Darwin)
    @Test("Darwin resolver maps the shorthand hosts to loopback, proving the bypass is reachable")
    func resolverInterpretsShorthand() throws {
        for host in ["127.1", "0x7f000001", "0x7f.0.0.1"] {
            var hints = addrinfo()
            hints.ai_flags = AI_NUMERICHOST
            hints.ai_family = AF_INET
            var result: UnsafeMutablePointer<addrinfo>?
            try #require(getaddrinfo(host, nil, &hints, &result) == 0, "\(host)")
            defer { freeaddrinfo(result) }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            try #require(getnameinfo(result!.pointee.ai_addr, result!.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0)
            let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            #expect(text == "127.0.0.1", "\(host)")
        }
    }
    #endif

    @Test("Resolved-address validation: brackets, mapped loopback, malformed and zone-scoped input")
    func resolvedAddressEdges() throws {
        let policy = ArchonNetworkPolicy.publicInternet
        #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) { try policy.validateResolvedAddresses(["[::1]"]) }
        #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) { try policy.validateResolvedAddresses(["::ffff:127.0.0.1"]) }
        #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) { try policy.validateResolvedAddresses(["0177.0.0.1"]) }
        #expect(throws: ArchonNetworkPolicyError.resolutionFailed) { try policy.validateResolvedAddresses(["256.1.1.1"]) }
        #expect(throws: ArchonNetworkPolicyError.resolutionFailed) { try policy.validateResolvedAddresses(["1.2.3"]) }
        #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) { try policy.validateResolvedAddresses(["fe80::1%en0"]) } // Darwin inet_pton accepts the zone id; link-local fails closed
        #expect(throws: ArchonNetworkPolicyError.resolutionFailed) { try policy.validateResolvedAddresses([""]) }
        try policy.validateResolvedAddresses(["[2606:4700:4700::1111]", "93.184.216.34"])
        #expect(throws: ArchonNetworkPolicyError.resolutionFailed) { try ArchonNetworkPolicy.localDevelopment.validateResolvedAddresses([]) }
    }

    @Test("Network policy errors expose localizedDescription")
    func policyErrorLocalized() {
        let error: Error = ArchonNetworkPolicyError.zeroCloudViolation(provider: "OpenAI")
        #expect(error.localizedDescription == "Remote network egress to OpenAI is blocked by ZeroCloudMode.")
        #expect(ArchonNetworkPolicyError.zeroCloudViolation(provider: "a") != .zeroCloudViolation(provider: "b"))
    }
}

// MARK: - ZeroCloud (process-global state; serialized)

@Suite(.serialized)
struct ArchonNetworkSecurityProcessStateTests {
    @Test("ZeroCloud defaults off and task scope restores afterwards")
    func zeroCloudScoping() async throws {
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        #expect(!ArchonNetworkSecurity.isZeroCloudEnabled)
        try ArchonNetworkSecurity.ensureRemoteNetworkAllowed(provider: "P")
        try ArchonNetworkSecurity.ensureLoopbackEndpointAllowed(URL(string: "https://example.com/")!, provider: "P")
        await ArchonNetworkSecurity.withZeroCloud {
            #expect(ArchonNetworkSecurity.isZeroCloudEnabled)
        }
        #expect(!ArchonNetworkSecurity.isZeroCloudEnabled)
    }

    @Test("ZeroCloud blocks remote but allows loopback HTTP endpoints")
    func zeroCloudEnforcement() async {
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        await ArchonNetworkSecurity.withZeroCloud {
            #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "P")) {
                try ArchonNetworkSecurity.ensureRemoteNetworkAllowed(provider: "P")
            }
            for raw in ["http://localhost:8000/v1", "http://127.0.0.1:11434/", "http://[::1]:8080/", "HTTP://LOCALHOST/", "http://evil.example@localhost/"] {
                #expect(throws: Never.self, "\(raw)") {
                    try ArchonNetworkSecurity.ensureLoopbackEndpointAllowed(URL(string: raw)!, provider: "P")
                }
            }
            for raw in ["https://localhost:8000/", "http://example.com/", "http://192.168.1.1/", "file:///tmp/x", "http://127.0.0.2/", "http://localhost.evil.example/", "http://localhost@evil.example/", "http://127.1/"] {
                #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "P"), "should reject \(raw)") {
                    try ArchonNetworkSecurity.ensureLoopbackEndpointAllowed(URL(string: raw)!, provider: "P")
                }
            }
        }
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
    }

    @Test("ZeroCloud task-local does not leak to sibling tasks")
    func zeroCloudIsolation() async {
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await ArchonNetworkSecurity.withZeroCloud { ArchonNetworkSecurity.isZeroCloudEnabled } }
            group.addTask { ArchonNetworkSecurity.isZeroCloudEnabled }
            var results: [Bool] = []
            for await value in group { results.append(value) }
            #expect(results.count == 2)
            #expect(results.contains(true) && results.contains(false))
        }
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
    }

    @Test("Process-wide ZeroCloud toggles enforcement for unscoped work")
    func processWideToggle() throws {
        defer { ArchonNetworkSecurity.setProcessZeroCloudEnabled(false) }
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(true)
        #expect(ArchonNetworkSecurity.isZeroCloudEnabled)
        #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "Remote")) {
            try ArchonNetworkSecurity.ensureRemoteNetworkAllowed(provider: "Remote")
        }
        try ArchonNetworkSecurity.ensureLoopbackEndpointAllowed(URL(string: "http://localhost:1234/")!, provider: "Local")
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(true) // idempotent
        #expect(ArchonNetworkSecurity.isZeroCloudEnabled)
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        #expect(!ArchonNetworkSecurity.isZeroCloudEnabled)
        try ArchonNetworkSecurity.ensureRemoteNetworkAllowed(provider: "Remote")
    }

    @Test("withZeroCloud returns values, rethrows errors, and restores state after a throw")
    func scopedReturnAndThrow() async throws {
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        let value = await ArchonNetworkSecurity.withZeroCloud { 41 + 1 }
        #expect(value == 42)
        await #expect(throws: ArchonCoreError.invalidConfiguration("boom")) {
            try await ArchonNetworkSecurity.withZeroCloud { () async throws -> Int in
                throw ArchonCoreError.invalidConfiguration("boom")
            }
        }
        #expect(!ArchonNetworkSecurity.isZeroCloudEnabled)
    }

    @Test("Scope inherits into child and unstructured tasks but not detached tasks")
    func scopedInheritance() async {
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        let observed = await ArchonNetworkSecurity.withZeroCloud { () async -> [Bool] in
            async let child = ArchonNetworkSecurity.isZeroCloudEnabled
            let grouped = await withTaskGroup(of: Bool.self) { group in
                group.addTask { ArchonNetworkSecurity.isZeroCloudEnabled }
                return await group.next() ?? false
            }
            let unstructured = await Task { ArchonNetworkSecurity.isZeroCloudEnabled }.value
            let detached = await Task.detached { ArchonNetworkSecurity.isZeroCloudEnabled }.value
            return [await child, grouped, unstructured, detached]
        }
        #expect(observed == [true, true, true, false])
    }

    @Test("Scoped ZeroCloud cannot be disabled by the process-wide switch")
    func scopeOverridesProcess() async {
        defer { ArchonNetworkSecurity.setProcessZeroCloudEnabled(false) }
        await ArchonNetworkSecurity.withZeroCloud {
            ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
            #expect(ArchonNetworkSecurity.isZeroCloudEnabled)
        }
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(true)
        await ArchonNetworkSecurity.withZeroCloud {
            #expect(ArchonNetworkSecurity.isZeroCloudEnabled)
        }
    }

    @Test("Cancellation inside a ZeroCloud scope propagates as CancellationError")
    func scopedCancellation() async {
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        let task = Task {
            try await ArchonNetworkSecurity.withZeroCloud {
                try await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        task.cancel()
        do {
            try await task.value
            Issue.record("cancelled scope should throw")
        } catch {
            #expect(error is CancellationError)
            #expect(error.isCancellation)
        }
        #expect(!ArchonNetworkSecurity.isZeroCloudEnabled)
    }

    @Test("Concurrent process toggles and reads are race-free and settle on the last write")
    func concurrentToggles() async {
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<500 {
                group.addTask {
                    if i.isMultiple(of: 2) {
                        ArchonNetworkSecurity.setProcessZeroCloudEnabled(i.isMultiple(of: 4))
                    } else {
                        _ = ArchonNetworkSecurity.isZeroCloudEnabled
                    }
                }
            }
        }
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(true)
        #expect(ArchonNetworkSecurity.isZeroCloudEnabled)
        ArchonNetworkSecurity.setProcessZeroCloudEnabled(false)
        #expect(!ArchonNetworkSecurity.isZeroCloudEnabled)
    }
}

// MARK: - Structured output protocol and cross-API integration

struct ArchonCoreIntegrationTests {
    @Test("Structured output conformers receive the prompt and requested schema type")
    func structuredOutputContract() async throws {
        let provider = CapturingStructuredProvider(json: #"{"a":1,"b":"x"}"#)
        let any: any ArchonStructuredOutputProvider = provider
        let pair = try await any.generateStructuredOutput(prompt: "make a pair", responseSchema: Pair.self)
        #expect(pair == Pair(a: 1, b: "x"))
        let dict = try await any.generateStructuredOutput(prompt: "as dict", responseSchema: [String: AnyCodableValue].self)
        #expect(dict["b"] == .string("x"))
        let log = await provider.prompts.entries
        #expect(log.map(\.0) == ["make a pair", "as dict"])
        #expect(log[0].1.hasSuffix("Pair"))
    }

    @Test("Structured output calls honor task cancellation")
    func structuredOutputCancellation() async {
        let task = Task { try await SlowStructuredProvider().generateStructuredOutput(prompt: "p", responseSchema: Pair.self) }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("cancelled generation should throw")
        } catch {
            #expect(error.isCancellation)
        }
    }

    @Test("Host pipeline: device budget gates a capability, policy validates egress, and audit stays redacted")
    func endToEndPipeline() async throws {
        let device = device(.iOS, physical: 8 * gib, available: 6 * gib)
        let registry = ArchonCapabilityRegistry()
        let modelBytes: UInt64 = 2 * gib
        if device.recommendedModelMemoryBytes >= modelBytes {
            await registry.registerAvailable(id: "model.local", description: "Local 4B model", requiredPermissions: [.storage])
        } else {
            await registry.register(ArchonCapabilityStatus(capability: ArchonCapability(id: "model.local", description: "Local 4B model"), state: .degraded, reason: "insufficient memory"))
        }
        let sink = RecordingAuditSink()
        let status = try await registry.require("model.local", grantedPermissions: [.storage])
        #expect(status.isAvailable)
        try ArchonNetworkPolicy.publicInternet.validate(URL(string: "https://huggingface.co/model")!)
        await sink.record(ArchonAuditEvent(category: "model", action: "download", outcome: "allowed", metadata: ["host": "huggingface.co", "hf_token": "secret"]))
        #expect(throws: ArchonNetworkPolicyError.privateNetworkAddress) {
            try ArchonNetworkPolicy.publicInternet.validate(URL(string: "https://127.1/model")!)
        }
        await sink.record(ArchonAuditEvent(category: "model", action: "download", outcome: "denied", metadata: ["host": "127.1"]))
        let events = await sink.events
        #expect(events.map(\.outcome) == ["allowed", "denied"])
        #expect(events[0].metadata["hf_token"] == "<redacted>")
        let tooBig = ArchonDeviceCapabilities(platform: .iOS, osVersion: ArchonOSVersion(major: 27), physicalMemoryBytes: 4 * gib, availableMemoryBytes: 1 * gib, processorCount: 6, deviceArchitecture: "arm64", supportsAppleFoundationModels: false, supportsCoreAI: false)
        #expect(tooBig.recommendedModelMemoryBytes < modelBytes)
    }
}

private enum AnyCodableValue: Codable, Equatable, Sendable {
    case int(Int), string(String)
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { self = .int(i) } else { self = .string(try c.decode(String.self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .int(let i): try c.encode(i); case .string(let s): try c.encode(s) }
    }
}
