import Foundation
import Testing
import ArchonCore
@testable import ArchonModels

private func typesDevice(
    platform: ArchonPlatform = .macOS,
    osVersion: ArchonOSVersion = ArchonOSVersion(major: 27),
    architecture: String = "arm64",
    supportsCoreAI: Bool = true,
    thermalState: ArchonThermalState = .nominal
) -> ArchonDeviceCapabilities {
    ArchonDeviceCapabilities(
        platform: platform,
        osVersion: osVersion,
        physicalMemoryBytes: 64_000_000_000,
        availableMemoryBytes: 48_000_000_000,
        processorCount: 8,
        deviceArchitecture: architecture,
        supportsAppleFoundationModels: false,
        supportsCoreAI: supportsCoreAI,
        thermalState: thermalState
    )
}

private func typesVariant(
    id: String = "v",
    format: ArchonModelFormat = .aimodel,
    runtime: ArchonModelRuntime = .coreAI,
    architectures: Set<String> = ["arm64"],
    platforms: Set<ArchonPlatform> = Set(ArchonPlatform.allCases),
    minimumOS: ArchonOSVersion? = nil,
    parameterCount: Int64? = nil,
    contextLength: Int? = nil,
    precision: String? = nil,
    quantization: String? = nil,
    kvCacheBytesPerToken: Int64? = nil,
    sizeBytes: Int64? = nil,
    estimatedMemoryBytes: Int64? = 1_000_000,
    resources: [ModelResource] = [],
    capabilities: ArchonModelCapabilities = ArchonModelCapabilities(),
    requiresAuthentication: Bool = false,
    isExperimental: Bool = false
) -> ModelVariant {
    ModelVariant(
        id: id, name: id, modelID: "org/model", source: .archonRegistry,
        format: format, runtime: runtime,
        supportedDeviceArchitectures: architectures, supportedPlatforms: platforms,
        minimumOS: minimumOS, parameterCount: parameterCount, contextLength: contextLength,
        precision: precision, quantization: quantization,
        kvCacheBytesPerToken: kvCacheBytesPerToken, sizeBytes: sizeBytes,
        estimatedMemoryBytes: estimatedMemoryBytes, resources: resources,
        capabilities: capabilities, requiresAuthentication: requiresAuthentication,
        isExperimental: isExperimental
    )
}

@Suite("Verification: model value types")
struct VerificationModelTypesTests {
    // MARK: Enumerations (raw values are a persisted wire contract)

