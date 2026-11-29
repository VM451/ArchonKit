import Foundation
import Testing
import ArchonCore
import ArchonModels

@testable import ArchonAgent

/// External boundary double: the model-specific tokenizer/decoder an app injects into `CoreAIProvider`.
private final class GCCoreAIAdapter: CoreAITextGenerationAdapter, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(CoreAIModelSource, CoreAIComputeUnit, [ChatMessage], [ToolDefinition])] = []
    var calls: [(CoreAIModelSource, CoreAIComputeUnit, [ChatMessage], [ToolDefinition])] { lock.withLock { seen } }

    func generate(source: CoreAIModelSource, computeUnit: CoreAIComputeUnit, runtime: CoreAIModelRuntime, prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) async throws -> ModelResponse {
        lock.withLock { seen.append((source, computeUnit, prompt, tools)) }
        return ModelResponse(text: "adapter:\(prompt.last?.content ?? "")", finishReason: "stop")
    }

    func stream(source: CoreAIModelSource, computeUnit: CoreAIComputeUnit, runtime: CoreAIModelRuntime, prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) -> AsyncThrowingStream<ModelResponseChunk, Error> {
        lock.withLock { seen.append((source, computeUnit, prompt, tools)) }
        return AsyncThrowingStream { continuation in
            continuation.yield(ModelResponseChunk(deltaText: "adapter-stream"))
            continuation.yield(ModelResponseChunk(isFinished: true))
            continuation.finish()
        }
    }
}

private func gcDrainOS27(_ stream: AsyncThrowingStream<ModelResponseChunk, Error>) async throws -> [ModelResponseChunk] {
    var chunks: [ModelResponseChunk] = []
    for try await chunk in stream { chunks.append(chunk) }
    return chunks
}

/// What the runtime reports for a URL-backed source: the asset-level error when Core AI is compiled in,
/// and the explicit "compiled without Core AI" error on SDKs that do not ship the framework (iOS simulator).
private func gcCoreAIExpected(_ assetError: CoreAIProviderError) -> CoreAIProviderError {
    #if canImport(CoreAI)
    return assetError
    #else
    return .runtimeUnavailable("This build was compiled without the public Core AI framework.")
    #endif
}

/// These tests instantiate `CoreAIModelRuntime`, `FoundationModelsRuntime` whose metadata
/// references OS 27 symbols. They run on an iOS/macOS 27 runtime and are excluded from the macOS 26 host run.
@Suite("Gap closure (OS 27 runtime): Core AI runtime and provider, Foundation Models runtime", .serialized)
struct GapClosureOS27Tests {

    // MARK: Core AI runtime

    @Test("CoreAIModelRuntime fails closed for unresolved identifiers, missing assets and invalid assets")
    func coreAIRuntimeFailsClosed() async throws {
        let runtime = CoreAIModelRuntime()
        #if canImport(CoreAI)
        #expect(runtime.isAvailable)
        #else
        #expect(runtime.isAvailable == false)
        #endif

        let unresolved = CoreAIProviderError.sourceUnsupported("The public Core AI API loads URL-backed assets; resolve model identifier 'org/model' to a local or bundled asset first.")
        await #expect(throws: unresolved) { _ = try await runtime.inspect(source: .modelIdentifier("org/model")) }
        await #expect(throws: unresolved) { _ = try await runtime.prepare(source: .modelIdentifier("org/model"), computeUnit: .all) }

        let missing = URL(fileURLWithPath: "/nonexistent/gc-\(UUID().uuidString).aimodel")
        await #expect(throws: gcCoreAIExpected(.modelNotFound(missing.path))) { _ = try await runtime.inspect(source: .localDirectory(missing)) }
        await #expect(throws: gcCoreAIExpected(.modelNotFound(missing.path))) { _ = try await runtime.prepare(source: .localDirectory(missing), computeUnit: .gpuFirst) }
        #if canImport(CoreAI)
        await #expect(throws: CoreAIProviderError.modelNotFound(missing.path)) {
            _ = try await runtime.loadFunction(named: "main", source: .localDirectory(missing), computeUnit: .neuralEngineFirst)
        }
        #endif
        await #expect(throws: gcCoreAIExpected(.modelNotFound("gc-no-such-asset"))) { _ = try await runtime.inspect(source: .bundledAsset(named: "gc-no-such-asset")) }

