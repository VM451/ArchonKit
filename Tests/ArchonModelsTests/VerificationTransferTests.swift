import Foundation
import Testing
@testable import ArchonModels

private func transferRoot() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("archon-verify-transfer-\(UUID().uuidString)", isDirectory: true)
}

private func transferCoordinator(
    store: any ModelBackgroundDownloadStore = InMemoryModelBackgroundDownloadStore(),
    root: URL? = nil
) -> ModelBackgroundTransferCoordinator {
    ModelBackgroundTransferCoordinator(
        sessionIdentifier: "com.archon.tests.verify.\(UUID().uuidString)",
        store: store,
        destinationRootURL: root
    )
}

private let transferURL = URL(string: "https://models.example.test/model.bin")!

@Suite("Verification: background transfer and token store")
struct VerificationTransferTests {
    @Test("Background transfer value types store fields, clamp bookkeeping and round-trip")
    func backgroundValueTypes() throws {
        let destination = URL(fileURLWithPath: "/tmp/archon-verify/model.part")
        let minimal = ModelBackgroundDownloadRequest(identifier: "id", url: transferURL, destinationURL: destination)
        #expect(minimal.identifier == "id")
        #expect(minimal.url == transferURL)
        #expect(minimal.destinationURL == destination)
        #expect(minimal.headers.isEmpty)
        let request = ModelBackgroundDownloadRequest(
            identifier: "id", url: transferURL, destinationURL: destination, headers: ["Authorization": "Bearer t"]
        )
        #expect(request.headers == ["Authorization": "Bearer t"])
        #expect(request != minimal)
        #expect(try JSONDecoder().decode(ModelBackgroundDownloadRequest.self, from: JSONEncoder().encode(request)) == request)

        let defaults = ModelBackgroundDownloadRecord(request: request)
        #expect(defaults.request == request)
        #expect(defaults.taskIdentifier == nil)
        #expect(defaults.resumeData == nil)
        #expect(defaults.status == .queued)
        #expect(defaults.bytesDownloaded == 0)
        #expect(defaults.totalBytes == nil)
        #expect(defaults.lastError == nil)
        #expect(defaults.attempt == 1)
        #expect(defaults.resumedFromBytes == nil)
        #expect(defaults.deltaReusedBytes == nil)

        let clamped = ModelBackgroundDownloadRecord(request: request, attempt: -3, resumedFromBytes: -1, deltaReusedBytes: -1)
        #expect(clamped.attempt == 1)
        #expect(clamped.resumedFromBytes == nil)
        #expect(clamped.deltaReusedBytes == nil)

        let full = ModelBackgroundDownloadRecord(
            request: request, taskIdentifier: 7, resumeData: Data([1, 2, 3]), status: .paused,
            bytesDownloaded: 10, totalBytes: 20, lastError: "boom", attempt: 4,
            resumedFromBytes: 0, deltaReusedBytes: 5
        )
        #expect(full.taskIdentifier == 7)
        #expect(full.resumeData == Data([1, 2, 3]))
        #expect(full.status == .paused)
        #expect(full.bytesDownloaded == 10)
        #expect(full.totalBytes == 20)
        #expect(full.lastError == "boom")
        #expect(full.attempt == 4)
        #expect(full.resumedFromBytes == 0)
        #expect(full.deltaReusedBytes == 5)
        #expect(try JSONDecoder().decode(ModelBackgroundDownloadRecord.self, from: JSONEncoder().encode(full)) == full)

        #expect(ModelBackgroundTransferStatus.allCases.map(\.rawValue) ==
            ["queued", "downloading", "paused", "ready", "failed", "cancelled"])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ModelBackgroundDownloadRecord.self, from: Data(#"{"status":"queued"}"#.utf8))
        }
    }

    @Test("Background transfer states, events and errors expose exact payloads")
    func backgroundStatesAndErrors() {
        let ready = URL(fileURLWithPath: "/tmp/archon-verify/ready")
        #expect(ModelBackgroundTransferState.downloading(bytesDownloaded: 1, totalBytes: 2)
            == .downloading(bytesDownloaded: 1, totalBytes: 2))
        #expect(ModelBackgroundTransferState.downloading(bytesDownloaded: 1, totalBytes: 2)
            != .downloading(bytesDownloaded: 1, totalBytes: nil))
        #expect(ModelBackgroundTransferState.ready(ready) == .ready(ready))
        #expect(ModelBackgroundTransferState.failed("a") != .failed("b"))
        #expect(ModelBackgroundTransferState.queued != .paused)
        #expect(ModelBackgroundTransferState.cancelled != .queued)

        let event = ModelBackgroundTransferEvent(identifier: "id", state: .ready(ready))
        #expect(event.identifier == "id")
        #expect(event.state == .ready(ready))

        let descriptions: [(ModelBackgroundTransferError, String)] = [
            (.invalidRequest("why"), "Invalid background download request: why"),
            (.alreadyActive("id"), "A background download is already active: id"),
            (.noRecord("id"), "No background download record exists: id"),
            (.notActive("id"), "No active background download exists: id"),
            (.persistence("disk"), "Unable to persist background download state: disk")
        ]
        for (error, description) in descriptions {
            #expect(error.errorDescription == description)
            #expect(error.localizedDescription == description)
        }
        #expect(ModelBackgroundTransferError.noRecord("a") != .noRecord("b"))
        #expect(ModelBackgroundTransferError.noRecord("a") != .notActive("a"))
    }

    @Test("Coordinator validation reports the exact reason for each rejected request")
    func coordinatorValidationReasons() async throws {
        let root = transferRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let inside = root.appendingPathComponent("model.part")

        // No root bound: nothing can be a safe destination.
        let unbound = transferCoordinator()
        await #expect(throws: ModelBackgroundTransferError.invalidRequest("destinationURL must be inside the bound model root")) {
            _ = try await unbound.start(ModelBackgroundDownloadRequest(identifier: "id", url: transferURL, destinationURL: inside))
        }
        await #expect(throws: ModelBackgroundTransferError.invalidRequest("destination root must be bound before reconnect")) {
            _ = try await unbound.reconnect()
        }

        let coordinator = transferCoordinator(root: root)
        await #expect(throws: ModelBackgroundTransferError.invalidRequest("identifier is empty")) {
            _ = try await coordinator.start(ModelBackgroundDownloadRequest(identifier: " \n", url: transferURL, destinationURL: inside))
        }
        for badURL in ["http://models.example.test/model.bin", "file:///tmp/model.bin", "ftp://models.example.test/m"] {
            await #expect(throws: ModelBackgroundTransferError.invalidRequest("url must be an HTTPS model endpoint")) {
                _ = try await coordinator.start(ModelBackgroundDownloadRequest(
                    identifier: "id", url: URL(string: badURL)!, destinationURL: inside
                ))
            }
        }
        await #expect(throws: ModelBackgroundTransferError.invalidRequest("destinationURL must be a file URL")) {
            _ = try await coordinator.start(ModelBackgroundDownloadRequest(
                identifier: "id", url: transferURL, destinationURL: URL(string: "https://models.example.test/x")!
            ))
        }
        let escapes = [
            root.appendingPathComponent("../outside.part"),
            root,
            URL(fileURLWithPath: root.path + "-sibling/model.part")
        ]
        for destination in escapes {
            await #expect(throws: ModelBackgroundTransferError.invalidRequest("destinationURL must be inside the bound model root")) {
                _ = try await coordinator.start(ModelBackgroundDownloadRequest(identifier: "id", url: transferURL, destinationURL: destination))
            }
        }
        // Rejected requests never create records or active tasks.
        #expect(try await coordinator.record(for: "id") == nil)
        #expect(await coordinator.isActive(identifier: "id") == false)
    }

    @Test("Destination root binding is idempotent, immutable, and file-only")
    func destinationRootBinding() async throws {
        let root = transferRoot()
        let other = transferRoot()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: other)
        }
        let coordinator = transferCoordinator()
        await #expect(throws: ModelBackgroundTransferError.invalidRequest("destination root must be a file URL")) {
            try await coordinator.bindDestinationRoot(URL(string: "https://example.test/root")!)
        }
        try await coordinator.bindDestinationRoot(root)
        #expect(FileManager.default.fileExists(atPath: root.path))
        try await coordinator.bindDestinationRoot(root)
        await #expect(throws: ModelBackgroundTransferError.invalidRequest("destination root cannot change after binding")) {
            try await coordinator.bindDestinationRoot(other)
        }
        // With a bound root and no session tasks, reconnect returns the (empty) store.
        #expect(try await coordinator.reconnect().isEmpty)
    }

    @Test("Coordinator state errors: missing records, active records, and identifier mismatch")
    func coordinatorStateErrors() async throws {
        let root = transferRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = InMemoryModelBackgroundDownloadStore()
        let coordinator = transferCoordinator(store: store, root: root)
        let request = ModelBackgroundDownloadRequest(
            identifier: "id", url: transferURL, destinationURL: root.appendingPathComponent("model.part")
        )

        await #expect(throws: ModelBackgroundTransferError.noRecord("missing")) {
            _ = try await coordinator.resume(identifier: "missing")
        }
        await #expect(throws: ModelBackgroundTransferError.noRecord("missing")) {
            _ = try await coordinator.events(for: "missing")
        }
        await #expect(throws: ModelBackgroundTransferError.noRecord("missing")) {
            try await coordinator.cancel(identifier: "missing")
        }
        await #expect(throws: ModelBackgroundTransferError.notActive("missing")) {
            try await coordinator.pause(identifier: "missing")
        }

        // A persisted queued/downloading record blocks a duplicate start and a resume.
        for status in [ModelBackgroundTransferStatus.queued, .downloading] {
            try await store.save(ModelBackgroundDownloadRecord(request: request, status: status))
            await #expect(throws: ModelBackgroundTransferError.alreadyActive("id")) {
                _ = try await coordinator.start(request)
            }
            await #expect(throws: ModelBackgroundTransferError.alreadyActive("id")) {
                _ = try await coordinator.resume(identifier: "id")
            }
        }
        try await store.save(ModelBackgroundDownloadRecord(request: request, status: .ready))
        await #expect(throws: ModelBackgroundTransferError.alreadyActive("id")) {
            _ = try await coordinator.resume(identifier: "id")
        }

        try await store.save(ModelBackgroundDownloadRecord(request: request, status: .paused))
        await #expect(throws: ModelBackgroundTransferError.invalidRequest(
            "replacement request identifier must match the stored identifier"
        )) {
            _ = try await coordinator.resume(identifier: "id", request: ModelBackgroundDownloadRequest(
                identifier: "other", url: transferURL, destinationURL: request.destinationURL
            ))
        }
        #expect(try await coordinator.record(for: "id")?.status == .paused)
        #expect(await coordinator.isActive(identifier: "id") == false)

        // A stored record whose destination escapes the bound root cannot be observed.
        let outside = ModelBackgroundDownloadRequest(
            identifier: "outside", url: transferURL, destinationURL: URL(fileURLWithPath: "/tmp/archon-verify-outside.part")
        )
        try await store.save(ModelBackgroundDownloadRecord(request: outside, status: .paused))
        await #expect(throws: ModelBackgroundTransferError.invalidRequest("stored destination is outside the bound model root")) {
            _ = try await coordinator.events(for: "outside")
        }
    }

    @Test("In-memory and file stores replace, remove, and list records")
    func storeSemantics() async throws {
        let root = transferRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("nested/records.json")
        let fileStore = FileModelBackgroundDownloadStore(fileURL: fileURL)
        #expect(await fileStore.fileURL == fileURL)
        let stores: [any ModelBackgroundDownloadStore] = [InMemoryModelBackgroundDownloadStore(), fileStore]
        for store in stores {
            #expect(try await store.allRecords().isEmpty)
            #expect(try await store.record(for: "a") == nil)
            try await store.remove(identifier: "a")

            let a = ModelBackgroundDownloadRequest(identifier: "a", url: transferURL, destinationURL: root.appendingPathComponent("a"))
            let b = ModelBackgroundDownloadRequest(identifier: "b", url: transferURL, destinationURL: root.appendingPathComponent("b"))
            try await store.save(ModelBackgroundDownloadRecord(request: a))
            try await store.save(ModelBackgroundDownloadRecord(request: b, status: .failed, lastError: "x"))
            try await store.save(ModelBackgroundDownloadRecord(request: a, resumeData: Data([9, 9]), status: .paused, bytesDownloaded: 5))
            #expect(Set(try await store.allRecords().map(\.request.identifier)) == ["a", "b"])
            let stored = try #require(try await store.record(for: "a"))
            #expect(stored.status == .paused)
            #expect(stored.bytesDownloaded == 5)
            #expect(stored.resumeData == Data([9, 9]))
            #expect(try await store.record(for: "b")?.lastError == "x")

            try await store.remove(identifier: "a")
            #expect(try await store.record(for: "a") == nil)
            #expect(try await store.allRecords().map(\.request.identifier) == ["b"])
        }
        // The file store never writes resume data in the clear. It is
        // AES-GCM sealed with a Keychain-held key; without Keychain access the
        // documented fallback is to drop it (the transfer restarts fresh).
        let reopened = FileModelBackgroundDownloadStore(fileURL: fileURL)
        let secret = Data("resume-secret-payload".utf8)
        let request = ModelBackgroundDownloadRequest(
            identifier: "s", url: transferURL, destinationURL: root.appendingPathComponent("s"),
            headers: ["Authorization": "Bearer hf_secret", "X-Api-Key": "k", "Accept": "*/*"]
        )
        try await reopened.save(ModelBackgroundDownloadRecord(
            request: request, resumeData: secret, status: .paused, lastError: String(repeating: "e", count: 400)
        ))
        let onDisk = try Data(contentsOf: fileURL)
        #expect(onDisk.range(of: secret) == nil)
        #expect(onDisk.range(of: Data(secret.base64EncodedString().utf8)) == nil)
        #expect(onDisk.range(of: Data("hf_secret".utf8)) == nil)
        let restored = try #require(try await FileModelBackgroundDownloadStore(fileURL: fileURL).record(for: "s"))
        #expect(restored.request.headers == ["Accept": "*/*"])
        #expect(restored.lastError == String(repeating: "e", count: 300))
        #expect(restored.status == .paused)
        #expect(restored.resumeData == nil || restored.resumeData == secret)
        withKnownIssue("Keychain unavailable to this unhosted test bundle; resume data is dropped", isIntermittent: true) {
            #expect(restored.resumeData == secret)
        }

        // A corrupt store file is reported, not silently treated as empty.
        try Data("not json".utf8).write(to: fileURL)
        let corrupt = FileModelBackgroundDownloadStore(fileURL: fileURL)
        do {
            _ = try await corrupt.allRecords()
            Issue.record("corrupt store must throw")
        } catch let error as ModelBackgroundTransferError {
            guard case .persistence = error else {
                Issue.record("unexpected error: \(error)")
                return
            }
        }
    }

    @Test("Keychain token store round-trips or fails closed with invalidResponse")
    func keychainTokenStoreContract() async {
        #expect(KeychainModelTokenStore().accessGroup == nil)
        #expect(KeychainModelTokenStore(accessGroup: "group.test").accessGroup == "group.test")

        let store: any ModelTokenStore = KeychainModelTokenStore()
        let service = "com.archon.tests.verify.\(UUID().uuidString)"
        #expect(await store.token(for: service) == nil)
        do {
            try await store.setToken("hf_secret", for: service)
            #expect(await store.token(for: service) == "hf_secret")
            try await store.setToken("hf_rotated", for: service)
            #expect(await store.token(for: service) == "hf_rotated")
            try await store.setToken(nil, for: service)
            #expect(await store.token(for: service) == nil)
        } catch {
            // Keychain unavailable to this unhosted bundle (errSecMissingEntitlement).
            #expect(error as? ArchonModelsError == .invalidResponse)
            #expect(await store.token(for: service) == nil)
        }
        // Clearing an absent token never throws, with or without keychain access.
        await #expect(throws: Never.self) { try await store.setToken(nil, for: service) }
    }

    @Test("Hugging Face catalog configuration normalizes the organization filter")
    func huggingFaceConfiguration() throws {
        let defaults = HuggingFaceCatalog(tokenStore: nil)
        #expect(defaults.id == "huggingface")
        #expect(defaults.baseURL == URL(string: "https://huggingface.co"))
        #expect(defaults.tokenStore == nil)
        #expect(defaults.organization == nil)
        #expect(HuggingFaceCatalog().tokenStore is KeychainModelTokenStore)
        let base = try #require(URL(string: "https://hub.example.test"))
        #expect(HuggingFaceCatalog(baseURL: base, tokenStore: nil, organization: "  mlx-community \n").organization == "mlx-community")
        #expect(HuggingFaceCatalog(baseURL: base, tokenStore: nil, organization: "   ").organization == nil)
        #expect(HuggingFaceCatalog(baseURL: base, tokenStore: nil).baseURL == base)
        #expect(CoreAIModelZooCatalog.defaultIndexEndpoint.absoluteString
            == "https://raw.githubusercontent.com/john-rocky/coreai-model-zoo/main/models/index.json")
    }

    @Test("Download manager rejects operations on variants it has never seen")
    func downloadManagerUnknownVariant() async throws {
        let root = transferRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = ModelDownloadManager(tokenStore: nil)
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library"))
        let coordinator = transferCoordinator(root: root.appendingPathComponent("library"))
        let unknown = ArchonModelsError.invalidModelIdentifier("ghost")

        #expect(await manager.isDownloading(variantID: "ghost") == false)
        await manager.pause(variantID: "ghost")
        await manager.cancel(variantID: "ghost")
        #expect(await manager.isDownloading(variantID: "ghost") == false)

        await #expect(throws: unknown) { _ = try await manager.resume(variantID: "ghost", into: library) }
        await #expect(throws: unknown) { _ = try await manager.retry(variantID: "ghost", into: library) }
        await #expect(throws: unknown) { _ = try await manager.redownload(variantID: "ghost", into: library) }
        await #expect(throws: unknown) {
            _ = try await manager.resumeInBackground(variantID: "ghost", into: library, using: coordinator)
        }

        // Update candidates without a variant, or for a model that is not installed, are unavailable.
        let noVariant = ModelUpdateCandidate(
            id: "c", installedModelID: "ghost", sourceRepository: "org/repo", currentRevision: "a", availableRevision: "b"
        )
        await #expect(throws: ArchonModelsError.updateUnavailable("org/repo")) {
            _ = try await manager.update(noVariant, into: library)
        }
        let variant = ModelVariant(id: "v", name: "V", modelID: "org/repo", source: .huggingFace, format: .mlx, runtime: .mlx)
        let notInstalled = ModelUpdateCandidate(
            id: "c", installedModelID: "ghost", sourceRepository: "org/repo",
            currentRevision: "a", availableRevision: "b", variant: variant
        )
        #expect(notInstalled.variant == variant)
        await #expect(throws: ArchonModelsError.updateUnavailable("ghost")) {
            _ = try await manager.update(notInstalled, into: library)
        }
        #expect(try await library.installedModels().isEmpty)
    }

    @Test("Manifest withArtifactPath replaces only the artifact path")
    func manifestWithArtifactPath() {
        let manifest = ArchonModelManifest(
            modelID: "org/m", modelName: "M", family: "fam", runtime: .mlx, format: .mlx,
            artifactPath: "old.mlx", modelSizeBytes: 5, isExperimental: true
        )
        let moved = manifest.withArtifactPath("new.mlx")
        #expect(moved.artifactPath == "new.mlx")
        #expect(moved.withArtifactPath("old.mlx") == manifest)
        #expect(manifest.withArtifactPath(nil).artifactPath == nil)
        #expect(manifest.artifactPath == "old.mlx")
    }

    @Test("Prep recipe index publishes exactly the tuned families")
    func prepRecipeKnownFamilies() {
        #expect(ModelPrepRecipeIndex.knownFamilies == [
            "bert", "deepseek", "falcon", "gemma", "granite", "llama",
            "mistral", "parakeet", "phi", "qwen", "t5", "whisper"
        ])
    }

    @Test("Prep recipe validation errors name each structural defect")
    func prepRecipeValidationErrors() {
        let valid = ModelPrepRecipe(sourceFormats: [.gguf], targetRuntime: .mlx, steps: ["convert"], tooling: ["tool"])
        #expect(valid.validationErrors.isEmpty)
        #expect(valid.isValid)
        let invalid = ModelPrepRecipe(sourceFormats: [], targetRuntime: .remote, steps: [], tooling: ["tool"])
        #expect(invalid.validationErrors.contains("sourceFormats must contain at least one raw source format."))
        #expect(invalid.validationErrors.contains("targetRuntime must be mlx or coreAI."))
        #expect(invalid.validationErrors.count >= 3)
        let runnable = ModelPrepRecipe(sourceFormats: [.mlx], targetRuntime: .mlx, steps: ["s"], tooling: ["t"])
        #expect(runnable.validationErrors == ["mlx is directly runnable and must not appear in a preparation recipe."])
    }

    @Test("Remaining stored configuration and reserved enum cases keep their contract")
    func remainingStoredProperties() throws {
        let endpoint = try #require(URL(string: "https://catalog.example.test/models.json"))
        let remote = RemoteModelCatalog(id: "remote", endpoint: endpoint)
        #expect(remote.id == "remote")
        #expect(remote.endpoint == endpoint)

        let inspection = ModelArtifactInspection(format: .gguf, runtime: .unknown, modelName: "raw", modelSizeBytes: 12)
        #expect(inspection.modelSizeBytes == 12)
        #expect(ModelArtifactInspection(format: .gguf, runtime: .unknown, modelName: "raw").modelSizeBytes == nil)
        #expect(try JSONDecoder().decode(ModelArtifactInspection.self, from: JSONEncoder().encode(inspection)) == inspection)

        let manifest = ArchonModelManifest(
            modelID: "m", modelName: "M", runtime: .mlx, format: .mlx, modelSizeBytes: 34, platforms: [.iOS, .visionOS]
        )
        #expect(manifest.modelSizeBytes == 34)
        #expect(manifest.platforms == [.iOS, .visionOS])

        // Reserved cases that the SDK never produces itself but persists by raw value.
        #expect(ModelCompatibilityStatus.iOSCompatible.rawValue == "iOSCompatible")
        #expect(ModelCompatibilityStatus(rawValue: "iOSCompatible") == .iOSCompatible)
        #expect(ModelCompatibility(status: .iOSCompatible, fit: .goodFit).canLoad == false)
        #expect(ManagedModelState.installed.rawValue == "installed")
        #expect(ManagedModelState(rawValue: "installed") == .installed)
    }

    @Test("Hugging Face catalog keeps the injected HTTP client")
    func huggingFaceSession() {
        final class Client: ModelHTTPClient, @unchecked Sendable {
            func data(for request: URLRequest) async throws -> (Data, URLResponse) {
                throw ArchonModelsError.invalidResponse
            }
        }
        let client = Client()
        #expect(HuggingFaceCatalog(session: client, tokenStore: nil).session as? Client === client)
    }
}
