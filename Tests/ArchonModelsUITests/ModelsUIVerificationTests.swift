import Foundation
import SwiftUI
import Testing
import ArchonCore
import ArchonModels
@testable import ArchonModelsUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Fixtures

private func verificationDevice(memory: UInt64 = 16_000_000_000) -> ArchonDeviceCapabilities {
    ArchonDeviceCapabilities(
        platform: .macOS,
        osVersion: ArchonOSVersion(major: 27),
        physicalMemoryBytes: memory,
        availableMemoryBytes: memory * 3 / 4,
        processorCount: 8,
        deviceArchitecture: "arm64",
        supportsAppleFoundationModels: false,
        supportsCoreAI: true
    )
}

private func scratchRoot(_ label: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("archon-ui-verify-\(label)-\(UUID().uuidString)")
}

/// Writes a detected-MLX directory (quantized config + weights + tokenizer).
private func writeMLXArtifact(in root: URL, name: String = "example") throws -> URL {
    let artifact = root.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: artifact, withIntermediateDirectories: true)
    try Data(#"{"architectures":["ExampleForCausalLM"],"quantization":{"bits":4,"group_size":64}}"#.utf8)
        .write(to: artifact.appendingPathComponent("config.json"))
    try Data("weights".utf8).write(to: artifact.appendingPathComponent("model.safetensors"))
    try Data("tokenizer".utf8).write(to: artifact.appendingPathComponent("tokenizer.json"))
    return artifact
}

private func mlxVariant(id: String = "mlx-variant", modelID: String = "example/repo", sizeBytes: Int64 = 1_024, estimatedMemoryBytes: Int64 = 2_048) -> ModelVariant {
    ModelVariant(
        id: id,
        name: "model.mlx",
        modelID: modelID,
        source: .huggingFace,
        downloadURL: URL(string: "https://models.example.test/\(id).mlx"),
        format: .mlx,
        runtime: .mlx,
        sizeBytes: sizeBytes,
        estimatedMemoryBytes: estimatedMemoryBytes
    )
}

/// Installs an MLX artifact with source provenance so update checks can run.
private func installMLX(into library: ModelLibrary, root: URL, repository: String = "example/repo", revision: String = "r1") async throws -> InstalledModel {
    let artifact = try writeMLXArtifact(in: root)
    let inspection = try ModelArtifactInspector.inspect(at: artifact)
    let base = inspection.makeManifest(modelID: repository)
    let request = ModelDownloadRequest(
        variant: ModelVariant(
            id: "installed-variant",
            name: base.artifactPath ?? "example",
            modelID: repository,
            source: .huggingFace,
            format: .mlx,
            runtime: .mlx,
            resources: base.modelResources,
            tokenizerResources: base.tokenizerResources
        ),
        modelName: "Example MLX",
        sourceRepository: repository,
        sourceRevision: revision
    )
    return try await library.install(downloadedArtifactAt: artifact, request: request)
}

/// In-memory catalog: external I/O stand-in, never the system under test.
private struct StaticCatalog: ModelCatalogProvider {
    let id: String
    let models: [ModelDescriptor]
    func search(_ request: ModelSearchRequest) async throws -> [ModelDescriptor] { models }
}

private struct ThrowingCatalog: ModelCatalogProvider {
    let id = "throwing"
    let error: any Error & Sendable
    func search(_ request: ModelSearchRequest) async throws -> [ModelDescriptor] { throw error }
}

private struct DescribedError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