        // A directory that exists but is not a Core AI asset is rejected before specialization.
        let bogus = FileManager.default.temporaryDirectory.appendingPathComponent("gc-bogus-\(UUID().uuidString).aimodel")
        try FileManager.default.createDirectory(at: bogus, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bogus) }
        try Data("not a model".utf8).write(to: bogus.appendingPathComponent("weights.bin"))
        await #expect(throws: gcCoreAIExpected(.invalidModelAsset(bogus.path))) { _ = try await runtime.inspect(source: .localDirectory(bogus)) }
        await #expect(throws: gcCoreAIExpected(.invalidModelAsset(bogus.path))) { _ = try await runtime.prepare(source: .localDirectory(bogus), computeUnit: .all) }

        // Unloading something that was never loaded is a no-op; the runtime still answers afterwards.
        await runtime.unload(source: .localDirectory(bogus))
        await #expect(throws: gcCoreAIExpected(.invalidModelAsset(bogus.path))) { _ = try await runtime.inspect(source: .localDirectory(bogus)) }

        let variant = ModelVariant(id: "gc-coreai", name: "gc.aimodel", modelID: "example/gc", source: .localImport, format: .aimodel, runtime: .coreAI)
        let model = InstalledModel(id: "gc-coreai", directoryURL: bogus, manifest: ArchonModelManifest(variant: variant, modelName: "GC"))
        let adapter = CoreAIModelRuntimeAdapter(runtime: runtime, computeUnit: .gpuFirst)
        await adapter.unload(model: model)
        do {
            try await adapter.load(model: model)
            Issue.record("a bogus asset must not load")
        } catch let error as CoreAIProviderError {
            // The memory gate or the asset validation rejects it; either way nothing is loaded.
            switch error {
            case .invalidModelAsset, .modelNotFound, .memoryEstimateUnavailable, .insufficientMemory, .runtimeUnavailable: break
            default: Issue.record("unexpected \(error)")
            }
        } catch is ArchonModelsError {
            // Rejected by ArchonModels compatibility validation.
        }
    }

    // MARK: Core AI provider

    @Test("CoreAIProvider exposes its configuration and derives memory estimates from the model it was given")
    func coreAIProviderConfiguration() async throws {
        let runtime = CoreAIModelRuntime()
        let source: CoreAIModelSource = .bundledAsset(named: "Demo")
        let provider = CoreAIProvider(source: source, computeUnit: .gpuFirst, modelRuntime: runtime, predictedPeakMemoryBytes: 77)
        #expect(provider.modelSource == source)
        #expect(provider.computeUnit == .gpuFirst)
        #expect(provider.modelRuntime === runtime)
        #expect(provider.predictedPeakMemoryBytes == 77)
        #expect(provider.id == "coreai.bundle://Demo")
        #expect(CoreAIProvider(source: source).predictedPeakMemoryBytes == nil)

        #expect(CoreAIProvider.default.id == "coreai.gemma-4-e2b.coreai")
        #expect(CoreAIProvider.default.modelSource == .modelIdentifier("gemma-4-e2b.coreai"))
        #expect(CoreAIProvider.default.predictedPeakMemoryBytes == 1_450 * 1_048_576)
        #expect(CoreAIProvider.default.capabilities.maxContextTokens == 8192)
        #expect(CoreAIProvider(model: "other.coreai").predictedPeakMemoryBytes == nil)
        #expect(CoreAIProvider.isAvailable == ArchonDeviceCapabilities.current.supportsCoreAI)

        let variant = GemmaModelCatalog.gemma4_e4b_4bit
        let fromVariant = CoreAIProvider(variant: variant, computeUnit: .all, simulatedDelay: 0)
        #expect(fromVariant.id == "coreai.\(variant.huggingFaceID.replacingOccurrences(of: "/", with: ".")).coreai")
        #expect(fromVariant.computeUnit == .all)
        #expect(fromVariant.predictedPeakMemoryBytes == UInt64(variant.estimatedMemoryMB) * 1_048_576)
        #expect(fromVariant.capabilities.maxContextTokens == variant.maxContextTokens)
        #expect(fromVariant.capabilities.isOnDevice)

        // Without an injected adapter the provider refuses to fabricate text.
        await #expect(throws: CoreAIProviderError.textGenerationAdapterRequired) {
            _ = try await fromVariant.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }
        // Preparation is gated on a memory estimate, and unresolved identifiers never reach Core AI.
        await #expect(throws: CoreAIProviderError.memoryEstimateUnavailable) { _ = try await CoreAIProvider(source: source).prepare() }
        await #expect(throws: CoreAIProviderError.insufficientMemory(predictedPeakBytes: .max, availableBudgetBytes: DeviceHardwareProfile.currentEffectiveModelMemoryBudgetBytes)) {
            _ = try await CoreAIProvider(source: source, predictedPeakMemoryBytes: .max).prepare()
        }
        await #expect(throws: gcCoreAIExpected(.modelNotFound("Demo"))) { _ = try await provider.inspectAsset() }
        await provider.unload()
        await #expect(throws: gcCoreAIExpected(.modelNotFound("Demo"))) { _ = try await provider.inspectAsset() }
    }

    @Test("CoreAIProvider hands generation and streaming to the injected text-generation adapter after validating the request")
    func coreAIProviderUsesAdapter() async throws {
        let adapter = GCCoreAIAdapter()
        let erased: any CoreAITextGenerationAdapter = adapter
        let source: CoreAIModelSource = .localDirectory(URL(fileURLWithPath: "/models/gc.aimodel"))
        let runtime = CoreAIModelRuntime()
        let direct = try await erased.generate(source: source, computeUnit: .all, runtime: runtime, prompt: [.user("direct")], tools: [], options: GenerationOptions())
        #expect(direct.text == "adapter:direct")
        #expect(try await gcDrainOS27(erased.stream(source: source, computeUnit: .all, runtime: runtime, prompt: [.user("direct")], tools: [], options: GenerationOptions())).first?.deltaText == "adapter-stream")

        let provider = CoreAIProvider(source: source, computeUnit: .gpuFirst, simulatedDelay: 0, textGenerationAdapter: adapter, modelRuntime: runtime)
        let tool = ToolDefinition(name: "t", description: "d", parametersJSONSchema: [:])
        let response = try await provider.generate(prompt: [.user("hello")], tools: [tool], options: GenerationOptions())
        #expect(response.text == "adapter:hello")
        let call = try #require(adapter.calls.last)
        #expect(call.0 == source)
        #expect(call.1 == .gpuFirst)
        #expect(call.2.map(\.role) == [.user])
        #expect(call.2.map(\.content) == ["hello"])
        #expect(call.3.map(\.name) == ["t"])

        let chunks = try await gcDrainOS27(provider.stream(prompt: [.user("hello")], tools: [], options: GenerationOptions()))
        #expect(chunks.map(\.deltaText) == ["adapter-stream", nil])
        #expect(chunks.last?.isFinished == true)

        let before = adapter.calls.count
        await #expect(throws: CoreAIProviderError.emptyPrompt) { _ = try await provider.generate(prompt: [], tools: [], options: GenerationOptions()) }
        await #expect(throws: CoreAIProviderError.emptyPrompt) { _ = try await gcDrainOS27(provider.stream(prompt: [], tools: [], options: GenerationOptions())) }
        #expect(adapter.calls.count == before)
    }

    @Test("OnDeviceProvider and ArchonAI route explicit Core AI targets to a CoreAIProvider")
    func coreAIRouting() async throws {
        let source: CoreAIModelSource = .bundledAsset(named: "Routed")
        let onDevice = OnDeviceProvider.coreAI(source: source)
        #expect(onDevice.backend == .coreAI)
        #expect(onDevice.id == "coreai.bundle://Routed")
        let viaStrategy = OnDeviceProvider(strategy: .coreAI(source), hardwareProfile: .macAppleSilicon)
        #expect(viaStrategy.backend == .coreAI)
        #expect(viaStrategy.id == onDevice.id)
        await #expect(throws: CoreAIProviderError.emptyPrompt) { _ = try await onDevice.generate(prompt: [], tools: [], options: GenerationOptions()) }
        await #expect(throws: CoreAIProviderError.textGenerationAdapterRequired) { _ = try await gcDrainOS27(onDevice.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions())) }

        let unified = try #require(ArchonAI.model(.coreAISource(source)) as? CoreAIProvider)
        #expect(unified.modelSource == source)
        let variant = GemmaModelCatalog.gemma4_e2b_4bit
        let shortcut = try #require(ArchonAI.coreAI(variant: variant, computeUnit: .gpuFirst) as? CoreAIProvider)
        #expect(shortcut.computeUnit == .gpuFirst)
        #expect(shortcut.predictedPeakMemoryBytes == UInt64(variant.estimatedMemoryMB) * 1_048_576)
        #expect((ArchonAI.coreAI() as? CoreAIProvider)?.computeUnit == .neuralEngineFirst)
    }

    // MARK: Foundation Models runtime

    @Test("FoundationModelsRuntime rejects empty prompts and reports unavailability instead of fabricating output")
    func foundationModelsRuntimeFailsClosed() async throws {
        let runtime = FoundationModelsRuntime()
        let options = GenerationOptions()
        #expect(AppleFoundationModelProvider.isAvailable == runtime.isAvailable)
        await #expect(throws: AppleFoundationModelError.emptyPrompt) { _ = try await runtime.respond(systemInstructions: nil, prompt: " \n", options: options) }
        await #expect(throws: AppleFoundationModelError.emptyPrompt) { for try await _ in runtime.stream(systemInstructions: "s", prompt: "", options: options) {} }
        guard !runtime.isAvailable else { return }
        await #expect(throws: AppleFoundationModelError.modelUnavailable) { _ = try await runtime.respond(systemInstructions: nil, prompt: "Hello", options: options) }
        await #expect(throws: AppleFoundationModelError.modelUnavailable) { for try await _ in runtime.stream(systemInstructions: nil, prompt: "Hello", options: options) {} }
        let provider = AppleFoundationModelProvider(runtime: runtime)
        await #expect(throws: AppleFoundationModelError.modelUnavailable) { _ = try await provider.generate(prompt: [.user("Hello")], tools: [], options: options) }
    }
}
