import Foundation
import Testing
import ArchonCore
@testable import ArchonModels

/// Test double for the external inference runtime boundary. Records calls so
/// the manager's observable delegation can be asserted.
private actor RecordingRuntimeAdapter: ModelRuntimeAdapter {
    private(set) var loads: [String] = []
    private(set) var unloads: [String] = []
    private let failingIDs: Set<String>

    init(failingIDs: Set<String> = []) {
        self.failingIDs = failingIDs
    }

    func load(model: InstalledModel) async throws {
        loads.append(model.id)
        if failingIDs.contains(model.id) { throw ArchonModelsError.backgroundTransferFailed("runtime") }
    }

    func unload(model: InstalledModel) async {
        unloads.append(model.id)
    }
}

private func lifecycleDevice(thermalState: ArchonThermalState = .nominal) -> ArchonDeviceCapabilities {
    ArchonDeviceCapabilities(
        platform: .macOS, osVersion: ArchonOSVersion(major: 27),
        physicalMemoryBytes: 64_000_000_000, availableMemoryBytes: 48_000_000_000,
        processorCount: 8, deviceArchitecture: "arm64",
        supportsAppleFoundationModels: false, supportsCoreAI: true, thermalState: thermalState
    )
}

private func lifecycleModel(_ id: String, estimatedMemoryBytes: Int64? = 1_024) -> InstalledModel {
    InstalledModel(
        id: id,
        directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent("archon-verify-\(id)"),
        manifest: ArchonModelManifest(
            modelID: "org/\(id)", modelName: id, runtime: .coreAI, format: .aimodel,
            estimatedMemoryBytes: estimatedMemoryBytes
        ),
        installedAt: Date(timeIntervalSince1970: 42)
    )
}

private func temporaryRoot(_ label: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("archon-verify-\(label)-\(UUID().uuidString)", isDirectory: true)
}

/// Writes a minimal MLX package directory fixture.
private func writeMLXFixture(at url: URL, payload: String = "mlx-fixture") throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try Data(#"{"model_type":"test","quantization":{"bits":4,"group_size":32}}"#.utf8)
        .write(to: url.appendingPathComponent("config.json"))
    try Data("{}".utf8).write(to: url.appendingPathComponent("tokenizer.json"))
    try Data(payload.utf8).write(to: url.appendingPathComponent("weights.safetensors"))
}

@Suite("Verification: lifecycle and library")
struct VerificationLifecycleTests {
    // MARK: Download policy / state

    @Test("Download policy constants, defaults and backoff boundaries")
    func downloadPolicyBackoff() {
        #expect(ModelDownloadPolicy.maximumAllowedAttempts == 10)
        #expect(ModelDownloadPolicy.maximumRetryBackoff == 60)
        let defaults = ModelDownloadPolicy()
        #expect(defaults.maxAttempts == 3)
        #expect(defaults.initialBackoff == 1)
        #expect(defaults.maximumBackoff == 30)
        #expect(defaults.maximumDownloadBytes == 16 * 1024 * 1024 * 1024)
        #expect(defaults == ModelDownloadPolicy(maxAttempts: 3, initialBackoff: 1, maximumBackoff: 30))

        #expect(defaults.backoffDelay(forRetryIndex: 0) == 0)
        #expect(defaults.backoffDelay(forRetryIndex: -5) == 0)
        #expect(defaults.backoffDelay(forRetryIndex: 1) == 1)
        #expect(defaults.backoffDelay(forRetryIndex: 2) == 2)
        #expect(defaults.backoffDelay(forRetryIndex: 5) == 16)
        #expect(defaults.backoffDelay(forRetryIndex: 6) == 30)
        #expect(defaults.backoffDelay(forRetryIndex: .max) == 30)

        let clamped = ModelDownloadPolicy(maxAttempts: 99, initialBackoff: -4, maximumBackoff: -9, maximumDownloadBytes: 0)
        #expect(clamped.maxAttempts == 10)
        #expect(clamped.initialBackoff == 0)
        #expect(clamped.maximumBackoff == 0)
        #expect(clamped.maximumDownloadBytes == 1)
        #expect(ModelDownloadPolicy(maxAttempts: 0).maxAttempts == 1)
        #expect(ModelDownloadPolicy(initialBackoff: 50, maximumBackoff: 5).maximumBackoff == 50)

        // A zero initial backoff must stay zero for every retry index, even
        // where the exponential factor overflows to infinity.
        let immediate = ModelDownloadPolicy(initialBackoff: 0, maximumBackoff: 30)
        #expect(immediate.backoffDelay(forRetryIndex: 3) == 0)
        #expect(immediate.backoffDelay(forRetryIndex: 2_000) == 0)
        #expect(immediate.backoffDelay(forRetryIndex: .max) == 0)
    }