/// Byte transport that yields a prefix and then waits until cancelled.
private func stallingTransport(prefix: Int, total: Int) -> ModelByteStreamProvider {
    { request in
        let (stream, continuation) = AsyncThrowingStream<UInt8, Error>.makeStream()
        let task = Task {
            for _ in 0..<prefix { continuation.yield(0x41) }
            do {
                try await Task.sleep(for: .seconds(60))
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": String(total)])!
        return (stream, response)
    }
}

@MainActor
private func waitUntil(timeout: Duration = .seconds(10), _ condition: @MainActor () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

// MARK: - View model

@Suite("ModelLibraryViewModel Verification")
@MainActor
struct ModelLibraryViewModelVerificationTests {
    @Test("Initial published collections and errors are empty, including attempts and userVisibleError")
    func initialPublishedState() {
        let library = ModelLibrary(rootURL: scratchRoot("initial"))
        let viewModel = ModelLibraryViewModel(library: library, device: verificationDevice())
        #expect(viewModel.attempts.isEmpty)
        #expect(viewModel.userVisibleError == nil)
        #expect(viewModel.library === library)
    }

    @Test("Without a device override the view model reports the live device snapshot")
    func deviceFallsBackToCurrent() {
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("current")))
        let current = ArchonDeviceCapabilities.current
        #expect(viewModel.device.platform == current.platform)
        #expect(viewModel.device.physicalMemoryBytes == current.physicalMemoryBytes)
        #expect(viewModel.device.deviceArchitecture == current.deviceArchitecture)
    }

    @Test("A plain catalog is wrapped in the MLX-only boundary exactly once")
    func wrapsCatalogInMLXBoundary() {
        let plain = ModelLibraryViewModel(
            library: ModelLibrary(rootURL: scratchRoot("wrap")),
            catalog: StaticCatalog(id: "plain", models: []),
            device: verificationDevice()
        )
        #expect(plain.catalog is MLXModelCatalog)
        #expect(plain.catalog?.id == "mlx-only.plain")

        let already = MLXModelCatalog(provider: StaticCatalog(id: "plain", models: []))
        let wrapped = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("wrap2")), catalog: already, device: verificationDevice())
        #expect(wrapped.catalog?.id == "mlx-only.plain")
    }

    @Test("The supplied download manager instance is retained")
    func retainsDownloadManager() {
        let manager = ModelDownloadManager(tokenStore: nil)
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("mgr")), downloadManager: manager, device: verificationDevice())
        #expect(viewModel.downloadManager === manager)
    }

    @Test("Refresh lists installed MLX models and clears earlier errors")
    func refreshListsInstalledModels() async throws {
        let root = scratchRoot("refresh")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        let installed = try await installMLX(into: library, root: root)
        let viewModel = ModelLibraryViewModel(library: library, device: verificationDevice())

        await viewModel.refresh()
        #expect(viewModel.state == .loaded)
        #expect(viewModel.models.map(\.id) == [installed.id])
        #expect(viewModel.models.first?.manifest.runtime == .mlx)
        #expect(viewModel.lastError == nil)
        #expect(viewModel.userVisibleError == nil)
    }

    @Test("Refresh excludes non-MLX artifacts from the user-facing list")
    func refreshExcludesNonMLX() async throws {
        let root = scratchRoot("nonmlx")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let artifact = root.appendingPathComponent("model.aimodel")
        try Data("coreai".utf8).write(to: artifact)
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        _ = try await library.install(
            downloadedArtifactAt: artifact,
            request: ModelDownloadRequest(
                variant: ModelVariant(id: "c", name: "model.aimodel", modelID: "example/coreai", source: .directURL, format: .aimodel, runtime: .coreAI, sizeBytes: 6),
                modelName: "Core AI"
            )
        )
        #expect(try await library.installedModels().count == 1)
        let viewModel = ModelLibraryViewModel(library: library, device: verificationDevice())
        await viewModel.refresh()
        #expect(viewModel.state == .loaded)
        #expect(viewModel.models.isEmpty)
    }

    @Test("Refresh failure reports failed state with a path-free user-visible error")
    func refreshFailureIsRedacted() async throws {
        let root = scratchRoot("refreshfail")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fileRoot = root.appendingPathComponent("not-a-directory")
        try Data("x".utf8).write(to: fileRoot)
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: fileRoot), device: verificationDevice())

        await viewModel.refresh()
        guard case .failed(let detail) = viewModel.state else {
            Issue.record("Expected failed state, got \(viewModel.state)")
            return
        }
        #expect(detail == viewModel.lastError)
        let visible = try #require(viewModel.userVisibleError)
        #expect(!visible.isEmpty)
        #expect(!visible.contains(root.path))
        #expect(!visible.contains("/"))
    }

    @Test("Delete removes an installed model and refreshes to an empty list")
    func deleteInstalledModel() async throws {
        let root = scratchRoot("delete")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        let installed = try await installMLX(into: library, root: root)
        let viewModel = ModelLibraryViewModel(library: library, device: verificationDevice())
        await viewModel.refresh()
        #expect(viewModel.models.count == 1)

        await viewModel.delete(modelID: installed.id)
        #expect(viewModel.state == .loaded)
        #expect(viewModel.models.isEmpty)
        #expect(try await library.installedModels().isEmpty)
    }

    @Test("Delete failure surfaces failed state and a redacted message")
    func deleteFailure() async throws {
        let root = scratchRoot("deletefail")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fileRoot = root.appendingPathComponent("file-root")
        try Data("x".utf8).write(to: fileRoot)
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: fileRoot), device: verificationDevice())
        await viewModel.delete(modelID: "anything")
        if case .failed = viewModel.state {} else { Issue.record("Expected failed, got \(viewModel.state)") }
        #expect(viewModel.lastError != nil)
        #expect(viewModel.userVisibleError?.contains(root.path) == false)
    }

    @Test("Update check maps a newer catalog revision to a candidate keyed by installation")
    func updateCandidates() async throws {
        let root = scratchRoot("updates")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        let installed = try await installMLX(into: library, root: root, revision: "r1")
        let catalog = StaticCatalog(id: "static", models: [ModelDescriptor(
            id: "example/repo", name: "Example", publisher: "Example", source: .huggingFace,
            revision: "r2", variants: [mlxVariant()]
        )])
        let viewModel = ModelLibraryViewModel(library: library, catalog: catalog, device: verificationDevice())

        await viewModel.checkForUpdates()
        #expect(viewModel.state == .loaded)
        let candidate = try #require(viewModel.updates[installed.id])
        #expect(candidate.currentRevision == "r1")
        #expect(candidate.availableRevision == "r2")
        #expect(candidate.variant?.runtime == .mlx)
        #expect(viewModel.lastError == nil)
    }

    @Test("Update check with an identical revision yields no candidates")
    func updateSameRevision() async throws {
        let root = scratchRoot("updates-same")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        _ = try await installMLX(into: library, root: root, revision: "r1")
        let catalog = StaticCatalog(id: "static", models: [ModelDescriptor(
            id: "example/repo", name: "Example", publisher: "Example", source: .huggingFace,
            revision: "r1", variants: [mlxVariant()]
        )])
        let viewModel = ModelLibraryViewModel(library: library, catalog: catalog, device: verificationDevice())
        await viewModel.checkForUpdates()
        #expect(viewModel.updates.isEmpty)
        #expect(viewModel.state == .loaded)
    }

    @Test("Update check maps URLError and network-described failures to offline")
    func updateOffline() async throws {
        let root = scratchRoot("offline")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        _ = try await installMLX(into: library, root: root)

        let urlVM = ModelLibraryViewModel(library: library, catalog: ThrowingCatalog(error: URLError(.notConnectedToInternet)), device: verificationDevice())
        await urlVM.checkForUpdates()
        #expect(urlVM.state == .offline)
        #expect(urlVM.userVisibleError == "The model catalog is unreachable. Check the connection and try again.")
        #expect(urlVM.lastError != nil)

        let textVM = ModelLibraryViewModel(library: library, catalog: ThrowingCatalog(error: DescribedError(text: "Network path unavailable")), device: verificationDevice())
        await textVM.checkForUpdates()
        #expect(textVM.state == .offline)
    }

    @Test("Update check maps non-network failures to failed with the raw detail retained")
    func updateFailed() async throws {
        let root = scratchRoot("updatefail")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        _ = try await installMLX(into: library, root: root)
        let viewModel = ModelLibraryViewModel(
            library: library,
            catalog: ThrowingCatalog(error: DescribedError(text: "catalog rejected /private/secret/path")),
            device: verificationDevice()
        )
        await viewModel.checkForUpdates()
        #expect(viewModel.state == .failed("catalog rejected /private/secret/path"))
        #expect(viewModel.lastError == "catalog rejected /private/secret/path")
        #expect(viewModel.userVisibleError == "catalog rejected <path>")
    }

    @Test("Download rejects MLX runtime variants whose format is not MLX")
    func rejectsMismatchedFormat() async {
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("fmt")), device: verificationDevice())
        let variant = ModelVariant(id: "st", name: "model.safetensors", modelID: "example/st", source: .huggingFace,
                                   downloadURL: URL(string: "https://models.example.test/m.safetensors"), format: .safetensors, runtime: .mlx)
        await viewModel.download(ModelDownloadRequest(variant: variant, modelName: "ST"))
        let message = "Only MLX model variants can be downloaded through the user-facing model library."
        #expect(viewModel.state == .failed(message))
        #expect(viewModel.userVisibleError == message)
        #expect(viewModel.progress.isEmpty)
    }

    @Test("Download that exceeds the device budget fails before transfer without touching progress")
    func downloadOverBudget() async {
        let device = verificationDevice()
        let viewModel = ModelLibraryViewModel(
            library: ModelLibrary(rootURL: scratchRoot("budget")),
            downloadManager: ModelDownloadManager(tokenStore: nil, byteStreamProvider: { _ in
                Issue.record("Transfer must not start for an over-budget model.")
                throw URLError(.badURL)
            }),
            device: device
        )
        let budget = Int64(device.recommendedModelMemoryBytes)
        let variant = mlxVariant(id: "huge", sizeBytes: budget + 1, estimatedMemoryBytes: budget + 1)
        await viewModel.download(ModelDownloadRequest(variant: variant, modelName: "Huge"))
        if case .failed = viewModel.state {} else { Issue.record("Expected failed, got \(viewModel.state)") }
        #expect(viewModel.lastError != nil)
        #expect(viewModel.progress["huge"] == nil)
    }

    @Test("Download without any artifact URL fails with a non-offline error")
    func downloadWithoutURL() async {
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("nourl")), downloadManager: ModelDownloadManager(tokenStore: nil), device: verificationDevice())
        let variant = ModelVariant(id: "nourl", name: "model.mlx", modelID: "example/nourl", source: .huggingFace, format: .mlx, runtime: .mlx, sizeBytes: 10, estimatedMemoryBytes: 10)
        await viewModel.download(ModelDownloadRequest(variant: variant, modelName: "No URL"))
        if case .failed = viewModel.state {} else { Issue.record("Expected failed, got \(viewModel.state)") }
        #expect(viewModel.userVisibleError != nil)
    }

    @Test("Transport network failure records the attempt and ends offline with a safe message")
    func downloadTransportFailure() async {
        let manager = ModelDownloadManager(
            tokenStore: nil,
            policy: ModelDownloadPolicy(maxAttempts: 1, initialBackoff: 0),
            byteStreamProvider: { _ in throw URLError(.notConnectedToInternet) }
        )
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("transport")), downloadManager: manager, device: verificationDevice())
        await viewModel.download(ModelDownloadRequest(variant: mlxVariant(id: "net"), modelName: "Net"))
        #expect(viewModel.state == .offline)
        #expect(viewModel.userVisibleError == "The model catalog is unreachable. Check the connection and try again.")
        let attempt = viewModel.attempts["net"]
        #expect(attempt != nil)
        #expect(attempt?.lastError?.isEmpty == false)
    }

    @Test("User cancellation clears progress and attempts and is not reported as a failure")
    func downloadCancellation() async throws {
        let manager = ModelDownloadManager(
            tokenStore: nil,
            policy: ModelDownloadPolicy(maxAttempts: 1, initialBackoff: 0),
            // The manager publishes progress per 64 KiB chunk, so stall after one chunk.
            byteStreamProvider: stallingTransport(prefix: 64 * 1_024, total: 128 * 1_024)
        )
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("cancel")), downloadManager: manager, device: verificationDevice())
        let download = Task { await viewModel.download(ModelDownloadRequest(variant: mlxVariant(id: "cancel-me", sizeBytes: 128 * 1_024), modelName: "Cancel")) }

        let sawProgress = await waitUntil { viewModel.progress["cancel-me"] != nil }
        #expect(sawProgress)
        #expect(viewModel.progress["cancel-me"] == 0.5)
        await manager.cancel(variantID: "cancel-me")
        await download.value

        #expect(viewModel.progress["cancel-me"] == nil)
        #expect(viewModel.attempts["cancel-me"] == nil)
        #expect(viewModel.lastError == nil)
        #expect(viewModel.userVisibleError == nil)
        if case .failed(let message) = viewModel.state {
            Issue.record("User cancellation surfaced as failure: \(message)")
        }
    }

    @Test("Progress clamps NaN and infinities fail-closed and keys stay independent")
    func progressBoundaries() {
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("nan")), device: verificationDevice())
        viewModel.recordProgress(variantID: "a", value: .nan)
        #expect(viewModel.progress["a"] == 0)
        viewModel.recordProgress(variantID: "b", value: .infinity)
        #expect(viewModel.progress["b"] == 1)
        viewModel.recordProgress(variantID: "c", value: -.infinity)
        #expect(viewModel.progress["c"] == 0)
        viewModel.recordProgress(variantID: "d", value: 0)
        viewModel.recordProgress(variantID: "e", value: 1)
        #expect(viewModel.progress["d"] == 0)
        #expect(viewModel.progress["e"] == 1)
        viewModel.recordProgress(variantID: "a", value: 0.25)
        #expect(viewModel.progress["a"] == 0.25)
        #expect(viewModel.progress.count == 5)
    }

    @Test("Attempt recording overwrites per variant and empty errors are hidden")
    func attemptOverwrite() {
        let viewModel = ModelLibraryViewModel(library: ModelLibrary(rootURL: scratchRoot("attempt")), device: verificationDevice())
        viewModel.recordAttempt(variantID: "v", attempt: ModelDownloadAttempt(attempt: 1, maxAttempts: 3, lastError: "first /tmp/a"))
        viewModel.recordAttempt(variantID: "v", attempt: ModelDownloadAttempt(attempt: 2, maxAttempts: 3, lastError: "second"))
        #expect(viewModel.attempts["v"]?.attempt == 2)
        #expect(viewModel.attemptDisplayError(variantID: "v") == "second")
        viewModel.recordAttempt(variantID: "w", attempt: ModelDownloadAttempt(attempt: 1, maxAttempts: 1, lastError: ""))
        #expect(viewModel.attemptDisplayError(variantID: "w") == nil)
        #expect(viewModel.attempts.count == 2)
    }

    @Test("Concurrent refreshes on the main actor converge on a consistent loaded state")
    func concurrentRefresh() async throws {
        let root = scratchRoot("concurrent")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        _ = try await installMLX(into: library, root: root)
        let viewModel = ModelLibraryViewModel(library: library, device: verificationDevice())
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { await viewModel.refresh() } }
        }
        #expect(viewModel.state == .loaded)
        #expect(viewModel.models.count == 1)
    }
}

