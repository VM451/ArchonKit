import Foundation
import Testing
@testable import ArchonModels

/// Serialized: every test here mutates `ModelLibraryIntentRegistry.shared`.
@Suite(.serialized)
struct ModelLibraryAppIntentsTests {
    @Test("Model library actions are published as discoverable App Shortcuts")
    func publishesAppShortcuts() {
        #expect(ArchonModelAppShortcuts.appShortcuts.count == 2)
    }

    @Test("Installed model App Entity resolves through the registered library")
    func resolvesInstalledModelEntity() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("archon-intent-test-\(UUID().uuidString)", isDirectory: true)
        let artifact = root.appendingPathComponent("sample.mlx", isDirectory: true)
        try fileManager.createDirectory(at: artifact, withIntermediateDirectories: true)
        try Data(#"{"model_type":"test","quantization":{"bits":4,"group_size":32}}"#.utf8)
            .write(to: artifact.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: artifact.appendingPathComponent("tokenizer.json"))
        try Data("mlx-fixture".utf8).write(to: artifact.appendingPathComponent("weights.safetensors"))

        let library = ModelLibrary(rootURL: root.appendingPathComponent("library", isDirectory: true))
        let installed = try await library.importArtifact(at: artifact)
        let legacyArtifact = root.appendingPathComponent("sample.coreai", isDirectory: true)
        try fileManager.createDirectory(at: legacyArtifact, withIntermediateDirectories: true)
        try Data("core-ai-fixture".utf8).write(to: legacyArtifact.appendingPathComponent("weights.bin"))
        let legacyInstalled = try await library.importArtifact(at: legacyArtifact)
        await ModelLibraryIntentRegistry.shared.register(library)
        defer {
            Task { await ModelLibraryIntentRegistry.shared.unregister() }
            try? fileManager.removeItem(at: root)
        }

        let query = InstalledModelEntityQuery()
        let suggestions = try await query.suggestedEntities()
        #expect(suggestions.count == 1)
        #expect(suggestions.first?.id == installed.id)
        #expect(suggestions.first?.displayName == installed.manifest.modelName)
        #expect(try await library.installedModels().count == 2)
        #expect(try await library.installedMLXModels().map(\.id) == [installed.id])

        let resolved = try await query.entities(for: [installed.id, legacyInstalled.id, "missing"])
        #expect(resolved.map(\.id) == [installed.id])

        _ = try await DeleteInstalledModelEntityIntent(model: try #require(suggestions.first)).perform()
        #expect(try await library.installedMLXModels().isEmpty)
        #expect(try await library.installedModels().map(\.id) == [legacyInstalled.id])
    }

    private func makeLibraryWithMLXAndCoreAI() async throws -> (root: URL, library: ModelLibrary, mlx: InstalledModel, core: InstalledModel) {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("archon-intent-verify-\(UUID().uuidString)", isDirectory: true)
        let artifact = root.appendingPathComponent("sample.mlx", isDirectory: true)
        try fileManager.createDirectory(at: artifact, withIntermediateDirectories: true)
        try Data(#"{"model_type":"test","quantization":{"bits":4,"group_size":32}}"#.utf8)
            .write(to: artifact.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: artifact.appendingPathComponent("tokenizer.json"))
        try Data("mlx-fixture".utf8).write(to: artifact.appendingPathComponent("weights.safetensors"))
        let coreArtifact = root.appendingPathComponent("sample.coreai", isDirectory: true)
        try fileManager.createDirectory(at: coreArtifact, withIntermediateDirectories: true)
        try Data("core-ai-fixture".utf8).write(to: coreArtifact.appendingPathComponent("weights.bin"))
        let library = ModelLibrary(rootURL: root.appendingPathComponent("library", isDirectory: true))
        let mlx = try await library.importArtifact(at: artifact)
        let core = try await library.importArtifact(at: coreArtifact)
        return (root, library, mlx, core)
    }

    private func expectIntentFailure(
        _ message: String,
        _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            Issue.record("expected failure: \(message)")
        } catch {
            #expect(error.localizedDescription == message)
        }
    }

    @Test("Every intent and the entity query fail closed when no library is registered")
    func intentsFailClosedWithoutRegistration() async {
        await ModelLibraryIntentRegistry.shared.unregister()
        let unregistered = "The host application has not registered its ArchonKit model library for App Intents."
        await expectIntentFailure(unregistered) { _ = try await ListInstalledModelsIntent().perform() }
        await expectIntentFailure(unregistered) { _ = try await ModelLibraryStorageIntent().perform() }
        await expectIntentFailure(unregistered) { _ = try await DeleteInstalledModelIntent(modelID: "x").perform() }
        await expectIntentFailure(unregistered) {
            _ = try await DeleteInstalledModelEntityIntent(model: InstalledModelEntity(id: "x")).perform()
        }
        await expectIntentFailure(unregistered) { _ = try await InstalledModelEntityQuery().suggestedEntities() }
        await expectIntentFailure(unregistered) { _ = try await InstalledModelEntityQuery().entities(for: ["x"]) }

        // Empty identifiers are rejected before the registry is consulted.
        let invalid = "A non-empty installed model identifier is required."
        await expectIntentFailure(invalid) { _ = try await DeleteInstalledModelIntent().perform() }
        await expectIntentFailure(invalid) { _ = try await DeleteInstalledModelIntent(modelID: " \n").perform() }
        await expectIntentFailure(invalid) { _ = try await DeleteInstalledModelEntityIntent().perform() }
    }

    @Test("List, storage and delete-by-ID intents expose only MLX models")
    func listStorageAndDeleteIntents() async throws {
        let fixture = try await makeLibraryWithMLXAndCoreAI()
        await ModelLibraryIntentRegistry.shared.register(fixture.library)
        do {
            let listed = try await ListInstalledModelsIntent().perform()
            #expect(listed.value == [fixture.mlx.manifest.modelName])

            let storage = try await ModelLibraryStorageIntent().perform()
            #expect(storage.value == String(try await fixture.library.mlxDiskUsageBytes()))
            #expect((Int64(storage.value ?? "") ?? 0) > 0)

            let notMLX = "Only MLX models are exposed through ArchonKit model-library actions."
            await expectIntentFailure(notMLX) {
                _ = try await DeleteInstalledModelIntent(modelID: fixture.core.id).perform()
            }
            await expectIntentFailure(notMLX) {
                _ = try await DeleteInstalledModelIntent(modelID: "missing").perform()
            }
            await expectIntentFailure(notMLX) {
                _ = try await DeleteInstalledModelEntityIntent(model: InstalledModelEntity(id: fixture.core.id)).perform()
            }
            #expect(try await fixture.library.installedModels().count == 2)

            // The identifier is trimmed before lookup and echoed back trimmed.
            let deleted = try await DeleteInstalledModelIntent(modelID: "  \(fixture.mlx.id)\n").perform()
            #expect(deleted.value == fixture.mlx.id)
            #expect(try await fixture.library.installedModels().map(\.id) == [fixture.core.id])
            let emptied = try await ListInstalledModelsIntent().perform()
            #expect(emptied.value == [])
            let emptyStorage = try await ModelLibraryStorageIntent().perform()
            #expect(emptyStorage.value == "0")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        await ModelLibraryIntentRegistry.shared.unregister()
        try? FileManager.default.removeItem(at: fixture.root)
    }

    @Test("Installed model entity stores its fields and applies defaults")
    func installedModelEntityFields() {
        let entity = InstalledModelEntity(id: "id", displayName: "Name", runtime: "mlx", format: "mlx")
        #expect(entity.id == "id")
        #expect(entity.displayName == "Name")
        #expect(entity.runtime == "mlx")
        #expect(entity.format == "mlx")
        let defaults = InstalledModelEntity(id: "only")
        #expect(defaults.displayName == "Installed MLX Model")
        #expect(defaults.runtime == "")
        #expect(defaults.format == "")
        #expect(DeleteInstalledModelIntent().modelID == "")
        #expect(DeleteInstalledModelIntent(modelID: "m").modelID == "m")
        #expect(DeleteInstalledModelEntityIntent().model.id == "")
        #expect(DeleteInstalledModelEntityIntent(model: entity).model.id == "id")
    }

    @Test("Intent and entity metadata shown in Shortcuts is stable")
    func intentMetadata() {
        #expect(ListInstalledModelsIntent.title.key == "List Installed MLX Models")
        #expect(DeleteInstalledModelEntityIntent.title.key == "Delete Selected MLX Model")
        #expect(ModelLibraryStorageIntent.title.key == "Check MLX Model Storage")
        #expect(DeleteInstalledModelIntent.title.key == "Delete Installed MLX Model")
        #expect(InstalledModelEntity.typeDisplayRepresentation.name.key == "Installed MLX Model")
        #expect(type(of: InstalledModelEntity.defaultQuery) == InstalledModelEntityQuery.self)

        let full = InstalledModelEntity(id: "id", displayName: "Name", runtime: "mlx", format: "gguf").displayRepresentation
        #expect(String(localized: full.title) == "Name")
        #expect(full.subtitle.map { String(localized: $0) } == "mlx · gguf")
        let partial = InstalledModelEntity(id: "id", displayName: "Name", runtime: "", format: "mlx").displayRepresentation
        #expect(partial.subtitle.map { String(localized: $0) } == "mlx")
        #expect(InstalledModelEntity(id: "id").displayRepresentation.subtitle == nil)
    }
}