    @Test("Download state exposes attempt info only for downloading, paused and failed")
    func downloadStateAttempt() {
        let attempt = ModelDownloadAttempt(attempt: 2, maxAttempts: 3)
        let model = lifecycleModel("state")
        let candidate = ModelUpdateCandidate(
            id: "c", installedModelID: "state", sourceRepository: "org/state",
            currentRevision: "a", availableRevision: "b"
        )
        #expect(ModelDownloadState.downloading(progress: 0.5, bytesDownloaded: 1, totalBytes: nil, attempt: attempt).attempt == attempt)
        #expect(ModelDownloadState.paused(attempt: attempt).attempt == attempt)
        #expect(ModelDownloadState.failed("x", attempt: attempt).attempt == attempt)
        #expect(ModelDownloadState.paused(attempt: nil).attempt == nil)
        let withoutAttempt: [ModelDownloadState] = [
            .queued, .resolving, .verifying, .installing, .ready(model), .updateAvailable(candidate), .cancelled
        ]
        for state in withoutAttempt { #expect(state.attempt == nil) }
        #expect(ModelDownloadState.ready(model) == .ready(model))
        #expect(ModelDownloadState.ready(model) != .ready(lifecycleModel("other")))
        #expect(ModelDownloadState.failed("a", attempt: nil) != .failed("b", attempt: nil))
        #expect(ModelDownloadState.updateAvailable(candidate) == .updateAvailable(candidate))

        let event = ModelDownloadEvent(variantID: "v", state: .verifying)
        #expect(event.variantID == "v")
        #expect(event.state == .verifying)

        #expect(candidate.id == "c")
        #expect(candidate.installedModelID == "state")
        #expect(candidate.sourceRepository == "org/state")
        #expect(candidate.currentRevision == "a")
        #expect(candidate.availableRevision == "b")
        #expect(candidate.variant == nil)
        #expect(candidate.logoURL == nil)
    }

    @Test("Download request stores every field and defaults optionals to nil")
    func downloadRequestFields() throws {
        let variant = ModelVariant(id: "v", name: "V", modelID: "org/m", source: .huggingFace, format: .mlx, runtime: .mlx)
        let minimal = ModelDownloadRequest(variant: variant, modelName: "M")
        #expect(minimal.variant == variant)
        #expect(minimal.modelName == "M")
        #expect(minimal.family == nil)
        #expect(minimal.license == nil)
        #expect(minimal.logoURL == nil)
        #expect(minimal.sourceRepository == nil)
        #expect(minimal.sourceRevision == nil)
        #expect(minimal.replacementInstallationID == nil)
        let logo = try #require(URL(string: "https://example.com/logo.png"))
        let full = ModelDownloadRequest(
            variant: variant, modelName: "M", family: "f", license: ModelLicenseMetadata(identifier: "mit"),
            logoURL: logo, sourceRepository: "org/m", sourceRevision: "rev", replacementInstallationID: "old"
        )
        #expect(full.family == "f")
        #expect(full.license == ModelLicenseMetadata(identifier: "mit"))
        #expect(full.logoURL == logo)
        #expect(full.sourceRepository == "org/m")
        #expect(full.sourceRevision == "rev")
        #expect(full.replacementInstallationID == "old")
    }

    @Test("Managed state and memory pressure raw values")
    func lifecycleEnumContract() {
        #expect(ManagedModelState.allCases.map(\.rawValue) ==
            ["installed", "warming", "ready", "idle", "unloaded", "cancelled", "failed"])
        #expect(ModelMemoryPressure.allCases.map(\.rawValue) == ["normal", "warning", "critical"])
    }

    // MARK: Load manager