// MARK: - Redaction

@Suite("Redaction Verification")
@MainActor
struct RedactionVerificationTests {
    @Test("Every credential keyword is redacted case-insensitively")
    func credentialKeywords() {
        for keyword in ["token", "SECRET", "Password", "credential", "authorization", "api_key", "api-key", "API KEY", "cookie"] {
            let redacted = ModelLibraryViewModel.redactedText("failed \(keyword)=hunter2 here")
            #expect(!redacted.contains("hunter2"), "\(keyword) leaked: \(redacted)")
            #expect(redacted.contains("<redacted>"))
        }
    }

    @Test("Any URL scheme is replaced by an address placeholder")
    func schemes() {
        for raw in ["see HTTP://Host/x", "s3://bucket/key", "file:///Users/me/m", "git+ssh://host/repo"] {
            let redacted = ModelLibraryViewModel.redactedText(raw)
            #expect(redacted.contains("<address>"), "\(raw) -> \(redacted)")
            #expect(!redacted.contains("://"))
        }
    }

    @Test("Paths are replaced and quotes terminate the path match")
    func paths() {
        #expect(ModelLibraryViewModel.redactedText("open /var/mobile/x failed") == "open <path> failed")
        #expect(ModelLibraryViewModel.redactedText("file '/tmp/a b' missing") == "file '<path> b' missing")
    }