    @Test("Enum raw values and case lists are the persisted wire contract")
    func enumWireContract() {
        #expect(ArchonModelFormat.allCases.map(\.rawValue) ==
            ["aimodel", "coreAIBundle", "gguf", "mlx", "safetensors", "transformers", "unknown"])
        #expect(ArchonModelSource.allCases.map(\.rawValue) ==
            ["appleCoreAI", "huggingFace", "archonRegistry", "developerRegistry", "directURL", "localImport"])
        #expect(ModelLicenseDecision.allCases.map(\.rawValue) == ["allowed", "confirmationRequired", "denied"])
        #expect(UnknownModelLicenseBehavior.allCases.map(\.rawValue) == ["confirmationRequired", "denied", "allowed"])
        #expect(ModelCompatibilityStatus.allCases.map(\.rawValue) == [
            "ready", "compatible", "conversionRequired", "unsupportedFormat", "unsupportedArchitecture",
            "unsupportedOnDevice", "insufficientMemory", "memoryEstimateUnavailable", "macOSOnly",
            "iOSCompatible", "requiresNewerOS", "requiresAuthentication", "thermalConstrained", "experimental"
        ])
        #expect(ModelFitRating.allCases.map(\.rawValue) ==
            ["excellentFit", "goodFit", "mayBeSlow", "memoryConstrained", "notRecommended", "cannotRun"])
        #expect(ArchonModelFormat(rawValue: "onnx") == nil)
        #expect(ModelCompatibilityStatus(rawValue: "") == nil)
    }

    @Test("Compatibility status and fit display names are exact and unique")
    func displayNames() {
        #expect(ModelCompatibilityStatus.allCases.map(\.displayName) == [
            "Ready", "Compatible", "Conversion required", "Unsupported format", "Unsupported architecture",
            "Unsupported on this device", "Insufficient memory", "Memory estimate unavailable", "macOS only",
            "iOS compatible", "Requires newer OS", "Authentication required", "Thermally constrained", "Experimental"
        ])
        #expect(ModelFitRating.allCases.map(\.displayName) ==
            ["Excellent fit", "Good fit", "May be slow", "Memory constrained", "Not recommended", "Cannot run"])
    }

    @Test("canLoad and canDownload gate on status for every case")
    func compatibilityGates() {
        for status in ModelCompatibilityStatus.allCases {
            let compatibility = ModelCompatibility(status: status, fit: .goodFit)
            #expect(compatibility.reasons.isEmpty)
            #expect(compatibility.canLoad == (status == .ready || status == .compatible))
            #expect(compatibility.canDownload == (status == .ready || status == .compatible || status == .thermalConstrained))
        }
        let explained = ModelCompatibility(status: .ready, fit: .excellentFit, reasons: ["a", "b"])
        #expect(explained.status == .ready)
        #expect(explained.fit == .excellentFit)
        #expect(explained.reasons == ["a", "b"])
    }

    // MARK: License

    @Test("License metadata aliases mirror stored fields and policy normalizes its sets")
    func licenseMetadataAndPolicy() throws {
        let url = try #require(URL(string: "https://example.com/license"))
        let license = ModelLicenseMetadata(identifier: "MIT", url: url)
        #expect(license.identifier == "MIT")
        #expect(license.url == url)
        #expect(license.licenseIdentifier == "MIT")
        #expect(license.licenseURL == url)
        #expect(ModelLicenseMetadata().licenseIdentifier == nil)
        #expect(ModelLicenseMetadata().licenseURL == nil)

        let policy = ModelLicensePolicy(
            allowedIdentifiers: [" Apache_2.0 "],
            confirmationIdentifiers: ["LLAMA_3"],
            unknownBehavior: .denied
        )
        #expect(policy.allowedIdentifiers == ["apache-2.0"])
        #expect(policy.confirmationIdentifiers == ["llama-3"])
        #expect(policy.unknownBehavior == .denied)
        #expect(policy.decision(for: ModelLicenseMetadata(identifier: "APACHE-2.0")) == .allowed)
        #expect(policy.decision(for: ModelLicenseMetadata(identifier: " llama_3\n")) == .confirmationRequired)
        #expect(policy.decision(for: ModelLicenseMetadata(identifier: "gpl-3.0")) == .denied)
        #expect(policy.decision(for: ModelLicenseMetadata(identifier: "   ")) == .denied)
        #expect(policy.decision(for: nil) == .denied)
        #expect(ModelLicensePolicy(unknownBehavior: .allowed).decision(for: nil) == .allowed)
        #expect(ModelLicensePolicy().unknownBehavior == .confirmationRequired)
        #expect(ModelLicensePolicy().allowedIdentifiers == ["apache-2.0", "mit", "bsd", "bsd-2-clause", "bsd-3-clause"])
        #expect(ModelLicensePolicy().confirmationIdentifiers.isEmpty)
        // An identifier present in both sets resolves to allowed.
        #expect(ModelLicensePolicy(allowedIdentifiers: ["x"], confirmationIdentifiers: ["x"])
            .decision(for: ModelLicenseMetadata(identifier: "x")) == .allowed)
    }

    // MARK: Capability requirements

    @Test("Capability requirements default to no optional features and round-trip")
    func capabilityRequirements() throws {
        let requirements = ModelCapabilityRequirements(task: .embedding)
        #expect(requirements.task == .embedding)
        #expect(!requirements.requiresStreaming)
        #expect(!requirements.requiresToolCalling)
        #expect(!requirements.requiresStructuredOutput)
        let full = ModelCapabilityRequirements(
            task: .vision, requiresStreaming: true, requiresToolCalling: true, requiresStructuredOutput: true
        )
        let decoded = try JSONDecoder().decode(
            ModelCapabilityRequirements.self, from: JSONEncoder().encode(full)
        )
        #expect(decoded == full)
        #expect(decoded != requirements)

        let runtime = ModelRuntimeCapabilities(
            runtime: .mlx,
            capabilities: ArchonModelCapabilities(tasks: [.vision], supportsStreaming: true, supportsToolCalling: false)
        )
        #expect(runtime.runtime == .mlx)
        #expect(runtime.tasks == [.vision])
        #expect(runtime.supportsStreaming)
        #expect(!runtime.supportsToolCalling)
        #expect(!runtime.supportsStructuredOutput)
        #expect(runtime.satisfies(ModelCapabilityRequirements(task: .vision, requiresStreaming: true)))
        #expect(!runtime.satisfies(full))
        #expect(!runtime.satisfies(requirements))
    }

    // MARK: Resource / variant / descriptor

    @Test("Resource defaults generate unique identifiers and preserve fields")
    func modelResource() throws {
        let first = ModelResource(name: "weights", relativePath: "weights.bin")
        let second = ModelResource(name: "weights", relativePath: "weights.bin")
        #expect(first.id != second.id)
        #expect(UUID(uuidString: first.id) != nil)
        #expect(first.url == nil)
        #expect(first.sizeBytes == nil)
        #expect(first.sha256 == nil)
        let url = try #require(URL(string: "https://example.com/w.bin"))
        let full = ModelResource(id: "r", name: "n", url: url, relativePath: "a/b", sizeBytes: 5, sha256: "abc")
        #expect(full.id == "r")
        #expect(full.name == "n")
        #expect(full.url == url)
        #expect(full.relativePath == "a/b")
        #expect(full.sizeBytes == 5)
        #expect(full.sha256 == "abc")
        #expect(try JSONDecoder().decode(ModelResource.self, from: JSONEncoder().encode(full)) == full)
    }

    @Test("Variant decoding applies documented defaults for absent keys and rejects missing required keys")
    func variantDecodingDefaults() throws {
        let minimal = Data(#"""
        {"id":"v","name":"V","modelID":"org/m","source":"huggingFace","format":"mlx","runtime":"mlx"}
        """#.utf8)
        let variant = try JSONDecoder().decode(ModelVariant.self, from: minimal)
        #expect(variant.id == "v")
        #expect(variant.name == "V")
        #expect(variant.modelID == "org/m")
        #expect(variant.source == .huggingFace)
        #expect(variant.format == .mlx)
        #expect(variant.runtime == .mlx)
        #expect(variant.supportedDeviceArchitectures == ["arm64"])
        #expect(variant.supportedPlatforms == Set(ArchonPlatform.allCases))
        #expect(variant.capabilities == ArchonModelCapabilities())
        #expect(variant.resources.isEmpty)
        #expect(variant.tokenizerResources.isEmpty)
        #expect(!variant.requiresAuthentication)
        #expect(!variant.isExperimental)
        #expect(variant.downloadURL == nil)
        #expect(variant.architecture == nil)
        #expect(variant.minimumOS == nil)
        #expect(variant.parameterCount == nil)
        #expect(variant.sha256 == nil)

        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(ModelVariant.self, from: Data(#"{"id":"v"}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(ModelVariant.self, from: Data(#"""
            {"id":"v","name":"V","modelID":"org/m","source":"huggingFace","format":"onnx","runtime":"mlx"}
            """#.utf8))
        }

        let full = typesVariant(
            minimumOS: ArchonOSVersion(major: 26), parameterCount: 9, contextLength: 8, precision: "fp16",
            quantization: "q4", kvCacheBytesPerToken: 3, sizeBytes: 2,
            resources: [ModelResource(id: "r", name: "r", relativePath: "r")],
            requiresAuthentication: true, isExperimental: true
        )
        #expect(try JSONDecoder().decode(ModelVariant.self, from: JSONEncoder().encode(full)) == full)
    }

    @Test("Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults")
    func descriptorDatesAndDefaults() throws {
        let created = Date(timeIntervalSince1970: 1_000)
        let modified = Date(timeIntervalSince1970: 2_000)
        func descriptor(created: Date?, modified: Date?) -> ModelDescriptor {
            ModelDescriptor(id: "m", name: "M", publisher: "p", source: .huggingFace, createdAt: created, lastModifiedAt: modified)
        }
        #expect(descriptor(created: created, modified: modified).releaseDate == created)
        #expect(descriptor(created: nil, modified: modified).releaseDate == modified)
        #expect(descriptor(created: nil, modified: nil).releaseDate == nil)

        let licenseURL = try #require(URL(string: "https://example.com/l"))
        let licensed = ModelDescriptor(
            id: "m", name: "M", publisher: "p", source: .huggingFace,
            license: ModelLicenseMetadata(identifier: "mit", url: licenseURL)
        )
        #expect(licensed.licenseURL == licenseURL)
        #expect(descriptor(created: nil, modified: nil).licenseURL == nil)

        let json = Data(#"""
        {"id":"m","name":"M","publisher":"p","source":"huggingFace",
         "createdAt":"2024-01-02T03:04:05.678Z","lastModifiedAt":"2024-01-02T03:04:05Z"}
        """#.utf8)
        let decoded = try JSONDecoder().decode(ModelDescriptor.self, from: json)
        #expect(decoded.tasks == [.textGeneration])
        #expect(!decoded.gated)
        #expect(decoded.supportedLanguages.isEmpty)
        #expect(decoded.variants.isEmpty)
        #expect(decoded.benchmarks.isEmpty)
        #expect(decoded.downloads == nil)
        #expect(decoded.likes == nil)
        let createdAt = try #require(decoded.createdAt)
        let lastModifiedAt = try #require(decoded.lastModifiedAt)
        #expect(abs(createdAt.timeIntervalSince1970 - 1_704_164_645.678) < 0.001)
        #expect(lastModifiedAt.timeIntervalSince1970 == 1_704_164_645)

        let garbage = Data(#"{"id":"m","name":"M","publisher":"p","source":"huggingFace","createdAt":"yesterday"}"#.utf8)
        #expect(try JSONDecoder().decode(ModelDescriptor.self, from: garbage).createdAt == nil)

        let full = ModelDescriptor(
            id: "m", name: "M", publisher: "p", family: "f", parameterCount: 4, tasks: [.audio],
            architecture: "a", description: "d", source: .developerRegistry, revision: "r", gated: true,
            supportedLanguages: ["en"], variants: [typesVariant()],
            benchmarks: [ModelFamilyBenchmark(family: "f", quality: 0.5)],
            createdAt: created, lastModifiedAt: modified, downloads: 3, likes: 2
        )
        let roundTripped = try JSONDecoder().decode(ModelDescriptor.self, from: JSONEncoder().encode(full))
        #expect(roundTripped == full)
        #expect(roundTripped.family == "f")
        #expect(roundTripped.parameterCount == 4)
        #expect(roundTripped.architecture == "a")
        #expect(roundTripped.description == "d")
        #expect(roundTripped.gated)
        #expect(roundTripped.supportedLanguages == ["en"])
        #expect(roundTripped.downloads == 3)
        #expect(roundTripped.likes == 2)
    }

    // MARK: Attempt / benchmark / storage

    @Test("Download attempt clamps counters, drops negative byte counts and bounds the error text")
    func downloadAttemptBounds() {
        let clamped = ModelDownloadAttempt(attempt: 0, maxAttempts: -3, resumedFromBytes: -1, deltaReusedBytes: -1, lastError: "")
        #expect(clamped.attempt == 1)
        #expect(clamped.maxAttempts == 1)
        #expect(clamped.resumedFromBytes == nil)
        #expect(clamped.deltaReusedBytes == nil)
        #expect(clamped.lastError == nil)

        let kept = ModelDownloadAttempt(
            attempt: 2, maxAttempts: 5, resumedFromBytes: 0, deltaReusedBytes: 7,
            lastError: String(repeating: "e", count: 301)
        )
        #expect(kept.attempt == 2)
        #expect(kept.maxAttempts == 5)
        #expect(kept.resumedFromBytes == 0)
        #expect(kept.deltaReusedBytes == 7)
        #expect(kept.lastError == String(repeating: "e", count: 300))
        #expect(ModelDownloadAttempt(attempt: 1, maxAttempts: 1).lastError == nil)
        #expect(Set([kept, kept, clamped]).count == 2)
    }

    @Test("Family benchmark validity boundaries")
    func familyBenchmarkValidity() {
        let valid = ModelFamilyBenchmark(family: "  Llama ", quality: 1, tokensPerSecond: 0, measuredOn: String(repeating: "m", count: 128))
        #expect(valid.isValid)
        #expect(valid.normalizedFamily == "llama")
        #expect(valid.family == "  Llama ")
        #expect(valid.quality == 1)
        #expect(valid.tokensPerSecond == 0)
        #expect(valid.measuredOn?.count == 128)
        #expect(ModelFamilyBenchmark(family: String(repeating: "f", count: 64), quality: 0).isValid)
        #expect(!ModelFamilyBenchmark(family: String(repeating: "f", count: 65), quality: 0).isValid)
        #expect(!ModelFamilyBenchmark(family: "  ", quality: 0.5).isValid)
        #expect(!ModelFamilyBenchmark(family: "f", quality: 1.0001).isValid)
        #expect(!ModelFamilyBenchmark(family: "f", quality: -0.0001).isValid)
        #expect(!ModelFamilyBenchmark(family: "f", quality: .nan).isValid)
        #expect(!ModelFamilyBenchmark(family: "f", quality: 0.5, tokensPerSecond: -1).isValid)
        #expect(!ModelFamilyBenchmark(family: "f", quality: 0.5, tokensPerSecond: .infinity).isValid)
        #expect(!ModelFamilyBenchmark(family: "f", quality: 0.5, measuredOn: String(repeating: "m", count: 129)).isValid)
    }

    @Test("Storage accounting clamps negatives, sorts entries and saturates on overflow")
    func storageAccounting() {
        #expect(ModelStorageEntry(id: "a", bytes: -5).bytes == 0)
        #expect(ModelStorageEntry(id: "a", bytes: 5) == ModelStorageEntry(id: "a", bytes: 5))

        let breakdown = ModelStorageBreakdown(
            perModelBytes: [ModelStorageEntry(id: "b", bytes: 2), ModelStorageEntry(id: "a", bytes: 3)],
            stagingBytes: 10, tempBytes: 4
        )
        #expect(breakdown.perModelBytes.map(\.id) == ["a", "b"])
        #expect(breakdown.installedBytes == 5)
        #expect(breakdown.stagingBytes == 10)
        // Staging lives inside temp, so temp can never be smaller than staging.
        #expect(breakdown.tempBytes == 10)
        #expect(breakdown.totalBytes == 15)

        let negative = ModelStorageBreakdown(perModelBytes: [], stagingBytes: -1, tempBytes: -9)
        #expect(negative.stagingBytes == 0)
        #expect(negative.tempBytes == 0)
        #expect(negative.installedBytes == 0)
        #expect(negative.totalBytes == 0)

        let saturated = ModelStorageBreakdown(
            perModelBytes: [ModelStorageEntry(id: "a", bytes: .max), ModelStorageEntry(id: "b", bytes: 1)],
            stagingBytes: 0, tempBytes: 1
        )
        #expect(saturated.installedBytes == .max)
        #expect(saturated.totalBytes == .max)
    }

    // MARK: Search request / page

    @Test("Search request clamps offset and limit and defaults")
    func searchRequestBounds() {
        let defaults = ModelSearchRequest(query: "q")
        #expect(defaults.query == "q")
        #expect(defaults.task == nil)
        #expect(defaults.runtime == nil)
        #expect(defaults.format == nil)
        #expect(!defaults.compatibleOnly)
        #expect(defaults.device == nil)
        #expect(defaults.offset == 0)
        #expect(defaults.continuationToken == nil)
        #expect(defaults.limit == 20)
        #expect(defaults.includeVariants)

        #expect(ModelSearchRequest(query: "", offset: -1, limit: 0).offset == 0)
        #expect(ModelSearchRequest(query: "", limit: 0).limit == 1)
        #expect(ModelSearchRequest(query: "", limit: -7).limit == 1)
        #expect(ModelSearchRequest(query: "", limit: 100).limit == 100)
        #expect(ModelSearchRequest(query: "", limit: 101).limit == 100)
        #expect(ModelSearchRequest(query: "", limit: .max).limit == 100)

        let page = ModelCatalogPage(models: [], hasMore: true, nextContinuationToken: "t")
        #expect(page.hasMore)
        #expect(page.nextContinuationToken == "t")
        #expect(ModelCatalogPage(models: [], hasMore: false).nextContinuationToken == nil)
    }

    // MARK: Compatibility analyzer

    @Test("Analyzer reports each rejection status in documented precedence order")
    func analyzerStatuses() {
        let device = typesDevice()
        func status(_ variant: ModelVariant, _ device: ArchonDeviceCapabilities, auth: Bool = true) -> ModelCompatibilityStatus {
            let result = ModelCompatibilityAnalyzer.analyze(variant: variant, device: device, hasAuthentication: auth)
            if !result.canLoad && result.status != .thermalConstrained { #expect(result.fit == .cannotRun) }
            #expect(!result.reasons.isEmpty)
            return result.status
        }
        #expect(status(typesVariant(), device) == .compatible)
        #expect(status(typesVariant(requiresAuthentication: true), device, auth: false) == .requiresAuthentication)
        #expect(status(typesVariant(requiresAuthentication: true), device, auth: true) == .compatible)
        #expect(status(typesVariant(platforms: [.iOS]), device) == .macOSOnly)
        #expect(status(typesVariant(platforms: [.macOS]), typesDevice(platform: .iOS)) == .unsupportedOnDevice)
        #expect(status(typesVariant(minimumOS: ArchonOSVersion(major: 28)), device) == .requiresNewerOS)
        #expect(status(typesVariant(minimumOS: ArchonOSVersion(major: 27)), device) == .compatible)
        #expect(status(typesVariant(architectures: ["x86_64"]), device) == .unsupportedArchitecture)
        #expect(status(typesVariant(architectures: []), device) == .compatible)
        #expect(status(typesVariant(), typesDevice(supportsCoreAI: false)) == .unsupportedOnDevice)
        #expect(status(typesVariant(format: .mlx, runtime: .mlx), typesDevice(supportsCoreAI: false)) == .compatible)
        #expect(status(typesVariant(), typesDevice(thermalState: .serious)) == .thermalConstrained)
        #expect(status(typesVariant(), typesDevice(thermalState: .critical)) == .thermalConstrained)
        #expect(status(typesVariant(format: .gguf, runtime: .unknown), device) == .conversionRequired)
        #expect(status(typesVariant(format: .mlx, runtime: .coreAI), device) == .unsupportedFormat)
        #expect(status(typesVariant(isExperimental: true), device) == .experimental)
        #expect(status(typesVariant(estimatedMemoryBytes: nil), device) == .memoryEstimateUnavailable)
        #expect(status(typesVariant(estimatedMemoryBytes: .max), device) == .insufficientMemory)

        // Precedence: authentication is checked before platform; platform before OS.
        let stacked = typesVariant(platforms: [.iOS], minimumOS: ArchonOSVersion(major: 99), requiresAuthentication: true)
        #expect(status(stacked, device, auth: false) == .requiresAuthentication)
        #expect(status(stacked, device) == .macOSOnly)

        let thermal = ModelCompatibilityAnalyzer.analyze(variant: typesVariant(), device: typesDevice(thermalState: .serious))
        #expect(thermal.fit == .notRecommended)
        #expect(!thermal.canLoad)
        #expect(thermal.canDownload)

        let installed = ModelCompatibilityAnalyzer.analyze(variant: typesVariant(), device: device, isInstalled: true)
        #expect(installed.status == .ready)
        #expect(installed.fit == .excellentFit)
        #expect(installed.reasons == ["Installed and eligible for local inference."])

        let unmet = ModelCompatibilityAnalyzer.analyze(
            variant: typesVariant(), device: device,
            requirements: ModelCapabilityRequirements(task: .textGeneration, requiresToolCalling: true)
        )
        #expect(unmet.status == .unsupportedFormat)
        let met = ModelCompatibilityAnalyzer.analyze(
            variant: typesVariant(), device: device,
            requirements: ModelCapabilityRequirements(task: .textGeneration, requiresStreaming: true)
        )
        #expect(met.status == .compatible)
    }

    @Test("Fit rating tracks the ratio of predicted peak memory to the device budget")
    func analyzerFitBands() {
        let device = typesDevice()
        let budget = device.recommendedModelMemoryBytes
        #expect(budget > 1_000_000_000)
        func fit(peakFraction: Double) -> ModelCompatibility {
            // Peak = declared * (1 + 0.25 runtime + 0.10 kv) * 1.10 margin for Core AI.
            let declared = Int64(Double(budget) * peakFraction / (1.35 * 1.10))
            return ModelCompatibilityAnalyzer.analyze(variant: typesVariant(estimatedMemoryBytes: declared), device: device)
        }
        #expect(fit(peakFraction: 0.40).fit == .excellentFit)
        #expect(fit(peakFraction: 0.60).fit == .goodFit)
        #expect(fit(peakFraction: 0.80).fit == .mayBeSlow)
        #expect(fit(peakFraction: 0.95).fit == .memoryConstrained)
        #expect(fit(peakFraction: 0.95).status == .compatible)
        #expect(fit(peakFraction: 1.05).status == .insufficientMemory)
        #expect(fit(peakFraction: 1.05).fit == .cannotRun)
    }

    @Test("Peak memory estimate components for declared, parameter-derived and artifact-derived bases")
    func peakMemoryComponents() throws {
        let gib: Int64 = 1 << 30
        // Declared base, Core AI (0.25 overhead), explicit KV formula.
        let declared = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(
            for: typesVariant(contextLength: 1_000, kvCacheBytesPerToken: 1_000, estimatedMemoryBytes: gib)
        ))
        #expect(declared.artifactOrWeightsBytes == UInt64(gib))
        #expect(declared.runtimeOverheadBytes == UInt64(gib) / 4)
        #expect(declared.kvCacheBytes == 1_000_000)
        let subtotal = UInt64(gib) + UInt64(gib) / 4 + 1_000_000
        #expect(declared.safetyMarginBytes >= subtotal / 10 && declared.safetyMarginBytes <= subtotal / 10 + 1)
        #expect(declared.peakBytes == subtotal + declared.safetyMarginBytes)
        #expect(declared.isHeuristic)
        #expect(ModelCompatibilityAnalyzer.estimatedPeakMemoryBytes(
            for: typesVariant(contextLength: 1_000, kvCacheBytesPerToken: 1_000, estimatedMemoryBytes: gib)
        ) == declared.peakBytes)

        // Small models still reserve the 64 MiB floor.
        let small = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(for: typesVariant(estimatedMemoryBytes: 1_024)))
        #expect(small.safetyMarginBytes == 64 * 1_048_576)
        #expect(small.runtimeOverheadBytes == 256)
        #expect(small.peakBytes == 1_024 + 256 + small.kvCacheBytes + 64 * 1_048_576)

        // Parameter-derived: 1024 params * 4 bytes (fp32) * 1.2, rounded up.
        let parameters = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(
            for: typesVariant(parameterCount: 1_024, precision: "FP32", estimatedMemoryBytes: nil)
        ))
        #expect((4_915...4_916).contains(parameters.artifactOrWeightsBytes))
        let fourBit = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(
            for: typesVariant(parameterCount: 1_000_000, quantization: "4-bit", estimatedMemoryBytes: nil)
        ))
        #expect((600_000...600_001).contains(fourBit.artifactOrWeightsBytes))
        // Unknown precision falls through to artifact bytes (size * 1.15).
        let artifact = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(
            for: typesVariant(parameterCount: 1_000, precision: "mystery", sizeBytes: 2_000, estimatedMemoryBytes: nil)
        ))
        #expect((2_300...2_301).contains(artifact.artifactOrWeightsBytes))
        // Resource sizes are summed when no aggregate size exists; negatives ignored.
        let resources = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(for: typesVariant(
            estimatedMemoryBytes: nil,
            resources: [
                ModelResource(name: "a", relativePath: "a", sizeBytes: 1_000),
                ModelResource(name: "b", relativePath: "b", sizeBytes: -50),
                ModelResource(name: "c", relativePath: "c", sizeBytes: 1_000)
            ]
        )))
        #expect((2_300...2_301).contains(resources.artifactOrWeightsBytes))

        // Context scaling of the fallback KV reservation is capped at 8x.
        let wide = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(
            for: typesVariant(contextLength: 4_096 * 100, estimatedMemoryBytes: gib)
        ))
        let widest = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(
            for: typesVariant(contextLength: 4_096 * 8, estimatedMemoryBytes: gib)
        ))
        #expect(wide.kvCacheBytes == widest.kvCacheBytes)
        #expect(wide.kvCacheBytes > UInt64(gib) / 2)

        // No usable input, zero/negative input, or non-local runtime => nil.
        #expect(ModelCompatibilityAnalyzer.estimatedPeakMemory(for: typesVariant(estimatedMemoryBytes: nil)) == nil)
        #expect(ModelCompatibilityAnalyzer.estimatedPeakMemory(for: typesVariant(sizeBytes: 0, estimatedMemoryBytes: 0)) == nil)
        #expect(ModelCompatibilityAnalyzer.estimatedPeakMemory(for: typesVariant(sizeBytes: -4, estimatedMemoryBytes: -4)) == nil)
        #expect(ModelCompatibilityAnalyzer.estimatedPeakMemoryBytes(
            for: typesVariant(format: .unknown, runtime: .remote, estimatedMemoryBytes: gib)
        ) == nil)

        // Saturation instead of overflow at the extreme.
        let extreme = try #require(ModelCompatibilityAnalyzer.estimatedPeakMemory(
            for: typesVariant(contextLength: .max, kvCacheBytesPerToken: .max, estimatedMemoryBytes: .max)
        ))
        #expect(extreme.peakBytes == .max)

        let roundTripped = try JSONDecoder().decode(ModelPeakMemoryEstimate.self, from: JSONEncoder().encode(declared))
        #expect(roundTripped == declared)
        let manual = ModelPeakMemoryEstimate(
            artifactOrWeightsBytes: 1, runtimeOverheadBytes: 2, kvCacheBytes: 3,
            safetyMarginBytes: 4, peakBytes: 10, isHeuristic: false
        )
        #expect(manual.artifactOrWeightsBytes == 1)
        #expect(manual.runtimeOverheadBytes == 2)
        #expect(manual.kvCacheBytes == 3)
        #expect(manual.safetyMarginBytes == 4)
        #expect(manual.peakBytes == 10)
        #expect(!manual.isHeuristic)
    }

    @Test("Recommended variant and quantization alternatives filter by task and loadability")
    func recommendationAndAlternatives() {
        let device = typesDevice()
        let embedding = ArchonModelCapabilities(tasks: [.embedding])
        let model = ModelDescriptor(
            id: "org/model", name: "M", publisher: "org", family: "fam", source: .archonRegistry,
            variants: [
                typesVariant(id: "q8", quantization: "Q8", sizeBytes: 800),
                typesVariant(id: "q4-large", quantization: "q4", sizeBytes: 500),
                typesVariant(id: "q4-small", quantization: "q4", sizeBytes: 400),
                typesVariant(id: "raw", format: .gguf, runtime: .unknown, quantization: "q2"),
                typesVariant(id: "embed", precision: "fp16", capabilities: embedding)
            ]
        )
        #expect(ModelCompatibilityAnalyzer.quantizationAlternatives(for: model, device: device).map(\.id) ==
            ["embed", "q4-small", "q4-large", "q8"])
        #expect(ModelCompatibilityAnalyzer.quantizationAlternatives(for: model, device: device, task: .embedding).map(\.id) == ["embed"])
        #expect(ModelCompatibilityAnalyzer.quantizationAlternatives(for: model, device: device, task: .audio).isEmpty)
        #expect(ModelCompatibilityAnalyzer.quantizationAlternatives(
            for: model, device: typesDevice(thermalState: .critical)
        ).isEmpty)

        #expect(ModelCompatibilityAnalyzer.recommendedVariant(for: model, device: device, task: .embedding)?.id == "embed")
        #expect(ModelCompatibilityAnalyzer.recommendedVariant(for: model, device: device, task: .audio) == nil)
        #expect(ModelCompatibilityAnalyzer.recommendedVariant(for: model, device: typesDevice(platform: .iOS, supportsCoreAI: false)) == nil)
        // All equal on fit/quality/speed/runtime: smallest size wins.
        #expect(ModelCompatibilityAnalyzer.recommendedVariant(for: model, device: device, task: .textGeneration)?.id == "q4-small")
        let empty = ModelDescriptor(id: "e", name: "E", publisher: "p", source: .archonRegistry)
        #expect(ModelCompatibilityAnalyzer.recommendedVariant(for: empty, device: device) == nil)
        #expect(ModelCompatibilityAnalyzer.quantizationAlternatives(for: empty, device: device).isEmpty)
    }

    @Test("Measured benchmark lookup prefers explicit valid records and normalizes the family")
    func measuredBenchmarkLookup() {
        let explicit = ModelFamilyBenchmark(family: "Llama", quality: 0.9)
        let carried = ModelFamilyBenchmark(family: "llama", quality: 0.1)
        let invalid = ModelFamilyBenchmark(family: "llama", quality: 7)
        #expect(ModelCompatibilityAnalyzer.measuredBenchmark(forFamily: " LLAMA ", explicit: [explicit], carried: [carried]) == explicit)
        #expect(ModelCompatibilityAnalyzer.measuredBenchmark(forFamily: "llama", explicit: [invalid], carried: [carried]) == carried)
        #expect(ModelCompatibilityAnalyzer.measuredBenchmark(forFamily: "llama", explicit: [invalid]) == nil)
        #expect(ModelCompatibilityAnalyzer.measuredBenchmark(forFamily: "other", explicit: [explicit], carried: [carried]) == nil)
        #expect(ModelCompatibilityAnalyzer.measuredBenchmark(forFamily: nil, explicit: [explicit]) == nil)
        #expect(ModelCompatibilityAnalyzer.measuredBenchmark(forFamily: "  ", explicit: [explicit]) == nil)
    }

    // MARK: Errors

    @Test("Every ArchonModelsError case has its exact localized description")
    func errorDescriptions() {
        let expected: [(ArchonModelsError, String)] = [
            (.invalidModelIdentifier("x"), "Invalid model identifier: x"),
            (.invalidResponse, "The model catalog returned an invalid response."),
            (.invalidManifest(["a.", "b."]), "Invalid ArchonKit model manifest: a. b."),
            (.httpFailure(statusCode: 503), "Model service returned HTTP 503."),
            (.unsupportedArtifact("x"), "Unsupported model artifact: x"),
            (.manifestRequired, "A model manifest is required before importing this artifact."),
            (.authenticationRequired("h"), "A credential is required before downloading from h."),
            (.licenseConfirmationRequired("l"), "License confirmation is required before installing l."),
            (.licenseDenied("l"), "The model license is denied by the active policy: l."),
            (.integrityCheckFailed(expected: "e", actual: "a"), "Model checksum mismatch. Expected e, received a."),
            (.sizeMismatch(expected: 1, actual: 2), "Model size mismatch. Expected 1 bytes, received 2 bytes."),
            (.downloadSizeExceeded(maximum: 9), "Model download exceeds the configured maximum of 9 bytes."),
            (.insufficientDiskSpace, "There is not enough disk space to install this model."),
            (.backgroundTransferFailed("r"), "Background model transfer failed: r"),
            (.downloadInProgress("m"), "A download is already in progress for m."),
            (.modelLoadInProgress("m"), "Model loading is already in progress for m."),
            (.updateUnavailable("m"), "No downloadable model update is available for m."),
            (.noDownloadURL, "This model variant does not provide a download URL."),
            (.cancelled, "The model download was cancelled."),
            (.incompatible(.macOSOnly), "The model variant is not compatible with this device: macOSOnly."),
            (.prepRecipeUnavailable("x"), "No preparation recipe is available for x.")
        ]
        #expect(expected.count == 21)
        for (error, description) in expected {
            #expect(error.errorDescription == description)
            #expect(error.localizedDescription == description)
        }
        #expect(ArchonModelsError.httpFailure(statusCode: 1) != .httpFailure(statusCode: 2))
        #expect(ArchonModelsError.incompatible(.ready) != .incompatible(.compatible))
        #expect(ArchonModelsError.sizeMismatch(expected: 1, actual: 2) == .sizeMismatch(expected: 1, actual: 2))
    }
}