    @Test("Default runtime adapter fails closed and leaves the model non-resident")
    func unavailableAdapter() async throws {
        let model = lifecycleModel("unavailable")
        await #expect(throws: ArchonModelsError.incompatible(.unsupportedFormat)) {
            try await UnavailableModelRuntimeAdapter().load(model: model)
        }
        let manager = ModelLoadManager()
        #expect(await manager.state(for: model.id) == nil)
        await #expect(throws: ArchonModelsError.incompatible(.unsupportedFormat)) {
            try await manager.load(model, on: lifecycleDevice())
        }
        #expect(await manager.state(for: model.id) == .failed)
        #expect(await manager.loadedModel(id: model.id) == nil)
        #expect(await manager.loadedModelIDs().isEmpty)
        #expect(await manager.loadedModelMemoryBytes() == 0)
    }

    @Test("Prewarm, markIdle and reload walk the resident state machine")
    func prewarmIdleReload() async throws {
        let adapter = RecordingRuntimeAdapter()
        let manager = ModelLoadManager(adapter: adapter)
        let model = lifecycleModel("prewarm")
        let device = lifecycleDevice()

        // markIdle on a model that is not ready is a no-op.
        await manager.markIdle(modelID: model.id)
        #expect(await manager.state(for: model.id) == nil)

        try await manager.prewarm(model, on: device)
        #expect(await manager.state(for: model.id) == .ready)
        #expect(await adapter.loads == [model.id])
        let expectedPeak = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemoryBytes(
            for: ModelVariant(id: "x", name: "x", modelID: "x", source: .localImport,
                              format: .aimodel, runtime: .coreAI, estimatedMemoryBytes: 1_024)
        ))
        #expect(await manager.loadedModelMemoryBytes() == expectedPeak)

        await manager.markIdle(modelID: model.id)
        #expect(await manager.state(for: model.id) == .idle)
        #expect(await manager.loadedModel(id: model.id) == model)
        #expect(await manager.loadedModelIDs() == [model.id])

        // Reloading an idle model reactivates it without touching the runtime.
        try await manager.load(model, on: device)
        #expect(await manager.state(for: model.id) == .ready)
        #expect(await adapter.loads == [model.id])

        await manager.unload(model)
        #expect(await manager.state(for: model.id) == .unloaded)
        #expect(await manager.loadedModel(id: model.id) == nil)
        #expect(await manager.loadedModelMemoryBytes() == 0)
        #expect(await adapter.unloads == [model.id])
    }

    @Test("Runtime load failure is surfaced, recorded as failed, and retryable")
    func loadFailureState() async throws {
        let adapter = RecordingRuntimeAdapter(failingIDs: ["bad"])
        let manager = ModelLoadManager(adapter: adapter)
        let bad = lifecycleModel("bad")
        await #expect(throws: ArchonModelsError.backgroundTransferFailed("runtime")) {
            try await manager.load(bad, on: lifecycleDevice())
        }
        #expect(await manager.state(for: "bad") == .failed)
        await #expect(throws: ArchonModelsError.backgroundTransferFailed("runtime")) {
            try await manager.load(bad, on: lifecycleDevice())
        }
        #expect(await adapter.loads == ["bad", "bad"])

        // A thermally constrained device is rejected before the runtime is called.
        let good = lifecycleModel("good")
        await #expect(throws: ArchonModelsError.incompatible(.thermalConstrained)) {
            try await manager.load(good, on: lifecycleDevice(thermalState: .critical))
        }
        #expect(await manager.state(for: "good") == nil)
        #expect(await adapter.loads == ["bad", "bad"])
    }

    @Test("switchTo restores the previous resident model when the replacement fails")
    func switchRestoresOnFailure() async throws {
        let adapter = RecordingRuntimeAdapter(failingIDs: ["bad"])
        let manager = ModelLoadManager(adapter: adapter)
        let good = lifecycleModel("good")
        try await manager.load(good, on: lifecycleDevice())
        await #expect(throws: ArchonModelsError.backgroundTransferFailed("runtime")) {
            try await manager.switchTo(lifecycleModel("bad"), on: lifecycleDevice())
        }
        #expect(await manager.state(for: "good") == .ready)
        #expect(await manager.state(for: "bad") == .failed)
        #expect(await manager.loadedModelIDs() == ["good"])
        #expect(await adapter.unloads == ["good"])
        #expect(await adapter.loads == ["good", "bad", "good"])
    }

    @Test("Background transition unloads only idle models unless unloadAll is requested")
    func backgroundTransition() async throws {
        let adapter = RecordingRuntimeAdapter()
        let manager = ModelLoadManager(adapter: adapter)
        let active = lifecycleModel("active")
        let idle = lifecycleModel("idle")
        try await manager.load(active, on: lifecycleDevice())
        try await manager.load(idle, on: lifecycleDevice())
        await manager.markIdle(modelID: idle.id)
        #expect(await manager.loadedModelIDs() == ["active", "idle"])

        await manager.handleApplicationDidEnterBackground()
        #expect(await manager.state(for: "idle") == .unloaded)
        #expect(await manager.state(for: "active") == .ready)
        #expect(await adapter.unloads == ["idle"])

        await manager.handleApplicationDidEnterBackground(unloadAll: true)
        #expect(await manager.state(for: "active") == .unloaded)
        #expect(await manager.loadedModelIDs().isEmpty)
        #expect(await adapter.unloads == ["idle", "active"])
    }

    @Test("Memory pressure: normal keeps, warning drops idle, critical drops all")
    func memoryPressure() async throws {
        let adapter = RecordingRuntimeAdapter()
        let manager = ModelLoadManager(adapter: adapter)
        let active = lifecycleModel("active")
        let idle = lifecycleModel("idle")
        try await manager.load(active, on: lifecycleDevice())
        try await manager.load(idle, on: lifecycleDevice())
        await manager.markIdle(modelID: idle.id)

        await manager.handleMemoryPressure(.normal)
        #expect(await manager.loadedModelIDs() == ["active", "idle"])
        #expect(await adapter.unloads.isEmpty)

        await manager.handleMemoryPressure(.warning)
        #expect(await manager.loadedModelIDs() == ["active"])
        #expect(await manager.state(for: "idle") == .unloaded)

        await manager.handleMemoryPressure(.critical)
        #expect(await manager.loadedModelIDs().isEmpty)
        #expect(await adapter.unloads == ["idle", "active"])
    }

    @Test("Thermal state: only serious and critical unload resident models")
    func thermalState() async throws {
        for state in [ArchonThermalState.nominal, .fair, .unknown] {
            let manager = ModelLoadManager(adapter: RecordingRuntimeAdapter())
            try await manager.load(lifecycleModel("m"), on: lifecycleDevice())
            await manager.handleThermalState(state)
            #expect(await manager.state(for: "m") == .ready)
        }
        for state in [ArchonThermalState.serious, .critical] {
            let adapter = RecordingRuntimeAdapter()
            let manager = ModelLoadManager(adapter: adapter)
            try await manager.load(lifecycleModel("m"), on: lifecycleDevice())
            await manager.handleThermalState(state)
            #expect(await manager.state(for: "m") == .unloaded)
            #expect(await adapter.unloads == ["m"])
        }
    }

    @Test("unloadIdleModels honors the age cutoff and never touches active models")
    func unloadIdleByAge() async throws {
        let adapter = RecordingRuntimeAdapter()
        let manager = ModelLoadManager(adapter: adapter)
        let active = lifecycleModel("active")
        let idle = lifecycleModel("idle")
        try await manager.load(active, on: lifecycleDevice())
        try await manager.load(idle, on: lifecycleDevice())
        await manager.markIdle(modelID: idle.id)

        await manager.unloadIdleModels(olderThan: 3_600)
        #expect(await manager.state(for: "idle") == .idle)
        // Negative ages are treated as zero, which unloads every idle model.
        await manager.unloadIdleModels(olderThan: -10)
        #expect(await manager.state(for: "idle") == .unloaded)
        #expect(await manager.state(for: "active") == .ready)
        #expect(await adapter.unloads == ["idle"])
    }

    @Test("cancelLoad for an unknown model is a harmless no-op")
    func cancelUnknownLoad() async {
        let manager = ModelLoadManager(adapter: RecordingRuntimeAdapter())
        await manager.cancelLoad(modelID: "missing")
        #expect(await manager.state(for: "missing") == nil)
    }

    // MARK: Installed model

    @Test("Installed model resolves artifact and resource URLs and rejects path escapes")
    func installedModelURLs() throws {
        let root = temporaryRoot("installed")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let explicit = InstalledModel(
            id: "explicit", directoryURL: root,
            manifest: ArchonModelManifest(modelID: "org/m", modelName: "M", runtime: .mlx, format: .mlx, artifactPath: "model.mlx"),
            installedAt: Date(timeIntervalSince1970: 7)
        )
        #expect(explicit.id == "explicit")
        #expect(explicit.directoryURL == root)
        #expect(explicit.installedAt == Date(timeIntervalSince1970: 7))
        #expect(explicit.artifactURL.lastPathComponent == "model.mlx")
        #expect(explicit.resourceURL(ModelResource(name: "w", relativePath: "sub/weights.bin"))?.path
            == root.appendingPathComponent("model.mlx/sub/weights.bin").standardizedFileURL.path)
        #expect(explicit.resourceURL(ModelResource(name: "w", relativePath: "../escape")) == nil)
        #expect(explicit.resourceURL(ModelResource(name: "w", relativePath: "a/../../escape")) == nil)
        #expect(explicit.resourceURL(ModelResource(name: "w", relativePath: "")) == nil)
        #expect(explicit.resourceURL(ModelResource(name: "w", relativePath: ".")) == nil)

        // Legacy manifests without artifactPath: first non-manifest child, else the directory.
        let legacy = InstalledModel(
            id: "legacy", directoryURL: root,
            manifest: ArchonModelManifest(modelID: "org/m", modelName: "M", runtime: .mlx, format: .mlx)
        )
        #expect(legacy.artifactURL.standardizedFileURL.path == root.standardizedFileURL.path)
        try Data("{}".utf8).write(to: root.appendingPathComponent(ArchonModelManifest.filename))
        #expect(legacy.artifactURL.standardizedFileURL.path == root.standardizedFileURL.path)
        try Data("x".utf8).write(to: root.appendingPathComponent("weights.bin"))
        #expect(legacy.artifactURL.lastPathComponent == "weights.bin")
    }

    // MARK: Manifest helpers

    @Test("Manifest schema and experimental copies change only the targeted field")
    func manifestCopies() throws {
        #expect(ArchonModelManifest.filename == "archon-model.json")
        #expect(ArchonModelManifest.currentSchemaVersion == 1)
        let manifest = ArchonModelManifest(
            schemaVersion: 0, modelID: "org/m", modelName: "M", family: "fam", sourceRepository: "org/m",
            sourceRevision: "rev", license: ModelLicenseMetadata(identifier: "mit"), runtime: .mlx, format: .mlx,
            architecture: "arch", artifactPath: "m.mlx",
            modelResources: [ModelResource(id: "r", name: "r", relativePath: "r")],
            tokenizerResources: [ModelResource(id: "t", name: "t", relativePath: "t")],
            checksum: String(repeating: "a", count: 64), modelSizeBytes: 5, parameterCount: 6,
            platforms: [.iOS], minimumOS: ArchonOSVersion(major: 27), contextLength: 7, precision: "fp16",
            quantization: "q4", kvCacheBytesPerToken: 8, estimatedMemoryBytes: 9,
            estimatedQualityScore: 0.5, estimatedTokensPerSecond: 10
        )
        let current = manifest.withCurrentSchemaVersion()
        #expect(current.schemaVersion == 1)
        #expect(current.withExperimental(false) == ArchonModelManifest(
            schemaVersion: 1, modelID: "org/m", modelName: "M", family: "fam", sourceRepository: "org/m",
            sourceRevision: "rev", license: ModelLicenseMetadata(identifier: "mit"), runtime: .mlx, format: .mlx,
            architecture: "arch", artifactPath: "m.mlx",
            modelResources: [ModelResource(id: "r", name: "r", relativePath: "r")],
            tokenizerResources: [ModelResource(id: "t", name: "t", relativePath: "t")],
            checksum: String(repeating: "a", count: 64), modelSizeBytes: 5, parameterCount: 6,
            platforms: [.iOS], minimumOS: ArchonOSVersion(major: 27), contextLength: 7, precision: "fp16",
            quantization: "q4", kvCacheBytesPerToken: 8, estimatedMemoryBytes: 9,
            estimatedQualityScore: 0.5, estimatedTokensPerSecond: 10
        ))
        let experimental = manifest.withExperimental(true)
        #expect(experimental.isExperimental)
        #expect(experimental.schemaVersion == 0)
        #expect(experimental.withExperimental(false) == manifest)
        #expect(try JSONDecoder().decode(ArchonModelManifest.self, from: JSONEncoder().encode(experimental)) == experimental)

        // The stale schema is a validation error; the experimental flag a warning.
        let report = ModelManifestValidator.validate(experimental)
        #expect(report.errors.contains("Unsupported manifest schema version 0."))
        #expect(report.warnings.contains("This artifact is Experimental until runtime, output, and device validation have passed."))
        #expect(!report.isValid)
        #expect(ModelManifestValidationReport().isValid)
        #expect(ModelManifestValidationReport(errors: [], warnings: ["w"]).isValid)
        #expect(!ModelManifestValidationReport(errors: ["e"]).isValid)
    }

    @Test("Manifest validator reports each invalid scalar field")
    func manifestValidatorInvalidFields() {
        let invalid = ArchonModelManifest(
            modelID: "  ", modelName: "", runtime: .unknown, format: .gguf,
            artifactPath: "../escape", checksum: "abc", modelSizeBytes: -1, platforms: [],
            contextLength: 0, estimatedMemoryBytes: -1, estimatedQualityScore: 1.5,
            estimatedTokensPerSecond: -.infinity
        )
        let errors = ModelManifestValidator.validate(invalid).errors
        for expected in [
            "modelID must not be empty.",
            "modelName must not be empty.",
            "runtime must identify a concrete execution backend.",
            "gguf requires conversion before it can be packaged.",
            "platforms must contain at least one supported platform.",
            "contextLength must be greater than zero.",
            "modelSizeBytes must not be negative.",
            "estimatedMemoryBytes must not be negative.",
            "estimatedQualityScore must be a finite value between 0 and 1.",
            "estimatedTokensPerSecond must be a finite non-negative value.",
            "checksum must be a 64-character SHA-256 hex digest.",
            "artifactPath must be a single safe relative path component."
        ] {
            #expect(errors.contains(expected), "missing: \(expected)")
        }
        let mismatched = ArchonModelManifest(modelID: "m", modelName: "M", runtime: .coreAI, format: .mlx)
        #expect(ModelManifestValidator.validate(mismatched).errors == ["The mlx artifact must declare the mlx runtime."])
        let valid = ArchonModelManifest(modelID: "m", modelName: "M", runtime: .mlx, format: .mlx)
        #expect(ModelManifestValidator.validate(valid) == ModelManifestValidationReport())

        let missing = ModelManifestValidator.validate(valid, artifactAt: URL(fileURLWithPath: "/nonexistent/archon-verify"))
        #expect(missing.errors == ["Artifact does not exist at /nonexistent/archon-verify."])
    }

    // MARK: Model library

    @Test("Library storage accounting, temporary cleanup and MLX-only views")
    func libraryStorageAndCleanup() async throws {
        let root = temporaryRoot("library")
        defer { try? FileManager.default.removeItem(at: root) }
        let libraryRoot = root.appendingPathComponent("library", isDirectory: true)
        let manager = ModelLoadManager(adapter: RecordingRuntimeAdapter())
        let library = ModelLibrary(rootURL: libraryRoot, loadManager: manager)
        #expect(await library.rootURL == libraryRoot)
        #expect(await library.loadManager === manager)

        // An empty library creates its root and reports zero usage.
        #expect(try await library.installedModels().isEmpty)
        #expect(FileManager.default.fileExists(atPath: libraryRoot.path))
        #expect(try await library.diskUsageBytes() == 0)
        #expect(try await library.mlxDiskUsageBytes() == 0)
        #expect(try await library.storageBreakdown() == ModelStorageBreakdown(perModelBytes: [], stagingBytes: 0, tempBytes: 0))
        #expect(try await library.contains(modelID: "missing") == false)
        #expect(try await library.installedModel(id: "missing") == nil)
        try await library.prepareForReplacement(modelID: "missing")

        let mlxArtifact = root.appendingPathComponent("sample.mlx", isDirectory: true)
        try writeMLXFixture(at: mlxArtifact)
        let inspection = try await library.inspectArtifact(at: mlxArtifact)
        #expect(inspection.format == .mlx)
        #expect(inspection.runtime == .mlx)
        let mlx = try await library.importArtifact(at: mlxArtifact)
        let coreArtifact = root.appendingPathComponent("sample.coreai", isDirectory: true)
        try FileManager.default.createDirectory(at: coreArtifact, withIntermediateDirectories: true)
        try Data("core-ai-fixture".utf8).write(to: coreArtifact.appendingPathComponent("weights.bin"))
        let core = try await library.importArtifact(at: coreArtifact)

        #expect(try await library.contains(modelID: mlx.id))
        #expect(try await library.installedModel(id: core.id)?.manifest.runtime == .coreAI)
        #expect(Set(try await library.installedModels().map(\.id)) == [mlx.id, core.id])
        #expect(try await library.installedMLXModels().map(\.id) == [mlx.id])

        let total = try await library.diskUsageBytes()
        let mlxOnly = try await library.mlxDiskUsageBytes()
        #expect(mlxOnly >= Int64("mlx-fixture".utf8.count))
        #expect(total > mlxOnly)

        // Temporary entries are accounted separately and are the only things cleaned.
        let staging = libraryRoot.appendingPathComponent(".staging/partial", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data(count: 100).write(to: staging.appendingPathComponent("blob"))
        let backup = libraryRoot.appendingPathComponent(".backup-old", isDirectory: true)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        try Data(count: 40).write(to: backup.appendingPathComponent("blob"))
        let install = libraryRoot.appendingPathComponent(".install-new", isDirectory: true)
        try FileManager.default.createDirectory(at: install, withIntermediateDirectories: true)

        let breakdown = try await library.storageBreakdown()
        #expect(breakdown.perModelBytes.map(\.id) == [mlx.id, core.id].sorted())
        #expect(breakdown.installedBytes == total)
        #expect(breakdown.stagingBytes >= 100)
        #expect(breakdown.tempBytes >= breakdown.stagingBytes + 40)
        #expect(breakdown.totalBytes == breakdown.installedBytes + breakdown.tempBytes)
        // Temporary directories are never reported as installed models.
        #expect(try await library.installedModels().count == 2)

        try await library.clearTemporaryStorage()
        for url in [libraryRoot.appendingPathComponent(".staging"), backup, install] {
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
        let cleaned = try await library.storageBreakdown()
        #expect(cleaned.tempBytes == 0)
        #expect(cleaned.stagingBytes == 0)
        #expect(cleaned.installedBytes == total)
        #expect(try await library.installedModels().count == 2)
    }

    @Test("Deleting or replacing an installed model unloads it from the load manager first")
    func libraryUnloadsBeforeMutation() async throws {
        let root = temporaryRoot("unload")
        defer { try? FileManager.default.removeItem(at: root) }
        let adapter = RecordingRuntimeAdapter()
        let manager = ModelLoadManager(adapter: adapter)
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"), loadManager: manager)
        let artifact = root.appendingPathComponent("sample.mlx", isDirectory: true)
        try writeMLXFixture(at: artifact)
        let installed = try await library.importArtifact(at: artifact)

        try await library.prepareForReplacement(modelID: installed.id)
        #expect(await adapter.unloads == [installed.id])
        #expect(await manager.state(for: installed.id) == .unloaded)
        #expect(try await library.contains(modelID: installed.id))

        try await library.delete(modelID: installed.id)
        #expect(await adapter.unloads == [installed.id, installed.id])
        #expect(try await library.contains(modelID: installed.id) == false)
        #expect(!FileManager.default.fileExists(atPath: installed.directoryURL.path))
    }

    @Test("Default library root is the ArchonKit/Models application-support directory")
    func defaultLibraryRoot() async {
        // Contract only: no filesystem access is performed against the user's
        // real library by this test.
        let library = ModelLibrary.makeDefault()
        let rootURL = await library.rootURL
        #expect(rootURL.lastPathComponent == "Models")
        #expect(rootURL.deletingLastPathComponent().lastPathComponent == "ArchonKit")
        #expect(await ModelLibrary().rootURL == rootURL)
    }

    @Test("Intent registry instances are isolated from the shared registry")
    func registryIsolation() async {
        let registry = ModelLibraryIntentRegistry()
        let library = ModelLibrary(rootURL: temporaryRoot("registry"))
        await registry.register(library)
        #expect(await registry.current() === library)
        let replacement = ModelLibrary(rootURL: temporaryRoot("registry"))
        await registry.register(replacement)
        #expect(await registry.current() === replacement)
        await registry.unregister()
        await registry.unregister()
        #expect(await registry.current() == nil)
    }
}