    @Test("Output is trimmed and bounded to 300 characters")
    func bounded() {
        let long = String(repeating: "a", count: 1_000)
        #expect(ModelLibraryViewModel.redactedText(long).count == 300)
        #expect(ModelLibraryViewModel.redactedText("  hello \n") == "hello")
        #expect(ModelLibraryViewModel.redactedText("") == "The model library operation failed.")
    }

    @Test("Text that becomes empty after trimming falls back to the generic message")
    func plainTextPassesThrough() {
        #expect(ModelLibraryViewModel.redactedText("Disk full") == "Disk full")
        #expect(ModelLibraryViewModel.redactedText("\n\t") == "The model library operation failed.")
    }

    @Test("Non-network errors use the redacted localized description")
    func nonNetworkMessage() {
        #expect(ModelLibraryViewModel.redactedMessage(for: DescribedError(text: "bad /a/b")) == "bad <path>")
        #expect(ModelLibraryViewModel.redactedMessage(for: DescribedError(text: "NETWORK lost")) == "The model catalog is unreachable. Check the connection and try again.")
        #expect(ModelLibraryViewModel.redactedMessage(for: URLError(.timedOut)) == "The model catalog is unreachable. Check the connection and try again.")
    }
}

// MARK: - Status text, IDs, state

@Suite("Presentation Contract Verification")
@MainActor
struct PresentationContractVerificationTests {
    @Test("Status text uses clamped attempt values from ModelDownloadAttempt")
    func statusTextBoundaries() {
        #expect(ModelBrowserView.statusText("Paused", attempt: ModelDownloadAttempt(attempt: 0, maxAttempts: 0)) == "Paused · try 1/1")
        #expect(ModelBrowserView.statusText("", attempt: ModelDownloadAttempt(attempt: 4, maxAttempts: 5)) == " · try 4/5")
        #expect(ModelBrowserView.statusText("Ready", attempt: nil) == "Ready")
    }

