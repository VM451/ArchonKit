import Foundation
import Testing
import ArchonCore
@testable import ArchonModels

/// Test double for an external catalog service. It deliberately ignores the
/// runtime/format filters (as a remote index may) and honors offset/limit.
private struct UnfilteredPagingCatalog: PaginatedModelCatalogProvider {
    let id = "unfiltered"
    let models: [ModelDescriptor]

    func search(_ request: ModelSearchRequest) async throws -> [ModelDescriptor] {
        try await searchPage(request).models
    }

    func searchPage(_ request: ModelSearchRequest) async throws -> ModelCatalogPage {
        let page = Array(models.dropFirst(request.offset).prefix(request.limit))
        return ModelCatalogPage(models: page, hasMore: request.offset + page.count < models.count)
    }
}

/// Non-paginated external catalog double: only implements `search`.
private struct PlainCatalog: ModelCatalogProvider {
    let id: String
    let models: [ModelDescriptor]

    func search(_ request: ModelSearchRequest) async throws -> [ModelDescriptor] {
        Array(models.dropFirst(request.offset).prefix(request.limit))
    }
}

private func verificationVariant(
    _ modelID: String,
    source: ArchonModelSource = .huggingFace,
    format: ArchonModelFormat = .mlx,
    runtime: ArchonModelRuntime = .mlx
) -> ModelVariant {
    ModelVariant(
        id: "\(modelID)#\(format.rawValue)",
        name: "variant",
        modelID: modelID,
        source: source,
        format: format,
        runtime: runtime,
        sizeBytes: 1_000,
        estimatedMemoryBytes: 1_000
    )
}

private func verificationDescriptor(
    _ id: String,
    source: ArchonModelSource = .huggingFace,
    publisher: String = "apple",
    format: ArchonModelFormat = .mlx,
    runtime: ArchonModelRuntime = .mlx
) -> ModelDescriptor {
    ModelDescriptor(
        id: id,
        name: id,
        publisher: publisher,
        source: source,
        variants: [verificationVariant(id, source: source, format: format, runtime: runtime)]
    )
}

/// Drains a paginated catalog by following `nextContinuationToken`.
private func drain(
    _ catalog: any PaginatedModelCatalogProvider,
    limit: Int,
    maxPages: Int = 20
) async throws -> [[String]] {
    var pages: [[String]] = []
    var token: String?
    for _ in 0..<maxPages {
        let page = try await catalog.searchPage(
            ModelSearchRequest(query: "", continuationToken: token, limit: limit)
        )
        pages.append(page.models.map(\.id))
        #expect(page.models.count <= limit)
        guard page.hasMore else {
            #expect(page.nextContinuationToken == nil)
            return pages
        }
        token = page.nextContinuationToken
    }
    Issue.record("catalog did not terminate within \(maxPages) pages")
    return pages
}

@Suite("Verification: catalogs")
struct VerificationCatalogTests {
    // MARK: MLXModelCatalog

    @Test("MLX catalog pagination returns every MLX entry exactly once when provider pages mix runtimes")
    func mlxCatalogDoesNotDropResultsAcrossPages() async throws {
        let provider = UnfilteredPagingCatalog(models: [
            verificationDescriptor("org/a"),
            verificationDescriptor("org/b", format: .gguf, runtime: .unknown),
            verificationDescriptor("org/c"),
            verificationDescriptor("org/d"),
            verificationDescriptor("org/e")
        ])
        let catalog = MLXModelCatalog(provider: provider)
        #expect(catalog.id == "mlx-only.unfiltered")

        let pages = try await drain(catalog, limit: 2)
        #expect(pages.flatMap { $0 } == ["org/a", "org/c", "org/d", "org/e"])
    }

