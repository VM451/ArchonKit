// This file intentionally imports only `ArchonFull` (plus Foundation/Testing).
// Every module-qualified name below must therefore resolve through the
// `@_exported import` declarations in Sources/ArchonFull/ArchonFull.swift.
import Foundation
import Testing
import ArchonFull

@Suite("ArchonFull re-export surface")
struct ArchonFullReExportTests {
    private static let expectedModules = [
        "ArchonCore", "ArchonModels", "ArchonAgent", "ArchonContext",
        "ArchonMemory", "ArchonSearch", "ArchonSandbox", "ArchonConnect",
        "ArchonComputerUse", "ArchonVision", "ArchonAutomation", "ArchonModelsUI"
    ]

    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    @Test("ArchonFull.swift re-exports exactly the ArchonFull target dependencies declared in Package.swift")
    func reExportListMatchesManifestDependencies() throws {
        let root = Self.repositoryRoot
        let umbrella = try String(contentsOf: root.appendingPathComponent("Sources/ArchonFull/ArchonFull.swift"), encoding: .utf8)
        let exported = umbrella
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        #expect(exported.allSatisfy { $0.hasPrefix("@_exported import ") }, "ArchonFull must contain only re-exports")
        let exportedModules = exported.map { String($0.dropFirst("@_exported import ".count)) }
        #expect(exportedModules == Self.expectedModules)
        #expect(Set(exportedModules).count == exportedModules.count, "duplicate re-export")

        let manifest = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        let targetStart = try #require(manifest.range(of: "name: \"ArchonFull\",\n            dependencies: ["))
        let targetEnd = try #require(manifest.range(of: "]", range: targetStart.upperBound..<manifest.endIndex))
        let dependencies = manifest[targetStart.upperBound..<targetEnd.lowerBound]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty }
        #expect(Set(dependencies) == Set(exportedModules))
        #expect(!dependencies.contains("ArchonInference"), "ArchonFull must not pull the llama runtime")
        #expect(manifest.contains(".library(name: \"ArchonFull\", targets: [\"ArchonFull\"])"))
    }

    @Test("ArchonCore is re-exported: OS version ordering and redaction behave")
    func archonCore() {
        #expect(ArchonOSVersion(major: 27, minor: 1) > ArchonOSVersion(major: 27))
        #expect(ArchonOSVersion(major: 1, minor: 2, patch: 3).stringValue == "1.2.3")
        let redacted = ArchonRedactor.redact(["Authorization": "Bearer x", "model": "m"])
        #expect(redacted == ["Authorization": "<redacted>", "model": "m"])
        #expect(Set(ArchonPlatform.allCases.map(\.rawValue)) == ["iOS", "iPadOS", "macOS", "visionOS"])
    }

    @Test("ArchonModels is re-exported: manifest validation and prep recipes fail closed")
    func archonModels() {
        let valid = ArchonModels.ArchonModelManifest(modelID: "full/demo", modelName: "Demo", runtime: .mlx, format: .mlx)
        let report = ArchonModels.ModelManifestValidator.validate(valid)
        #expect(report.isValid)
        let raw = ArchonModelManifest(modelID: "", modelName: "Raw", runtime: .mlx, format: .gguf)
        let rawReport = ModelManifestValidator.validate(raw)
        #expect(!rawReport.isValid)
        #expect(rawReport.errors.contains("modelID must not be empty."))
        #expect(ModelPrepRecipeIndex.recipe(source: .gguf, target: .mlx) != nil)
        #expect(ModelPrepRecipeIndex.recipe(source: .mlx, target: .mlx) == nil)
        #expect(ModelPrepRecipeIndex.recipe(source: .gguf, target: .mlx, family: "not-a-family") == nil)
        #expect(ModelSearchRequest(query: "", limit: 0).limit == 1)
        #expect(ModelSearchRequest(query: "", limit: 10_000).limit == 100)
    }

    @Test("ArchonAgent is re-exported: local-only routing never selects cloud and reports unavailability")
    func archonAgent() {
        let noSystemModel = ArchonDeviceCapabilities(
            platform: .macOS, osVersion: ArchonOSVersion(major: 27),
            physicalMemoryBytes: 8_000_000_000, availableMemoryBytes: 4_000_000_000,
            processorCount: 8, deviceArchitecture: "arm64",
            supportsAppleFoundationModels: false, supportsCoreAI: false
        )
        let appleOnly = ArchonAgent.AgentModelRouter.select(policy: ArchonAgent.ModelPolicy(privacy: .appleOnly), device: noSystemModel)
        #expect(appleOnly == .unavailable("Apple Foundation Models are unavailable on this device."))

        let withSystemModel = ArchonDeviceCapabilities(
            platform: .macOS, osVersion: ArchonOSVersion(major: 27),
            physicalMemoryBytes: 16_000_000_000, availableMemoryBytes: 12_000_000_000,
            processorCount: 10, deviceArchitecture: "arm64",
            supportsAppleFoundationModels: true, supportsCoreAI: true
        )
        #expect(AgentModelRouter.select(policy: ModelPolicy(privacy: .appleOnly), device: withSystemModel) == .appleFoundationModel)
        #expect(AgentModelRouter.select(policy: ModelPolicy(privacy: .appleOnly, capability: .vision), device: withSystemModel)
            == .unavailable("Apple Foundation Models are only selected here for text generation; the requested capability requires another runtime."))
    }

    @Test("ArchonContext is re-exported: budgets reject negatives and the estimator is deterministic")
    func archonContext() throws {
        #expect(throws: ArchonContext.ContextBuilderError.invalidBudget) {
            try ArchonContext.ContextBudget(maxTokens: -1)
        }
        let budget = try ContextBudget(maxUTF8Bytes: 0, maxFragments: 0, maxTokens: 0)
        #expect(budget.maxFragments == 0)
        let estimator = ArchonContext.UTF8ContextTokenEstimator()
        #expect(estimator.estimateTokens("") == 0)
        #expect(estimator.estimateTokens("abcd") == 1)
        #expect(estimator.estimateTokens("abcde") == 2)
    }

    @Test("ArchonMemory is re-exported: errors and filters carry concrete values")
    func archonMemory() {
        let error = ArchonMemory.ArchonMemoryError.inputTooLarge(maxBytes: 42)
        #expect(error.errorDescription == "Input exceeds the maximum supported size of 42 bytes.")
        let filter = ArchonMemory.MemoryFilter(userId: "u", includeDeleted: true, activeAt: nil)
        #expect(filter.userId == "u")
        #expect(filter.includeDeleted)
        #expect(filter.activeAt == nil)
        #expect(MemoryFilter() != filter)
    }

    @Test("ArchonSearch is re-exported: on-device configuration stays native-only")
    func archonSearch() {
        #expect(ArchonSearchConfiguration.onDevice().routingMode == .nativeOnly)
    }

    @Test("ArchonSandbox is re-exported: secure configuration and workspace mutation")
    func archonSandbox() {
        #expect(ArchonSandbox.SandboxConfiguration.secure.maxMemoryMB == 128)
        var workspace = ArchonSandbox.SandboxWorkspace(name: "w", fileMap: [:])
        #expect(workspace.file(at: "a.txt") == nil)
        workspace.upsertFile(SandboxFile(path: "a.txt", text: "x"))
        #expect(workspace.file(at: "a.txt") != nil)
    }

    @Test("ArchonConnect is re-exported: JSONValue round-trips and MCP risk tiers are stable")
    func archonConnect() throws {
        let value: ArchonConnect.JSONValue = .object(["n": .number(1), "a": .array([.bool(true), .null, .string("s")])])
        let decoded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        #expect(decoded == value)
        #expect(ArchonConnect.MCPRisk.allCases.map(\.rawValue) == ["read", "modify", "sensitive", "destructive", "external"])
    }

    @Test("ArchonComputerUse is re-exported: approvals are valid only inside their window")
    func archonComputerUse() {
        let issued = Date(timeIntervalSince1970: 1_000)
        let approval = ArchonComputerUse.ComputerUseApproval(actionID: "a", issuedAt: issued)
        #expect(approval.expiresAt == issued.addingTimeInterval(300))
        #expect(approval.isValid(at: issued))
        #expect(approval.isValid(at: issued.addingTimeInterval(300)))
        #expect(!approval.isValid(at: issued.addingTimeInterval(300.001)))
        #expect(!approval.isValid(at: issued.addingTimeInterval(-0.001)))
        #expect(ArchonComputerUse.ComputerUseRisk.allCases.count == 6)
    }

    @Test("ArchonVision is re-exported: frame validation enforces size, MIME and dimension limits")
    func archonVision() throws {
        let png = ArchonVision.VisionFrame(source: .stillImage, mimeType: "image/PNG", data: Data([1]), pixelWidth: 1, pixelHeight: 1)
        #expect(try png.validated() == png)
        #expect(throws: ArchonVision.VisionError.invalidFrame(reason: "frame data is empty")) {
            try VisionFrame(source: .screen, mimeType: "image/png", data: Data()).validated()
        }
        #expect(throws: VisionError.invalidFrame(reason: "mimeType must be PNG, JPEG, HEIC, or HEIF")) {
            try VisionFrame(source: .screen, mimeType: "image/gif", data: Data([1])).validated()
        }
        #expect(throws: VisionError.invalidFrame(reason: "frame data exceeds 20 MiB")) {
            try VisionFrame(source: .screen, mimeType: "image/png", data: Data(count: VisionFrame.maximumByteCount + 1)).validated()
        }
        #expect(throws: VisionError.invalidFrame(reason: "pixelWidth must be positive")) {
            try VisionFrame(source: .screen, mimeType: "image/png", data: Data([1]), pixelWidth: 0).validated()
        }
    }

    @Test("ArchonAutomation is re-exported: triggers validate their required fields")
    func archonAutomation() throws {
        #expect(try ArchonAutomation.AutomationTrigger.fileChanged(path: "/tmp/x").validated().kind == .fileChanged)
        #expect(throws: ArchonAutomation.AutomationError.invalidJob("repeating trigger requires a positive interval")) {
            try AutomationTrigger.repeating(every: 0).validated()
        }
        #expect(throws: AutomationError.invalidJob("externalEvent trigger requires an event name")) {
            try AutomationTrigger.externalEvent(named: "").validated()
        }
        #expect(AutomationError.missingHandler("k").errorDescription == "No automation action handler is registered for 'k'.")
    }

    @Test("ArchonModelsUI is re-exported: accessibility identifiers and view-model state")
    @MainActor
    func archonModelsUI() async throws {
        #expect(ArchonModelsUI.ModelAccessibilityIDs.browserBenchmark(variantID: "v") == "archon.models.browser.benchmark.v")
        #expect(ModelAccessibilityIDs.librarySize(modelID: "m") == "archon.models.library.size.m")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("archon-full-ui-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let viewModel = ArchonModelsUI.ModelLibraryViewModel(library: ModelLibrary(rootURL: root))
        #expect(viewModel.state == .idle)
        viewModel.recordProgress(variantID: "v", value: 1.5)
        viewModel.recordProgress(variantID: "w", value: -1)
        #expect(viewModel.progress == ["v": 1, "w": 0])
        await viewModel.refresh()
        #expect(viewModel.state == .loaded)
        #expect(viewModel.models.isEmpty)
        #expect(viewModel.lastError == nil)
    }

    @Test("Cross-product: a manifest validated by ArchonModels drives ModelCompatibilityAnalyzer device fit")
    func crossProductManifestToCompatibility() {
        let device = ArchonDeviceCapabilities(
            platform: .iOS, osVersion: ArchonOSVersion(major: 27),
            physicalMemoryBytes: 8_000_000_000, availableMemoryBytes: 5_000_000_000,
            processorCount: 6, deviceArchitecture: "arm64",
            supportsAppleFoundationModels: true, supportsCoreAI: false
        )
        let huge = ModelVariant(
            id: "huge", name: "Huge", modelID: "huge", source: .localImport,
            format: .mlx, runtime: .mlx, estimatedMemoryBytes: 200_000_000_000
        )
        let analysis = ModelCompatibilityAnalyzer.analyze(variant: huge, device: device)
        #expect(!analysis.canLoad)
        #expect(!analysis.reasons.isEmpty)
    }
}