    @Test("Accessibility identifiers embed IDs verbatim and stay unique per surface")
    func identifierBoundaries() {
        #expect(ModelAccessibilityIDs.browserBenchmark(variantID: "") == "archon.models.browser.benchmark.")
        #expect(ModelAccessibilityIDs.storageRow(modelID: "org/model with space") == "archon.models.storage.row.org/model with space")
        let all: Set<String> = [
            ModelAccessibilityIDs.browserBenchmark(variantID: "x"),
            ModelAccessibilityIDs.detailBenchmark(variantID: "x"),
            ModelAccessibilityIDs.librarySize(modelID: "x"),
            ModelAccessibilityIDs.storageRow(modelID: "x"),
            ModelAccessibilityIDs.storageTemp,
            ModelAccessibilityIDs.storageStaging
        ]
        #expect(all.count == 6)
        #expect(all.allSatisfy { $0.hasPrefix("archon.models.") })
    }

    @Test("Presentation state cases are pairwise distinct")
    func stateDistinct() {
        let states: [ModelLibraryPresentationState] = [.idle, .loading, .loaded, .offline, .failed(""), .failed("x")]
        for (i, lhs) in states.enumerated() {
            for (j, rhs) in states.enumerated() {
                #expect((lhs == rhs) == (i == j))
            }
        }
    }