    @Test("MLX catalog rejects non-MLX runtime/format filters and malformed continuation tokens")
    func mlxCatalogBoundaries() async throws {
        let catalog = MLXModelCatalog(provider: StaticModelCatalog(models: [verificationDescriptor("org/a")]))
        let coreAI = try await catalog.searchPage(ModelSearchRequest(query: "", runtime: .coreAI))
        #expect(coreAI == ModelCatalogPage(models: [], hasMore: false))
        let gguf = try await catalog.search(ModelSearchRequest(query: "", format: .gguf))
        #expect(gguf.isEmpty)

        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: "not base64 !!"))
        }
        // A syntactically valid token carrying a negative offset must be
        // rejected, not forwarded to the wrapped provider.
        let negative = Data(#"{"offset":-1}"#.utf8).base64EncodedString()
        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: negative))
        }
    }

    @Test("MLX catalog over a non-paginated provider filters variants and honors includeVariants")
    func mlxCatalogOverPlainProvider() async throws {
        let mixed = ModelDescriptor(
            id: "org/mixed",
            name: "Mixed",
            publisher: "org",
            source: .huggingFace,
            variants: [
                verificationVariant("org/mixed"),
                verificationVariant("org/mixed", format: .aimodel, runtime: .coreAI)
            ]
        )
        let catalog = MLXModelCatalog(provider: PlainCatalog(id: "plain", models: [
            mixed,
            verificationDescriptor("org/core", format: .aimodel, runtime: .coreAI)
        ]))
        let models = try await catalog.search(ModelSearchRequest(query: ""))
        #expect(models.map(\.id) == ["org/mixed"])
        #expect(models.first?.variants.map(\.format) == [.mlx])

        let stripped = try await catalog.searchPage(ModelSearchRequest(query: "", includeVariants: false))
        #expect(stripped.models.map(\.id) == ["org/mixed"])
        #expect(stripped.models.first?.variants.isEmpty == true)
        #expect(stripped.hasMore == false)
    }

    // MARK: OfficialModelCatalog

    @Test("Official catalog pagination returns every official entry exactly once past community entries")
    func officialCatalogDoesNotDropResultsAcrossPages() async throws {
        let provider = StaticModelCatalog(models: [
            verificationDescriptor("apple/a"),
            verificationDescriptor("community/b"),
            verificationDescriptor("apple/c"),
            verificationDescriptor("apple/d"),
            verificationDescriptor("apple/e")
        ])
        let catalog = OfficialModelCatalog(provider: provider)
        #expect(catalog.id == "official.mlx-only.static")
        #expect(catalog.policy == OfficialModelCatalogPolicy())

        let pages = try await drain(catalog, limit: 2)
        #expect(pages.flatMap { $0 } == ["apple/a", "apple/c", "apple/d", "apple/e"])

        let all = try await catalog.search(ModelSearchRequest(query: "", limit: 10))
        #expect(all.map(\.id) == ["apple/a", "apple/c", "apple/d", "apple/e"])
    }

    @Test("Official catalog rejects non-MLX filters and malformed or negative continuation tokens")
    func officialCatalogBoundaries() async throws {
        let catalog = OfficialModelCatalog(provider: StaticModelCatalog(models: [verificationDescriptor("apple/a")]))
        #expect(try await catalog.search(ModelSearchRequest(query: "", runtime: .coreAI)).isEmpty)
        #expect(try await catalog.search(ModelSearchRequest(query: "", format: .aimodel)).isEmpty)
        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: "%%%"))
        }
        let negative = Data(#"{"offset":-5}"#.utf8).base64EncodedString()
        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: negative))
        }
    }

    @Test("Official policy normalizes organizations and decides per source")
    func officialPolicyMatrix() {
        #expect(OfficialModelCatalogPolicy.defaultHuggingFaceOrganizations.contains("apple"))
        #expect(OfficialModelCatalogPolicy().allowedHuggingFaceOrganizations == OfficialModelCatalogPolicy.defaultHuggingFaceOrganizations)

        let policy = OfficialModelCatalogPolicy(allowedHuggingFaceOrganizations: ["  Apple ", "", "   "])
        #expect(policy.allowedHuggingFaceOrganizations == ["apple"])
        #expect(policy == OfficialModelCatalogPolicy(allowedHuggingFaceOrganizations: ["  Apple ", ""]))
        #expect(policy != OfficialModelCatalogPolicy(allowedHuggingFaceOrganizations: ["google"]))

        func accepts(
            _ id: String,
            variantModelID: String? = nil,
            source: ArchonModelSource,
            variantSource: ArchonModelSource? = nil,
            publisher: String = "Apple"
        ) -> Bool {
            let model = verificationDescriptor(id, source: source, publisher: publisher)
            let variant = verificationVariant(variantModelID ?? id, source: variantSource ?? source)
            return policy.accepts(model, variant: variant)
        }

        #expect(accepts("Apple/model", source: .huggingFace))
        #expect(!accepts("other/model", source: .huggingFace))
        #expect(!accepts("apple/model", variantModelID: "other/model", source: .huggingFace))
        #expect(!accepts("model-without-owner", source: .huggingFace))
        #expect(!accepts("apple/model", source: .huggingFace, variantSource: .archonRegistry))
        #expect(accepts("registry-model", source: .archonRegistry))
        #expect(accepts("registry-model", variantModelID: "apple/model", source: .appleCoreAI))
        #expect(!accepts("registry-model", variantModelID: "other/model", source: .archonRegistry))
        #expect(!accepts("registry-model", source: .archonRegistry, publisher: "Somebody"))
        for source in [ArchonModelSource.developerRegistry, .directURL, .localImport] {
            #expect(!accepts("apple/model", source: source))
        }
        #expect(OfficialModelCatalogPolicy(allowedHuggingFaceOrganizations: []).accepts(
            verificationDescriptor("apple/model"), variant: verificationVariant("apple/model")
        ) == false)
    }

    // MARK: CompositeModelCatalog

    @Test("Composite catalog pagination returns every entry exactly once across providers")
    func compositeCatalogDoesNotDropResultsAcrossProviders() async throws {
        let first = StaticModelCatalog(id: "first", models: [verificationDescriptor("org/a")])
        let second = StaticModelCatalog(id: "second", models: [
            verificationDescriptor("org/b"),
            verificationDescriptor("org/c"),
            verificationDescriptor("org/d")
        ])
        let catalog = CompositeModelCatalog(providers: [first, second])
        #expect(catalog.id == "composite")
        #expect(catalog.providers.map(\.id) == ["first", "second"])

        let pages = try await drain(catalog, limit: 2)
        #expect(pages.flatMap { $0 } == ["org/a", "org/b", "org/c", "org/d"])
    }

    @Test("Composite catalog keeps the tail of the last provider when earlier providers partially fill a page")
    func compositeCatalogKeepsLastProviderTail() async throws {
        let catalog = CompositeModelCatalog(id: "custom", providers: [
            StaticModelCatalog(id: "first", models: [verificationDescriptor("org/a")]),
            StaticModelCatalog(id: "second", models: [verificationDescriptor("org/b"), verificationDescriptor("org/c")])
        ])
        #expect(catalog.id == "custom")
        let pages = try await drain(catalog, limit: 2)
        #expect(pages.flatMap { $0 } == ["org/a", "org/b", "org/c"])
    }

    @Test("Composite catalog deduplicates, supports plain providers, and validates tokens")
    func compositeCatalogBoundaries() async throws {
        let catalog = CompositeModelCatalog(providers: [
            PlainCatalog(id: "plain", models: [verificationDescriptor("org/a")]),
            StaticModelCatalog(models: [verificationDescriptor("org/a"), verificationDescriptor("org/b")])
        ])
        let models = try await catalog.search(ModelSearchRequest(query: "", limit: 10))
        #expect(models.map(\.id) == ["org/a", "org/b"])

        let empty = CompositeModelCatalog(providers: [])
        #expect(try await empty.searchPage(ModelSearchRequest(query: "")) == ModelCatalogPage(models: [], hasMore: false))

        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: "garbage"))
        }
        // Token built for a different provider count must be rejected.
        let foreign = Data(#"{"providerIndex":0,"offsets":[0],"continuationTokens":[null]}"#.utf8).base64EncodedString()
        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: foreign))
        }
        let outOfRange = Data(#"{"providerIndex":9,"offsets":[0,0],"continuationTokens":[null,null]}"#.utf8).base64EncodedString()
        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: outOfRange))
        }
        let negativeOffset = Data(#"{"providerIndex":0,"offsets":[-3,0],"continuationTokens":[null,null]}"#.utf8).base64EncodedString()
        await #expect(throws: ArchonModelsError.invalidResponse) {
            _ = try await catalog.searchPage(ModelSearchRequest(query: "", continuationToken: negativeOffset))
        }
    }

    // MARK: StaticModelCatalog and thin wrappers

    @Test("Static catalog filters by query, task, runtime, format and compatibility")
    func staticCatalogFilters() async throws {
        let embedding = ModelDescriptor(
            id: "org/embedder", name: "Embedder", publisher: "org", tasks: [.embedding],
            source: .huggingFace, variants: [verificationVariant("org/embedder")]
        )
        let chat = ModelDescriptor(
            id: "org/chat", name: "Chat Model", publisher: "org",
            source: .huggingFace,
            variants: [
                verificationVariant("org/chat"),
                verificationVariant("org/chat", format: .gguf, runtime: .unknown)
            ]
        )
        let catalog = StaticModelCatalog(models: [embedding, chat])
        #expect(catalog.id == "static")
        #expect(catalog.models == [embedding, chat])

        #expect(try await catalog.search(ModelSearchRequest(query: "  CHAT ")).map(\.id) == ["org/chat"])
        #expect(try await catalog.search(ModelSearchRequest(query: "embedder")).map(\.id) == ["org/embedder"])
        #expect(try await catalog.search(ModelSearchRequest(query: "nothing-matches")).isEmpty)
        #expect(try await catalog.search(ModelSearchRequest(query: "", task: .embedding)).map(\.id) == ["org/embedder"])

        let ggufOnly = try await catalog.search(ModelSearchRequest(query: "chat", format: .gguf))
        #expect(ggufOnly.first?.variants.map(\.format) == [.gguf])
        let mlxOnly = try await catalog.search(ModelSearchRequest(query: "chat", runtime: .mlx))
        #expect(mlxOnly.first?.variants.map(\.runtime) == [.mlx])
        let noVariants = try await catalog.search(ModelSearchRequest(query: "chat", includeVariants: false))
        #expect(noVariants.first?.variants.isEmpty == true)

        // compatibleOnly without a device fails closed.
        #expect(try await catalog.search(ModelSearchRequest(query: "", compatibleOnly: true)).isEmpty)
        let device = ArchonDeviceCapabilities(
            platform: .macOS, osVersion: ArchonOSVersion(major: 27),
            physicalMemoryBytes: 16_000_000_000, availableMemoryBytes: 12_000_000_000,
            processorCount: 8, deviceArchitecture: "arm64",
            supportsAppleFoundationModels: false, supportsCoreAI: true
        )
        let compatible = try await catalog.search(ModelSearchRequest(query: "chat", compatibleOnly: true, device: device))
        #expect(compatible.first?.variants.map(\.format) == [.mlx])
    }

    @Test("Static catalog offsets beyond the end and directly mutated negative offsets are safe")
    func staticCatalogOffsetBoundaries() async throws {
        let catalog = StaticModelCatalog(models: [verificationDescriptor("org/a"), verificationDescriptor("org/b")])
        let beyond = try await catalog.searchPage(ModelSearchRequest(query: "", offset: 50))
        #expect(beyond == ModelCatalogPage(models: [], hasMore: false))

        var request = ModelSearchRequest(query: "", limit: 1)
        request.offset = -4
        let page = try await catalog.searchPage(request)
        #expect(page.models.map(\.id) == ["org/a"])
        #expect(page.hasMore)
    }

    @Test("Curated Apple and Archon registry catalogs expose stable identifiers and static entries")
    func curatedCatalogs() async throws {
        let apple = AppleCoreAIModelCatalog(models: [verificationDescriptor("apple/a", source: .appleCoreAI)])
        #expect(apple.id == "apple-coreai")
        #expect(try await apple.search(ModelSearchRequest(query: "")).map(\.id) == ["apple/a"])
        #expect(try await AppleCoreAIModelCatalog().searchPage(ModelSearchRequest(query: "")) == ModelCatalogPage(models: [], hasMore: false))

        let registry = ArchonCompatibleModelCatalog(models: [
            verificationDescriptor("org/a", source: .archonRegistry),
            verificationDescriptor("org/b", source: .archonRegistry)
        ])
        #expect(registry.id == "archon-registry")
        let page = try await registry.searchPage(ModelSearchRequest(query: "", limit: 1))
        #expect(page.models.map(\.id) == ["org/a"])
        #expect(page.hasMore)
        #expect(try await ArchonCompatibleModelCatalog().search(ModelSearchRequest(query: "")).isEmpty)
    }

    @Test("Direct URL catalog carries every supplied field onto its single variant")
    func directURLCatalogFields() async throws {
        let url = try #require(URL(string: "https://example.com/model.aimodel"))
        let logo = try #require(URL(string: "https://example.com/logo.png"))
        let catalog = DirectURLModelCatalog(
            url: url, modelID: "direct/model", modelName: "Direct", publisher: "Pub",
            format: .aimodel, runtime: .coreAI, architecture: "transformer",
            supportedPlatforms: [.macOS], minimumOS: ArchonOSVersion(major: 27),
            parameterCount: 7, contextLength: 2_048, precision: "fp16", quantization: "q8",
            kvCacheBytesPerToken: 16, sizeBytes: 99, sha256: String(repeating: "a", count: 64),
            estimatedQualityScore: 0.5, estimatedTokensPerSecond: 12,
            license: ModelLicenseMetadata(identifier: "mit"), requiresAuthentication: true, logoURL: logo
        )
        #expect(catalog.id == "direct-url")
        let models = try await catalog.search(ModelSearchRequest(query: "direct"))
        let model = try #require(models.first)
        #expect(models.count == 1)
        #expect(model.id == "direct/model")
        #expect(model.publisher == "Pub")
        #expect(model.source == .directURL)
        #expect(model.sourceURL == url)
        #expect(model.logoURL == logo)
        #expect(model.license?.identifier == "mit")
        #expect(model.parameterCount == 7)
        #expect(model.architecture == "transformer")
        let variant = try #require(model.variants.first)
        #expect(variant.id == "direct://direct/model")
        #expect(variant.downloadURL == url)
        #expect(variant.source == .directURL)
        #expect(variant.format == .aimodel)
        #expect(variant.runtime == .coreAI)
        #expect(variant.supportedPlatforms == [.macOS])
        #expect(variant.minimumOS == ArchonOSVersion(major: 27))
        #expect(variant.contextLength == 2_048)
        #expect(variant.precision == "fp16")
        #expect(variant.quantization == "q8")
        #expect(variant.kvCacheBytesPerToken == 16)
        #expect(variant.sizeBytes == 99)
        #expect(variant.sha256 == String(repeating: "a", count: 64))
        #expect(variant.estimatedQualityScore == 0.5)
        #expect(variant.estimatedTokensPerSecond == 12)
        #expect(variant.requiresAuthentication)
        #expect(try await catalog.search(ModelSearchRequest(query: "unrelated")).isEmpty)
    }

    @Test("Local catalog ignores missing locations, plain files and undecodable manifests")
    func localCatalogBoundaries() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("archon-verify-local-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let broken = root.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: broken.appendingPathComponent(ArchonModelManifest.filename))
        let file = root.appendingPathComponent("plain.txt")
        try Data("x".utf8).write(to: file)

        let locations = [root, file, root.appendingPathComponent("missing")]
        let catalog = LocalModelCatalog(locations: locations)
        #expect(catalog.id == "local")
        #expect(catalog.locations == locations)
        #expect(try await catalog.search(ModelSearchRequest(query: "")).isEmpty)

        let good = root.appendingPathComponent("good", isDirectory: true)
        try FileManager.default.createDirectory(at: good, withIntermediateDirectories: true)
        let manifest = ArchonModelManifest(
            modelID: "org/good", modelName: "Good", family: "fam", sourceRevision: "rev1",
            runtime: .mlx, format: .mlx, kvCacheBytesPerToken: 8
        )
        try JSONEncoder().encode(manifest).write(to: good.appendingPathComponent(ArchonModelManifest.filename))
        // The same package reachable through two locations is reported once.
        let page = try await LocalModelCatalog(locations: [root, good]).searchPage(ModelSearchRequest(query: ""))
        #expect(page.models.map(\.id) == ["local://good"])
        #expect(page.hasMore == false)
        let model = try #require(page.models.first)
        #expect(model.publisher == "Local")
        #expect(model.family == "fam")
        #expect(model.revision == "rev1")
        #expect(model.source == .localImport)
        #expect(model.sourceURL?.lastPathComponent == "good")
        #expect(model.variants.first?.downloadURL == nil)
        #expect(model.variants.first?.kvCacheBytesPerToken == 8)
    }
}
