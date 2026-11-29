import Foundation
import Testing
import ArchonModels

@testable import ArchonAgent

private struct GCODState: AgentState {
    var count = 0
}

private struct GCODPayload: Codable, Equatable, Sendable {
    let name: String
    let value: Int
}

/// External boundary double: the system language model behind `AppleFoundationModelRuntime`.
private final class GCAppleRuntime: AppleFoundationModelRuntime, @unchecked Sendable {
    let isAvailable: Bool
    private let reply: AppleFoundationModelRuntimeResponse
    private let deltas: [String]
    private let failure: AppleFoundationModelError?
    private let lock = NSLock()
    private var seen: [(String?, String)] = []

    init(isAvailable: Bool = true, reply: AppleFoundationModelRuntimeResponse = .init(text: "ok"), deltas: [String] = [], failure: AppleFoundationModelError? = nil) {
        self.isAvailable = isAvailable
        self.reply = reply
        self.deltas = deltas
        self.failure = failure
    }

    var calls: [(String?, String)] { lock.withLock { seen } }

    func respond(systemInstructions: String?, prompt: String, options: GenerationOptions) async throws -> AppleFoundationModelRuntimeResponse {
        lock.withLock { seen.append((systemInstructions, prompt)) }
        if let failure { throw failure }
        return reply
    }

    func stream(systemInstructions: String?, prompt: String, options: GenerationOptions) -> AsyncThrowingStream<String, Error> {
        lock.withLock { seen.append((systemInstructions, prompt)) }
        return AsyncThrowingStream { continuation in
            for delta in deltas { continuation.yield(delta) }
            continuation.finish(throwing: failure)
        }
    }
}

/// External boundary double: a remote LLM returning a fixed completion.
private struct GCFixedLLM: LLMProvider {
    let id = "gc.fixed"
    let capabilities = ModelCapabilities(supportsVision: true, maxContextTokens: 321, isOnDevice: false)
    let text: String

    func generate(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) async throws -> ModelResponse {
        ModelResponse(text: text)
    }

    func stream(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) -> AsyncThrowingStream<ModelResponseChunk, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private struct GCPlainTool: Tool {
    var definition: ToolDefinition { ToolDefinition(name: "gcPlain", description: "plain", parametersJSONSchema: ["type": AnySendable("object")]) }
    func call(argumentsJSON: String) async throws -> String { "plain" }
}

private func gcDrain(_ stream: AsyncThrowingStream<ModelResponseChunk, Error>) async throws -> [ModelResponseChunk] {
    var chunks: [ModelResponseChunk] = []
    for try await chunk in stream { chunks.append(chunk) }
    return chunks
}

@Suite("Gap closure: on-device providers, unified factory, tools, MCP, VAD and view model")
struct GapClosureOnDeviceTests {

    // MARK: Core AI value types (no Core AI runtime involved)

    @Test("Core AI inspection value types store their fields, default loadedFunctionNames, and round-trip through Codable")
    func coreAIInspectionValueTypes() throws {
        let function = CoreAIModelFunctionDescriptor(name: "main", inputNames: ["ids"], stateNames: ["kv"], outputNames: ["logits"])
        #expect(function.name == "main")
        #expect(function.inputNames == ["ids"])
        #expect(function.stateNames == ["kv"])
        #expect(function.outputNames == ["logits"])

        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let metadata = CoreAIModelMetadata(author: "Archon", license: "MIT", description: "demo", creationDate: created)
        #expect(metadata.author == "Archon")
        #expect(metadata.license == "MIT")
        #expect(metadata.description == "demo")
        #expect(metadata.creationDate == created)
        #expect(CoreAIModelMetadata(author: "a", license: "l", description: "d", creationDate: nil).creationDate == nil)

        let url = URL(fileURLWithPath: "/models/demo.aimodel")
        let inspection = CoreAIModelInspection(sourceIdentifier: "/models/demo.aimodel", resolvedURL: url, metadata: metadata, functions: [function])
        #expect(inspection.sourceIdentifier == "/models/demo.aimodel")
        #expect(inspection.resolvedURL == url)
        #expect(inspection.metadata == metadata)
        #expect(inspection.functions == [function])
        #expect(inspection.loadedFunctionNames.isEmpty)
        let loaded = CoreAIModelInspection(sourceIdentifier: "s", resolvedURL: url, metadata: metadata, functions: [function], loadedFunctionNames: ["main"])
        #expect(loaded.loadedFunctionNames == ["main"])
        #expect(loaded != inspection)

        let decoded = try JSONDecoder().decode(CoreAIModelInspection.self, from: JSONEncoder().encode(loaded))
        #expect(decoded == loaded)
    }

    @Test("CoreAIComputeUnit raw values and CoreAIModelSource identifiers are stable")
    func coreAIComputeUnitAndSource() throws {
        let units: [CoreAIComputeUnit] = [.neuralEngineFirst, .gpuFirst, .all]
        #expect(units.map(\.rawValue) == ["neuralEngineFirst", "gpuFirst", "all"])
        #expect(CoreAIComputeUnit(rawValue: "gpuFirst") == .gpuFirst)
        #expect(CoreAIComputeUnit(rawValue: "cpu") == nil)
        #expect(try JSONDecoder().decode([CoreAIComputeUnit].self, from: JSONEncoder().encode(units)) == units)

        let bundled: CoreAIModelSource = .bundledAsset(named: "Gemma")
        let local: CoreAIModelSource = .localDirectory(URL(fileURLWithPath: "/tmp/m.aimodel"))
        let identified: CoreAIModelSource = .modelIdentifier("org/model")
        #expect(bundled.identifier == "bundle://Gemma")
        #expect(local.identifier == "/tmp/m.aimodel")
        #expect(identified.identifier == "org/model")
        #expect(bundled != identified)
    }