    @Test("Architecture-doc aliases resolve to ModelBrowserView")
    func aliases() {
        #expect(ModelDiscoveryView.self == ModelBrowserView.self)
        #expect(ModelDownloadView.self == ModelBrowserView.self)
    }
}

// MARK: - Rendering contracts (iOS Simulator)

#if canImport(UIKit)
@Suite("SwiftUI Render Contract Verification", .serialized)
@MainActor
struct RenderContractVerificationTests {
    /// Hosts the view in a real UIWindow (the production UIKit render path) and
    /// returns the laid-out root size. `ImageRenderer` cannot flatten
    /// UIKit-backed containers such as NavigationStack/List, so it is not used.
    private func renderSize<V: View>(_ view: V, width: CGFloat = 390, height: CGFloat = 400) -> CGSize? {
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = UIWindow(frame: frame)
        let controller = UIHostingController(rootView: view.frame(width: width, height: height))
        window.rootViewController = controller
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        guard controller.view.window === window else { return nil }
        let fitted = controller.sizeThatFits(in: frame.size)
        return fitted.width > 0 && fitted.height > 0 ? controller.view.bounds.size : nil
    }

    @Test("Bundled provider logos ship in the module resource bundle and decode")
    func bundledLogos() {
        for name in ["qwen_logo", "meta_logo", "google_logo", "mistral_logo"] {
            #expect(Bundle.module.url(forResource: name, withExtension: "png") != nil, "\(name) missing")
            let image = UIImage(named: name, in: .module, with: nil)
            #expect(image != nil, "\(name) did not decode")
            #expect((image?.size.width ?? 0) > 0)
        }
    }

    @Test("Device summary card renders for every platform")
    func deviceCardRenders() {
        for platform in ArchonPlatform.allCases {
            let device = ArchonDeviceCapabilities(platform: platform, osVersion: ArchonOSVersion(major: 27, minor: 1, patch: 2),
                                                  physicalMemoryBytes: 8_000_000_000, availableMemoryBytes: 6_000_000_000,
                                                  processorCount: 6, deviceArchitecture: "arm64",
                                                  supportsAppleFoundationModels: true, supportsCoreAI: true)
            let card = ModelDeviceSummaryCard(device: device)
            #expect(card.device == device)
            #expect(renderSize(card, height: 80) == CGSize(width: 390, height: 80))
        }
    }