    @Test("CoreAIProviderError describes every case and compares by payload")
    func coreAIProviderErrorDescriptions() {
        let expected: [(CoreAIProviderError, String)] = [
            (.modelNotFound("m"), "Core AI model asset 'm' could not be located."),
            (.invalidModelAsset("/p"), "The Core AI asset at '/p' is not a valid public Core AI model asset."),
            (.compilationFailed("boom"), "Core AI model compilation/specialization failed: boom"),
            (.functionNotFound("f"), "Core AI model function 'f' is not exported by the specialized asset."),
            (.contextWindowExceeded(9, 4), "Core AI prompt context (9 tokens) exceeded limit (4 tokens)."),
            (.emptyPrompt, "Core AI generation requires at least one chat message."),
            (.sourceUnsupported("why"), "Core AI model source is unsupported: why"),
            (.runtimeUnavailable("old OS"), "Core AI runtime is unavailable: old OS"),
            (.memoryEstimateUnavailable, "Core AI model preparation is blocked because no peak-memory estimate was supplied. Register the model in an ArchonKit catalog or ModelLibrary first."),
            (.insufficientMemory(predictedPeakBytes: 10, availableBudgetBytes: 4), "Core AI model preparation is blocked: predicted peak memory 10 bytes exceeds the current safe model budget of 4 bytes."),
            (.textGenerationAdapterRequired, "Core AI exposes tensor functions, not a universal text-generation contract; inject a model-specific tokenizer and text-generation adapter."),
            (.toolCallingUnsupported, "Dynamic ArchonKit tool definitions cannot be executed without a concrete Core AI tool adapter."),
            (.invalidOptions("bad"), "Core AI generation options are invalid: bad")
        ]
        for (error, description) in expected {
            #expect(error.errorDescription == description)
        }
        #expect(CoreAIProviderError.modelNotFound("a") != .modelNotFound("b"))
        #expect(CoreAIProviderError.insufficientMemory(predictedPeakBytes: 1, availableBudgetBytes: 2) != .insufficientMemory(predictedPeakBytes: 1, availableBudgetBytes: 3))
    }

    // MARK: Apple Foundation Model provider

    @Test("AppleFoundationModelError describes every case")
    func appleFoundationModelErrorDescriptions() {
        let expected: [(AppleFoundationModelError, String)] = [
            (.modelUnavailable, "Apple Foundation Model is not available on this device."),
            (.hardwareAccelerationFailed("gpu"), "Apple Foundation Model execution failed: gpu"),
            (.contextWindowExceeded, "Context tokens exceeded the local on-device limit."),
            (.emptyPrompt, "Apple Foundation Model generation requires a non-empty prompt."),
            (.toolCallingUnsupported, "Dynamic ArchonKit tool definitions cannot be converted safely into Foundation Models Tool values."),
            (.invalidOptions("x"), "Apple Foundation Model generation options are invalid: x")
        ]
        for (error, description) in expected {
            #expect(error.errorDescription == description)
        }
        #expect(AppleFoundationModelError.hardwareAccelerationFailed("a") != .hardwareAccelerationFailed("b"))
    }

    @Test("AppleFoundationModelProvider forwards the transcript to its runtime, streams deltas, and propagates runtime errors")
    func appleFoundationProviderWithRuntime() async throws {
        let usage = TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)
        let reply = AppleFoundationModelRuntimeResponse(text: "native", usage: usage)
        #expect(reply.text == "native")
        #expect(reply.usage == usage)
        #expect(AppleFoundationModelRuntimeResponse(text: "x").usage == nil)

        let runtime = GCAppleRuntime(reply: reply, deltas: ["na", "tive"])
        let erased: any AppleFoundationModelRuntime = runtime
        #expect(erased.isAvailable)
        #expect(try await erased.respond(systemInstructions: "sys", prompt: "direct", options: GenerationOptions()) == reply)
        var direct: [String] = []
        for try await delta in erased.stream(systemInstructions: nil, prompt: "direct", options: GenerationOptions()) { direct.append(delta) }
        #expect(direct == ["na", "tive"])

        let provider = AppleFoundationModelProvider(id: "gc.apple", runtime: runtime)
        #expect(provider.id == "gc.apple")
        #expect(provider.capabilities == ModelCapabilities.appleFoundation)
        let response = try await provider.generate(prompt: [.system("be brief"), .user("hello")], tools: [], options: GenerationOptions())
        #expect(response.text == "native")
        #expect(response.finishReason == "stop")
        #expect(response.usage == usage)
        let last = try #require(runtime.calls.last)
        #expect(last.0 == "be brief")
        #expect(last.1 == "User: hello")

        let chunks = try await gcDrain(provider.stream(prompt: [.user("hello")], tools: [], options: GenerationOptions()))
        #expect(chunks.map(\.deltaText) == ["na", "tive", nil])
        #expect(chunks.last?.isFinished == true)

        let tool = ToolDefinition(name: "t", description: "d", parametersJSONSchema: [:])
        await #expect(throws: AppleFoundationModelError.toolCallingUnsupported) {
            _ = try await provider.generate(prompt: [.user("hello")], tools: [tool], options: GenerationOptions())
        }
        await #expect(throws: AppleFoundationModelError.emptyPrompt) {
            _ = try await provider.generate(prompt: [], tools: [], options: GenerationOptions())
        }

        let failing = AppleFoundationModelProvider(runtime: GCAppleRuntime(failure: .hardwareAccelerationFailed("thermal")))
        #expect(failing.id == "apple.foundation.v1")
        await #expect(throws: AppleFoundationModelError.hardwareAccelerationFailed("thermal")) {
            _ = try await failing.generate(prompt: [.user("hello")], tools: [], options: GenerationOptions())
        }
        await #expect(throws: AppleFoundationModelError.hardwareAccelerationFailed("thermal")) {
            _ = try await gcDrain(failing.stream(prompt: [.user("hello")], tools: [], options: GenerationOptions()))
        }

        #expect(AppleFoundationModelProvider.default.id == "apple.foundation.default")
        #expect(FoundationModelsBridge.describe(provider: provider) == "FoundationModels.Bridge[gc.apple] - Capabilities: \(ModelCapabilities.appleFoundation.maxContextTokens) tokens, onDevice: \(ModelCapabilities.appleFoundation.isOnDevice)")
    }

    // MARK: MLX

    @Test("MLXModelSource and MLXLocalProviderError expose stable identifiers and descriptions")
    func mlxSourceAndErrors() {
        let hub: MLXModelSource = .huggingFace(id: "org/model", revision: "abc")
        let local: MLXModelSource = .localDirectory(URL(fileURLWithPath: "/models/m"))
        #expect(hub.identifier == "org/model@abc")
        #expect(hub.isLocal == false)
        #expect(local.identifier == "/models/m")
        #expect(local.isLocal)
        #expect(hub != local)

        #expect(MLXLocalProviderError.emptyPrompt.errorDescription == "MLX generation requires at least one chat message.")
        #expect(MLXLocalProviderError.memoryEstimateUnavailable.errorDescription == "MLX model loading is blocked because no peak-memory estimate was supplied. Register the model in an ArchonKit catalog or ModelLibrary first.")
        #expect(MLXLocalProviderError.insufficientMemory(predictedPeakBytes: 9, availableBudgetBytes: 3).errorDescription?.hasPrefix("MLX model loading is blocked: predicted peak memory 9 bytes exceeds the current safe model budget of 3 bytes") == true)
        #expect(MLXLocalProviderError.unavailableOnPlatform.errorDescription?.hasPrefix("The MLX runtime is unavailable on this platform.") == true)
        #expect(MLXLocalProviderError.contextWindowExceeded(8, 2).errorDescription == "MLX prompt context (8 tokens) exceeded limit (2 tokens).")
        #expect(MLXLocalProviderError.invalidOptions("bad").errorDescription == "MLX generation options are invalid: bad")
        #expect(MLXLocalProviderError.insufficientMemory(predictedPeakBytes: 1, availableBudgetBytes: 2) != .insufficientMemory(predictedPeakBytes: 2, availableBudgetBytes: 2))
    }

    @Test("MLXLocalProvider derives identity and memory estimates from its source and fails closed before loading weights")
    func mlxProviderConfigurationAndValidation() async throws {
        let variant = GemmaModelCatalog.gemma4_e2b_4bit
        let fromVariant = MLXLocalProvider(variant: variant)
        #expect(fromVariant.source == variant.asModelSource)
        #expect(fromVariant.id == "mlx.\(variant.asModelSource.identifier)")
        #expect(fromVariant.predictedPeakMemoryBytes == UInt64(variant.estimatedMemoryMB) * 1_048_576)
        #expect(fromVariant.capabilities.maxContextTokens == variant.maxContextTokens)
        #expect(fromVariant.capabilities.isOnDevice)
        let custom = ModelCapabilities(supportsToolCalling: false, maxContextTokens: 77, isOnDevice: true)
        #expect(MLXLocalProvider(variant: variant, capabilities: custom).capabilities == custom)

        let directory = URL(fileURLWithPath: "/nonexistent/gc-mlx")
        let explicit = MLXLocalProvider(source: .localDirectory(directory), capabilities: custom, extraEOSTokens: ["<eos>"], predictedPeakMemoryBytes: 42)
        #expect(explicit.source == .localDirectory(directory))
        #expect(explicit.id == "mlx./nonexistent/gc-mlx")
        #expect(explicit.predictedPeakMemoryBytes == 42)
        #expect(explicit.capabilities == custom)

        // Request validation runs before any weights are touched.
        await #expect(throws: MLXLocalProviderError.emptyPrompt) {
            _ = try await gcDrain(explicit.stream(prompt: [], tools: [], options: GenerationOptions()))
        }
        await #expect(throws: MLXLocalProviderError.emptyPrompt) {
            _ = try await gcDrain(explicit.stream(prompt: [.user("  ")], tools: [], options: GenerationOptions()))
        }
        await #expect(throws: MLXLocalProviderError.invalidOptions("maxTokens must be positive.")) {
            _ = try await gcDrain(explicit.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions(maxTokens: 0)))
        }

        // A source without a memory estimate, or one that exceeds the device budget, never loads.
        let unsized = MLXLocalProvider(source: .localDirectory(directory))
        #expect(unsized.predictedPeakMemoryBytes == nil)
        await #expect(throws: MLXLocalProviderError.memoryEstimateUnavailable) {
            _ = try await gcDrain(unsized.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        }
        await #expect(throws: MLXLocalProviderError.memoryEstimateUnavailable) { try await unsized.prepare() }

        let oversized = MLXLocalProvider(source: .localDirectory(directory), predictedPeakMemoryBytes: .max)
        do {
            _ = try await gcDrain(oversized.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
            Issue.record("an oversized model must not start streaming")
        } catch let error as MLXLocalProviderError {
            guard case .insufficientMemory(let predicted, let budget) = error else { Issue.record("unexpected \(error)"); return }
            #expect(predicted == .max)
            #expect(budget < .max)
        }

        // Unloading a provider that never loaded is a safe no-op and leaves it usable for validation.
        await oversized.unload()
        await #expect(throws: MLXLocalProviderError.emptyPrompt) {
            _ = try await oversized.generate(prompt: [], tools: [], options: GenerationOptions())
        }
    }

    @Test("MLXModelRuntimeAdapter exposes no provider for models it never loaded and tolerates unloading them")
    func mlxRuntimeAdapterLifecycle() async throws {
        let variant = ModelVariant(id: "gc-mlx", name: "gc.mlx", modelID: "example/gc", source: .localImport, format: .mlx, runtime: .mlx)
        let model = InstalledModel(id: "gc-mlx", directoryURL: .temporaryDirectory, manifest: ArchonModelManifest(variant: variant, modelName: "GC"))
        let adapter = MLXModelRuntimeAdapter()
        #expect(await adapter.provider(for: "gc-mlx") == nil)
        await adapter.unload(model: model)
        #expect(await adapter.provider(for: "gc-mlx") == nil)
    }

    // MARK: OnDeviceProvider

    @Test("OnDeviceRuntimePreference and OnDeviceStrategy carry their defaults and compare by payload")
    func onDeviceStrategyValues() throws {
        let preferences: [OnDeviceRuntimePreference] = [.auto, .preferCoreAI, .preferMLX, .appleFoundationModelOnly]
        #expect(preferences.map(\.rawValue) == ["auto", "preferCoreAI", "preferMLX", "appleFoundationModelOnly"])
        #expect(try JSONDecoder().decode([OnDeviceRuntimePreference].self, from: JSONEncoder().encode(preferences)) == preferences)
        #expect(OnDeviceRuntimePreference(rawValue: "gpu") == nil)

        let adaptive: OnDeviceStrategy = .adaptive()
        #expect(adaptive == .adaptive(preference: .adaptive, runtime: .auto))
        #expect(adaptive != .adaptive(preference: .speedFirst, runtime: .auto))
        let coreAI: OnDeviceStrategy = .coreAI(.modelIdentifier("m"))
        #expect(coreAI == .coreAI(.modelIdentifier("m")))
        #expect(coreAI != .coreAI(.bundledAsset(named: "m")))
        #expect(OnDeviceStrategy.explicitMLXSource(.huggingFace(id: "a", revision: "main")) != coreAI)
        #expect(OnDeviceStrategy.gemma(GemmaModelCatalog.defaultVariant) == .gemma(GemmaModelCatalog.defaultVariant, runtime: .auto))
    }

    @Test("OnDeviceProvider routes to the Apple model, an explicit MLX source, or fails closed when nothing fits")
    func onDeviceProviderRouting() async throws {
        // Apple Foundation Model is preferred when eligible and no other runtime is requested.
        let apple = OnDeviceProvider(strategy: .adaptive(), hardwareProfile: .macAppleSilicon, appleFoundationModelAvailable: true)
        #expect(apple.backend == .appleFoundationModel)
        #expect(apple.id == AppleFoundationModelProvider.default.id)
        #expect(apple.selectedModel == nil)
        #expect(apple.selectedGemmaVariant == nil)
        #expect(apple.hardwareProfile == .macAppleSilicon)
        // Validation errors of the routed provider surface through the facade.
        await #expect(throws: AppleFoundationModelError.emptyPrompt) {
            _ = try await apple.generate(prompt: [], tools: [], options: GenerationOptions())
        }
        await #expect(throws: AppleFoundationModelError.emptyPrompt) {
            _ = try await gcDrain(apple.stream(prompt: [], tools: [], options: GenerationOptions()))
        }

        // An empty catalog cannot satisfy an MLX request: fail closed instead of substituting a model.
        let empty = AdaptiveModelCatalog(candidates: [])
        let unavailable = OnDeviceProvider.adaptive(preference: .speedFirst, runtime: .preferMLX, catalog: empty, hardwareProfile: .macAppleSilicon)
        #expect(unavailable.backend == .unavailable)
        #expect(unavailable.selectedModel == nil)
        await #expect(throws: AdaptiveModelSelectionError.noCompatibleCandidate) {
            _ = try await unavailable.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }
        await #expect(throws: AdaptiveModelSelectionError.noCompatibleCandidate) {
            _ = try await gcDrain(unavailable.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        }
        #expect(AdaptiveModelSelectionError.noCompatibleCandidate.errorDescription == "No catalogued local model satisfies the device, runtime, and context requirements.")

        // The unified factory builds the same fail-closed provider.
        let unified = ArchonAI.adaptive(preference: .speedFirst, runtime: .preferMLX, catalog: empty, hardwareProfile: .macAppleSilicon)
        #expect((unified as? OnDeviceProvider)?.backend == .unavailable)

        // Explicit MLX sources.
        let byName = OnDeviceProvider(mlxModel: "org/custom", mlxRevision: "r1", appleFoundationModelAvailable: false)
        #expect(byName.backend == .mlx)
        #expect(byName.id == "mlx.org/custom@r1")
        #expect(OnDeviceProvider(mlxModel: "org/custom").id == "mlx.org/custom@main")
        let directory = URL(fileURLWithPath: "/nonexistent/gc-ondevice")
        let bySource = OnDeviceProvider(mlxSource: .localDirectory(directory), appleFoundationModelAvailable: false)
        #expect(bySource.backend == .mlx)
        #expect(bySource.id == "mlx./nonexistent/gc-ondevice")
        await #expect(throws: MLXLocalProviderError.emptyPrompt) {
            _ = try await bySource.generate(prompt: [], tools: [], options: GenerationOptions())
        }

        // A Gemma variant that cannot fit, or that is restricted to the Apple model, is unavailable.
        let largest = try #require(GemmaModelCatalog.allVariants.max { $0.estimatedMemoryMB < $1.estimatedMemoryMB })
        #expect(OnDeviceProvider.gemma(largest, hardwareProfile: .iPhone12Base).backend == .unavailable)
        #expect(OnDeviceProvider.gemma(GemmaModelCatalog.gemma4_e2b_4bit, runtime: .appleFoundationModelOnly, hardwareProfile: .macAppleSilicon).backend == .unavailable)
    }

    @Test("The default OnDeviceProvider resolves a backend consistent with the current hardware profile")
    func onDeviceProviderDefaults() {
        let provider = OnDeviceProvider()
        #expect(provider.hardwareProfile.platform == DeviceHardwareProfile.current.platform)
        #expect(OnDeviceProvider.default.id == provider.id)
        #expect(OnDeviceProvider.default.backend == provider.backend)
        switch provider.backend {
        case .appleFoundationModel:
            #expect(provider.id == AppleFoundationModelProvider.default.id)
            #expect(provider.selectedModel == nil)
        case .mlx:
            #expect(provider.id.hasPrefix("mlx."))
            #expect(provider.selectedModel != nil)
        case .coreAI:
            #expect(provider.id.hasPrefix("coreai."))
            #expect(provider.selectedModel != nil)
        case .unavailable:
            #expect(provider.selectedModel == nil)
        }
        #expect((ArchonAI.auto as? OnDeviceProvider)?.id == OnDeviceProvider.default.id)
    }

    // MARK: Unified factory

    @Test("ArchonAI.model maps local and first-party cloud targets to the matching concrete provider")
    func unifiedFactoryTargets() throws {
        let mlxSource: MLXModelSource = .huggingFace(id: "org/m", revision: "main")
        let mlx = try #require(ArchonAI.model(.mlxSource(mlxSource)) as? MLXLocalProvider)
        #expect(mlx.source == mlxSource)
        let variant = GemmaModelCatalog.gemma4_e4b_4bit
        #expect((ArchonAI.model(.mlx(variant: variant)) as? MLXLocalProvider)?.source == variant.asModelSource)
        #expect((ArchonAI.mlx(variant: variant) as? MLXLocalProvider)?.predictedPeakMemoryBytes == UInt64(variant.estimatedMemoryMB) * 1_048_576)

        let target: ArchonAIModel = .adaptive(preference: .speedFirst, runtime: .appleFoundationModelOnly)
        let adaptive = try #require(ArchonAI.model(target) as? OnDeviceProvider)
        #expect([OnDeviceBackend.appleFoundationModel, .unavailable].contains(adaptive.backend))

        // Regression: the unified target takes a server base URL; requests must go to /api/chat, not "/".
        let defaultOllama = try #require(ArchonAI.model(.ollama()) as? OllamaProvider)
        #expect(defaultOllama.endpoint.absoluteString == "http://localhost:11434/api/chat")
        #expect(defaultOllama.model == "gemma4:latest")
        #expect(defaultOllama.id == "ollama.gemma4:latest")
        let baseURL = try #require(URL(string: "http://127.0.0.1:9999/"))
        let ollama = try #require(ArchonAI.model(.ollama(endpoint: baseURL, model: "phi")) as? OllamaProvider)
        #expect(ollama.endpoint.absoluteString == "http://127.0.0.1:9999/api/chat")
        #expect(ollama.id == "ollama.phi")
        let explicitURL = try #require(URL(string: "http://127.0.0.1:9999/proxy/chat"))
        #expect((ArchonAI.model(.ollama(endpoint: explicitURL)) as? OllamaProvider)?.endpoint == explicitURL)

        let custom = GCFixedLLM(text: "x")
        let passthrough = ArchonAI.model(.custom(custom))
        #expect(passthrough.id == "gc.fixed")
        #expect(passthrough.capabilities.maxContextTokens == 321)
        #expect(passthrough.capabilities.supportsVision)

        #expect(ArchonAI.gemini(apiKey: "k").id == GoogleGeminiProvider(apiKey: "k", model: "gemini-2.5-flash").id)
        #expect(ArchonAI.gemini(apiKey: "k", model: "g2").id == GoogleGeminiProvider(apiKey: "k", model: "g2").id)
        #expect(ArchonAI.gemini(apiKey: "k") is GoogleGeminiProvider)
        #expect(ArchonAI.claude(apiKey: "k").id == AnthropicProvider(apiKey: "k", model: "claude-3-7-sonnet-20250219").id)
        #expect(ArchonAI.claude(apiKey: "k", model: "c2") is AnthropicProvider)
        #expect(ArchonAI.openAI(apiKey: "k").id == OpenAIProvider(apiKey: "k", model: "gpt-4o").id)
        #expect(ArchonAI.openAI(apiKey: "k", model: "o2").id == OpenAIProvider(apiKey: "k", model: "o2").id)
        #expect(ArchonAI.openAI(apiKey: "k") is OpenAIProvider)
    }

    // MARK: LLMProvider helpers

    @Test("generateStructuredOutput decodes plain, fenced and embedded JSON and rejects everything else")
    func structuredOutputDecoding() async throws {
        let expected = GCODPayload(name: "n", value: 4)
        for text in [
            #"{"name":"n","value":4}"#,
            "```json\n{\"name\":\"n\",\"value\":4}\n```",
            #"Sure, here it is: {"name":"n","value":4} Hope that helps."#
        ] {
            let decoded = try await GCFixedLLM(text: text).generateStructuredOutput(prompt: "p", responseSchema: GCODPayload.self)
            #expect(decoded == expected, "input \(text)")
        }
        for text in ["", "not json", #"{"name":"n"}"#] {
            await #expect(throws: GraphError.stateDeserializationFailed("Structured provider returned invalid JSON.")) {
                _ = try await GCFixedLLM(text: text).generateStructuredOutput(prompt: "p", responseSchema: GCODPayload.self)
            }
        }
    }

    @Test("GenerationOptions, ModelCapabilities, ModelResponseChunk and ProviderCostBreakdown keep the values they were given")
    func providerValueTypes() throws {
        let defaults = GenerationOptions()
        #expect(defaults.topP == 1.0)
        #expect(defaults.maxTokens == nil || defaults.maxTokens! > 0)
        var options = GenerationOptions(temperature: 0.1, topP: 0.5, maxTokens: 64)
        #expect(options.topP == 0.5)
        #expect(options.maxTokens == 64)
        options.topP = nil
        options.maxTokens = 8
        let decoded = try JSONDecoder().decode(GenerationOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded.topP == nil)
        #expect(decoded.maxTokens == 8)
        #expect(decoded == options)

        #expect(ModelCapabilities(supportsVision: true).supportsVision)
        #expect(ModelCapabilities(supportsVision: false).supportsVision == false)

        let toolChunk = ToolCallChunk(index: 0, id: "c1", name: "t", argumentsDelta: "{}")
        let chunk = ModelResponseChunk(toolCallChunks: [toolChunk])
        #expect(chunk.toolCallChunks == [toolChunk])
        #expect(chunk.deltaText == nil)
        #expect(chunk.isFinished == false)
        #expect(ModelResponseChunk(deltaText: "a").toolCallChunks == nil)
        #expect(try JSONDecoder().decode(ModelResponseChunk.self, from: JSONEncoder().encode(chunk)) == chunk)

        var breakdown = ProviderCostBreakdown(providerId: "p", totalCalls: 1, promptTokens: 10, completionTokens: 5, totalTokens: 15, totalCostUSD: 0.5)
        #expect(breakdown.promptTokens == 10)
        #expect(breakdown.completionTokens == 5)
        breakdown.promptTokens += 2
        breakdown.completionTokens += 3
        #expect(breakdown.promptTokens == 12)
        #expect(breakdown.completionTokens == 8)
        #expect(breakdown.id == "p")
    }

    // MARK: Tools

    @Test("Built-in tool definitions publish their wire name and required parameters")
    func builtInToolDefinitions() throws {
        func required(_ definition: ToolDefinition) -> [String] {
            ((OpenAIProvider.jsonCompatible(definition.parametersJSONSchema) as? [String: Any])?["required"] as? [String]) ?? []
        }
        func propertyNames(_ definition: ToolDefinition) -> Set<String> {
            Set(((OpenAIProvider.jsonCompatible(definition.parametersJSONSchema) as? [String: Any])?["properties"] as? [String: Any] ?? [:]).keys)
        }
        #expect(CalendarTool().definition.name == "calendar")
        #expect(RemindersTool().definition.name == "reminders")
        #expect(NotesTool().definition.name == "notes")
        #expect(ContactsTool().definition.name == "contacts")
        #expect(MailTool().definition.name == "mail")
        #expect(FilesTool().definition.name == "files")
        #expect(MapsTool().definition.name == "maps")
        #expect(SystemControlTool().definition.name == "systemControl")
        #expect(TimerTool().definition.name == "timer")
        #expect(FileSystemTool().definition.name == "fileSystem")
        for definition in [CalendarTool().definition, RemindersTool().definition, NotesTool().definition, ContactsTool().definition, MailTool().definition, FilesTool().definition, MapsTool().definition, SystemControlTool().definition, TimerTool().definition, FileSystemTool().definition] {
            #expect(!definition.description.isEmpty)
            #expect(OpenAIProvider.jsonCompatible(definition.parametersJSONSchema["type"] as Any) as? String == "object", "\(definition.name)")
            #expect(Set(required(definition)).isSubset(of: propertyNames(definition)), "\(definition.name)")
        }

        let memorySearch = MemorySearchTool().definition
        #expect(memorySearch.name == "memorySearch")
        #expect(required(memorySearch) == ["query"])
        #expect(propertyNames(memorySearch) == ["query", "userId", "limit"])
        let memoryStore = MemoryStoreTool().definition
        #expect(memoryStore.name == "memoryStore")
        #expect(Set(required(memoryStore)).isSubset(of: propertyNames(memoryStore)))
        let coreMemory = CoreMemoryTool().definition
        #expect(coreMemory.name == "coreMemory")
        #expect(required(coreMemory) == ["action", "blockName"])
        let webContents = WebContentsTool().definition
        #expect(webContents.name == "webContents")
        #expect(required(webContents) == ["url"])
        let research = DeepResearchAgentTool().definition
        #expect(research.name == "deepResearch")
        #expect(required(research) == ["query"])
        #expect(propertyNames(research) == ["query", "maxDepth", "maxPages"])
    }

    @Test("Memory and search tools fail closed when unconfigured and honour injected handlers and mocks")
    func memoryAndSearchToolBehaviour() async throws {
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "memorySearch", errorDescription: "No persistent memory search provider has been configured.")) {
            _ = try await MemorySearchTool().call(argumentsJSON: #"{"query":"x"}"#)
        }
        let memories = MemorySearchTool(mockMemories: ["Likes tea", "Lives in Paris", "Likes TEA cakes"])
        #expect(try await memories.call(argumentsJSON: #"{"query":"tea"}"#) == "Likes tea\n- Likes TEA cakes")
        #expect(try await memories.call(argumentsJSON: #"{"query":"tea","limit":1}"#) == "Likes tea")
        // No match falls back to every memory rather than inventing one.
        #expect(try await memories.call(argumentsJSON: #"{"query":"zzz","limit":2}"#) == "Likes tea\n- Lives in Paris")
        #expect(try await MemorySearchTool(mockMemories: []).call(argumentsJSON: #"{"query":"q"}"#) == "No relevant memories found for query: 'q'.")
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "memorySearch", errorDescription: "Missing or invalid 'query' parameter.")) {
            _ = try await memories.call(argumentsJSON: "{}")
        }

        let coreMemory = CoreMemoryTool(handler: { action, block, content in "\(action)|\(block)|\(content ?? "nil")" })
        #expect(try await coreMemory.call(argumentsJSON: #"{"action":"set","blockName":"persona","content":"calm"}"#) == "set|persona|calm")
        #expect(try await coreMemory.call(argumentsJSON: #"{"action":"get","blockName":"persona"}"#) == "get|persona|nil")
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "coreMemory", errorDescription: "Missing 'action' or 'blockName'.")) {
            _ = try await coreMemory.call(argumentsJSON: #"{"action":"get"}"#)
        }

        let pages = WebContentsTool(mockPages: ["https://a.example": "Page A"])
        #expect(try await pages.call(argumentsJSON: #"{"url":"https://a.example"}"#) == "Page A")
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "webContents", errorDescription: "No mock page is registered for 'https://b.example'.")) {
            _ = try await pages.call(argumentsJSON: #"{"url":"https://b.example"}"#)
        }
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "webContents", errorDescription: "No web contents provider has been configured.")) {
            _ = try await WebContentsTool().call(argumentsJSON: #"{"url":"https://a.example"}"#)
        }

        // Web-derived output is tagged untrusted; ordinary host tools keep the default tool provenance.
        #expect(WebContentsTool().outputProvenance == .untrustedExternal)
        #expect(DeepResearchAgentTool().outputProvenance == .untrustedExternal)
        #expect(GCPlainTool().outputProvenance == .tool)
        let erased: any Tool = WebContentsTool()
        #expect(erased.outputProvenance == .untrustedExternal)
    }

    @Test("Ecosystem capability groups register exactly their tools, and custom tools replace the defaults")
    func ecosystemCapabilityRegistration() async throws {
        func names(_ registry: ToolRegistry) -> Set<String> { Set(registry.definitions().map(\.name)) }

        let memory = ToolRegistry()
        memory.registerMemoryCapabilities()
        #expect(names(memory) == ["memorySearch", "memoryStore", "coreMemory"])
        let customMemory = ToolRegistry()
        customMemory.registerMemoryCapabilities(searchTool: MemorySearchTool(mockMemories: ["fact"]), storeTool: MemoryStoreTool(), coreMemoryTool: CoreMemoryTool())
        let search = try #require(customMemory.tool(named: "memorySearch"))
        #expect(try await search.call(argumentsJSON: #"{"query":"fact"}"#) == "fact")

        let sandbox = ToolRegistry()
        sandbox.registerSandboxCapabilities()
        #expect(names(sandbox) == Set([SandboxRenderTool().definition.name, SandboxPatchTool().definition.name, SandboxInspectDOMTool().definition.name]))
        #expect(names(sandbox).count == 3)
        let customSandbox = ToolRegistry()
        customSandbox.registerSandboxCapabilities(renderTool: GCPlainTool(), patchTool: SandboxPatchTool(), inspectDOMTool: SandboxInspectDOMTool())
        #expect(names(customSandbox).contains("gcPlain"))
        #expect(!names(customSandbox).contains(SandboxRenderTool().definition.name))

        let web = ToolRegistry()
        web.registerSearchCapabilities()
        #expect(names(web) == ["webSearch", "webContents", "deepResearch"])
        let customWeb = ToolRegistry()
        customWeb.registerSearchCapabilities(searchTool: WebSearchTool(), contentsTool: WebContentsTool(mockPages: ["u": "body"]), researchTool: DeepResearchAgentTool())
        let contents = try #require(customWeb.tool(named: "webContents"))
        #expect(try await contents.call(argumentsJSON: #"{"url":"u"}"#) == "body")

        let apple = ToolRegistry()
        apple.registerApplePlatformCapabilities()
        #expect(names(apple) == ["calendar", "reminders", "notes", "contacts", "mail", "files", "maps", "systemControl", "timer"])
        let explicit = ToolRegistry()
        explicit.registerApplePlatformCapabilities(services: UnavailableApplePlatformServices())
        #expect(names(explicit) == names(apple))
    }

    @Test("MCPToolSchema validates arguments against its input schema and MCPServerBridge exposes its registry")
    func mcpSchemaAndBridge() throws {
        let schema = MCPToolSchema(name: "lookup", description: "Looks things up", inputSchema: [
            "type": AnySendable("object"),
            "properties": AnySendable(["q": AnySendable(["type": AnySendable("string")])]),
            "required": AnySendable([AnySendable("q")])
        ])
        #expect(schema.id == "lookup")
        try schema.validate(argumentsJSON: #"{"q":"swift"}"#)
        #expect(throws: (any Error).self) { try schema.validate(argumentsJSON: "{}") }
        #expect(throws: (any Error).self) { try schema.validate(argumentsJSON: "not json") }
        // The schema-level check is the same contract ToolDefinition enforces.
        let definition = ToolDefinition(name: schema.name, description: schema.description, parametersJSONSchema: schema.inputSchema)
        #expect(throws: (any Error).self) { try definition.validate(argumentsJSON: "{}") }

        _ = MCPToolAdapter()
        #expect(MCPToolAdapter.toMCPSchema(tool: GCPlainTool()).name == "gcPlain")

        let registry = ToolRegistry()
        #expect(registry.register(GCPlainTool()))
        let bridge = MCPServerBridge(registry: registry)
        #expect(bridge.registry === registry)
        #expect(bridge.listTools().map(\.name) == ["gcPlain"])
    }

    // MARK: Realtime

    @Test("VoiceActivityDetector.rms and isInSpeech follow the energy of the ingested audio")
    func voiceActivityEnergyAndState() {
        #expect(VoiceActivityDetector.rms([]) == 0)
        #expect(VoiceActivityDetector.rms([0, 0, 0]) == 0)
        #expect(VoiceActivityDetector.rms([3, 4, 3, 4]) == Float(12.5).squareRoot())
        #expect(VoiceActivityDetector.rms([-0.5, 0.5]) == 0.5)

        let policy = RealtimeTurnPolicy()
        var detector = VoiceActivityDetector(policy: policy)
        #expect(detector.isInSpeech == false)
        let loud = [Float](repeating: max(policy.vadEnergyThreshold * 4, 0.5), count: 160)
        let quiet = [Float](repeating: 0, count: 160)
        var started = false
        for _ in 0..<200 where !started {
            if detector.ingest(samples: loud, chunkMs: 100) == .speechStarted { started = true }
        }
        #expect(started)
        #expect(detector.isInSpeech)
        var ended = false
        for _ in 0..<200 where !ended {
            if case .speechEnded = detector.ingest(samples: quiet, chunkMs: 100) { ended = true }
        }
        #expect(ended)
        #expect(detector.isInSpeech == false)
    }

    // MARK: View model

    @MainActor
    @Test("AgentViewModel tracks the running node, keeps its thread id, and cancel() stops execution and logs it")
    func agentViewModelLifecycle() async throws {
        let builder = GraphBuilder<GCODState>()
        builder.addNode("bump") { state in
            var next = state
            next.count += 1
            return next
        }
        builder.setEntryPoint("bump")
        builder.addEdge(from: "bump", to: EndNode.id)
        let graph = try builder.compile()

        let model = AgentViewModel(graph: graph, initialState: GCODState(count: 4), threadId: "gc-thread")
        #expect(model.threadId == "gc-thread")
        #expect(model.currentNodeId == "")
        #expect(model.checkpoints.isEmpty)
        #expect(AgentViewModel(graph: graph).threadId != AgentViewModel(graph: graph).threadId)

        await model.start().value
        #expect(model.state.count == 5)
        #expect(model.isExecuting == false)
        #expect(model.currentNodeId == EndNode.id)
        #expect(model.executionLog.contains("Step 1: Running node 'bump'...") || model.executionLog.contains { $0.contains("Running node 'bump'") })

        let record = CheckpointRecord(threadId: "gc-thread", nodeId: "bump", stepIndex: 1, state: model.state)
        model.checkpoints = [record]
        #expect(model.checkpoints.map(\.checkpointId) == [record.checkpointId])

        let task = model.start()
        model.cancel()
        #expect(model.isExecuting == false)
        #expect(model.executionLog.last == "Execution cancelled by user.")
        await task.value
        // The cancelled run must not flip the model back into the executing state.
        #expect(model.isExecuting == false)
    }
}