    @Test("Logo view renders with provider fallbacks and rejects insecure URLs without crashing")
    func logoRenders() {
        let names = ["Qwen 3", "Meta Llama", "Google Gemma", "Mistral", "Apple", "Unknown"]
        for name in names {
            #expect(renderSize(ModelLogoView(logoURL: URL(string: "http://insecure.example.test/a.png"), name: name), width: 44, height: 44) == CGSize(width: 44, height: 44))
        }
        let descriptor = ModelDescriptor(id: "a/b", name: "B", publisher: "Qwen", source: .huggingFace)
        #expect(renderSize(ModelLogoView(model: descriptor, size: 64), width: 64, height: 64) == CGSize(width: 64, height: 64))
    }

    @Test("Row view renders every download phase and compatibility outcome")
    func rowRendersAllPhases() {
        let device = verificationDevice()
        let library = ModelLibrary(rootURL: scratchRoot("row"))
        let manager = ModelDownloadManager(tokenStore: nil)
        let model = ModelDescriptor(id: "example/repo", name: "  ", publisher: "Google DeepMind", source: .huggingFace,
                                    benchmarks: [ModelFamilyBenchmark(family: "x", quality: 0.8, tokensPerSecond: 30, measuredOn: "M4")],
                                    createdAt: Date().addingTimeInterval(-86_400))
        let variants = [mlxVariant(), mlxVariant(id: "huge", sizeBytes: Int64(device.recommendedModelMemoryBytes) * 4, estimatedMemoryBytes: Int64(device.recommendedModelMemoryBytes) * 4)]
        let phases: [DownloadPhase?] = [nil, .queued, .resolving, .downloading, .paused, .verifying, .installing, .ready, .updateAvailable, .failed, .cancelled]
        for variant in variants {
            let compatibility = ModelCompatibilityAnalyzer.analyze(variant: variant, device: device)
            for phase in phases {
                for installed in [false, true] {
                    let row = ModelBrowserRowView(
                        model: model, variant: variant, compatibility: compatibility, device: device,
                        phase: phase, progress: 0.5, statusMessage: "Status", isInstalled: installed,
                        benchmark: model.benchmarks.first, library: library, downloadManager: manager,
                        onDownload: {}, onPause: {}, onResume: {}, onCancel: {}, onRetry: {}, onRedownload: {}, onDelete: {}
                    )
                    #expect(renderSize(NavigationStack { row }, height: 120) == CGSize(width: 390, height: 120))
                }
            }
        }
    }

    @Test("Public screens construct and render their initial state")
    func screensRender() {
        let library = ModelLibrary(rootURL: scratchRoot("screens"))
        let manager = ModelDownloadManager(tokenStore: nil)
        let device = verificationDevice()
        let catalog = StaticCatalog(id: "static", models: [])
        let descriptor = ModelDescriptor(
            id: "example/repo", name: "Example", publisher: "Example", family: "fam", parameterCount: 1_000,
            architecture: "arch", description: "desc", source: .huggingFace,
            sourceURL: URL(string: "https://models.example.test/repo"), revision: "r1",
            variants: [mlxVariant(), ModelVariant(id: "gguf", name: "m.gguf", modelID: "example/repo", source: .huggingFace, format: .gguf, runtime: .unknown)],
            benchmarks: [ModelFamilyBenchmark(family: "fam", quality: 0.5)], createdAt: Date(), downloads: 10
        )
        #expect(renderSize(NavigationStack { ModelLibraryView(library: library, catalog: catalog, downloadManager: manager, device: device) }) == CGSize(width: 390, height: 400))
        #expect(renderSize(NavigationStack { ModelBrowserView(title: "T", catalog: catalog, library: library, downloadManager: manager, device: device) }) == CGSize(width: 390, height: 400))
        #expect(renderSize(NavigationStack { ModelDetailView(model: descriptor, device: device, onSelectVariant: { _ in }, library: library, downloadManager: manager) }) == CGSize(width: 390, height: 400))
        #expect(renderSize(NavigationStack { ModelStorageView(library: library) }) == CGSize(width: 390, height: 400))
        let detail = ModelDetailView(model: descriptor, device: device, library: library, downloadManager: manager)
        #expect(detail.model == descriptor)
    }
}
#endif
