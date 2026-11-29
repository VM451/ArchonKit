import Foundation
import ArchonAgent
import ArchonCore
import ArchonModels
import Testing
@testable import ArchonInference

private func roomyDevice(thermal: ArchonThermalState = .nominal) -> ArchonDeviceCapabilities {
    ArchonDeviceCapabilities(
        platform: .iOS,
        osVersion: ArchonOSVersion(major: 27),
        physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
        availableMemoryBytes: 8 * 1024 * 1024 * 1024,
        processorCount: 8,
        deviceArchitecture: "arm64",
        supportsAppleFoundationModels: false,
        supportsCoreAI: true,
        thermalState: thermal
    )
}

private func makeProvider(
    _ url: URL,
    backend: VerificationBackend,
    configuration: LlamaConfiguration = .standard,
    peak: UInt64? = 1_000,
    budget: UInt64 = 10_000_000
) -> LlamaLocalProvider {
    LlamaLocalProvider(
        source: .localFile(url),
        configuration: configuration,
        predictedPeakMemoryBytes: peak,
        backend: backend,
        memoryBudgetProvider: { budget }
    )
}

@Suite("ArchonInference verification: provider lifecycle, concurrency, cancellation")
struct LlamaVerificationProviderTests {
    @Test("Public initializers derive id, source, and capabilities from configuration")
    func providerIdentityAndCapabilities() {
        let url = URL(fileURLWithPath: "/models/qwen.gguf")
        let provider = LlamaLocalProvider(modelURL: url)
        #expect(provider.id == "llama./models/qwen.gguf")
        #expect(provider.source == .localFile(url))
        #expect(provider.configuration == .standard)
        #expect(provider.predictedPeakMemoryBytes == nil)
        #expect(provider.capabilities == ModelCapabilities(
            supportsStreaming: true,
            supportsToolCalling: true,
            supportsVision: false,
            supportsJSONSchema: true,
            maxContextTokens: 4096,
            isOnDevice: true
        ))

        let noGrammar = LlamaLocalProvider(
            modelURL: url,
            configuration: LlamaConfiguration(contextLength: 2048, batchSize: 256, jsonGrammarEnabled: false),
            predictedPeakMemoryBytes: 123
        )
        #expect(!noGrammar.capabilities.supportsJSONSchema)
        #expect(noGrammar.capabilities.maxContextTokens == 2048)
        #expect(noGrammar.predictedPeakMemoryBytes == 123)

        let custom = ModelCapabilities(supportsToolCalling: false, maxContextTokens: 512, isOnDevice: true)
        let shard2 = URL(fileURLWithPath: "/models/qwen-2.gguf")
        let split = LlamaLocalProvider(source: .splitLocalFiles([url, shard2]), capabilities: custom)
        #expect(split.capabilities == custom)
        #expect(split.id == "llama./models/qwen.gguf#shards(2)")
        #expect(split.source.fileURLs == [url, shard2])
    }

    @Test("inspectMetadata and predictedPeakMemory read the real GGUF header without loading")
    func inspectAndPredictWithoutLoading() throws {
        let url = try writeVerificationGGUF(blockCount: 2, headCountKV: 2, embeddingLength: 256, headCount: 4)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend()
        let provider = makeProvider(url, backend: backend, configuration: .memoryConstrained, peak: nil)
        let metadata = try provider.inspectMetadata()
        #expect(metadata.architecture == "llama")
        #expect(try provider.predictedPeakMemory() == metadata.estimatedMemory(contextLength: 2048))
        #expect(try provider.predictedPeakMemory().kvCacheBytes == 1_024 * 2048)
        #expect(backend.counters.loads == 0)

        let missing = LlamaLocalProvider(modelURL: url.deletingLastPathComponent().appendingPathComponent("nope.gguf"))
        #expect(throws: LlamaProviderError.self) { try missing.predictedPeakMemory() }
    }

    @Test("prepare caches one session, deduplicates concurrent loads, and reloads after unload")
    func prepareCachingAndConcurrentDedup() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(uninterruptibleLoadDelay: 0.2)
        let provider = makeProvider(url, backend: backend)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask { try await provider.prepare() }
            }
            try await group.waitForAll()
        }
        #expect(backend.counters.loads == 1)
        try await provider.prepare()
        #expect(backend.counters.loads == 1)

        await provider.unload()
        #expect(backend.counters.sessionUnloads == 1)
        await provider.unload()
        #expect(backend.counters.sessionUnloads == 1)

        try await provider.prepare()
        #expect(backend.counters.loads == 2)
        await provider.unload()
        #expect(backend.counters.sessionUnloads == 2)
    }

    @Test("Memory gate: peak equal to budget loads, one byte over fails, zero estimate fails closed")
    func memoryGateBoundaries() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let exact = VerificationBackend()
        try await makeProvider(url, backend: exact, peak: 5_000, budget: 5_000).prepare()
        #expect(exact.counters.loads == 1)

        let over = VerificationBackend()
        await #expect(throws: LlamaProviderError.insufficientMemory(predictedPeakBytes: 5_001, availableBudgetBytes: 5_000)) {
            try await makeProvider(url, backend: over, peak: 5_001, budget: 5_000).prepare()
        }
        #expect(over.counters.loads == 0)

        let zero = VerificationBackend()
        await #expect(throws: LlamaProviderError.memoryEstimateUnavailable) {
            try await makeProvider(url, backend: zero, peak: 0).prepare()
        }
        #expect(zero.counters.loads == 0)

        // Without an explicit peak the GGUF-derived estimate (>= 256 MiB floors) is enforced.
        let derived = VerificationBackend()
        await #expect(throws: LlamaProviderError.self) {
            try await makeProvider(url, backend: derived, peak: nil, budget: 100_000_000).prepare()
        }
        #expect(derived.counters.loads == 0)
    }

    @Test("Backend load failures propagate unchanged and leave no cached session")
    func backendFailurePropagates() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(loadFailure: .modelLoadFailed("corrupt tensors"))
        let provider = makeProvider(url, backend: backend)
        await #expect(throws: LlamaProviderError.modelLoadFailed("corrupt tensors")) {
            try await provider.prepare()
        }
        await #expect(throws: LlamaProviderError.modelLoadFailed("corrupt tensors")) {
            _ = try await provider.generate(prompt: [.user("hi")])
        }
    }

    @Test("generate returns joined text, stop finish reason, and backend token usage")
    func generateReportsUsage() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(chunks: ["Hello", " world", "!"], promptTokens: 11)
        let provider = makeProvider(url, backend: backend)
        let response = try await provider.generate(prompt: [.system("Be brief."), .user("Greet")])
        #expect(response.text == "Hello world!")
        #expect(response.finishReason == "stop")
        #expect(response.toolCalls.isEmpty)
        #expect(response.usage?.promptTokens == 11)
        #expect(response.usage?.completionTokens == 3)
        #expect(response.usage?.totalTokens == 14)

        var deltas: [String] = []
        for try await chunk in provider.stream(prompt: [.user("Greet")], tools: [], options: GenerationOptions()) {
            if let text = chunk.deltaText { deltas.append(text) }
        }
        #expect(deltas == ["Hello", " world", "!"])
        #expect(backend.counters.loads == 1)
    }

    @Test("stream surfaces validation errors as stream failures before touching the backend")
    func streamValidationErrors() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend()
        let provider = makeProvider(url, backend: backend)
        await #expect(throws: LlamaProviderError.emptyPrompt) {
            for try await _ in provider.stream(prompt: [], tools: [], options: GenerationOptions()) {}
        }
        await #expect(throws: LlamaProviderError.self) {
            for try await _ in provider.stream(
                prompt: [.user("hi")],
                tools: [],
                options: GenerationOptions(maxTokens: 0)
            ) {}
        }
        #expect(backend.counters.loads == 0)
        #expect(backend.counters.requests == 0)
    }

    @Test("Concurrent generate calls are serialized onto the single llama context")
    func concurrentGenerationsSerialize() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(chunks: ["a", "b", "c"], delayPerChunk: .milliseconds(20))
        let provider = makeProvider(url, backend: backend)
        let texts = try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<4 {
                group.addTask { try await provider.generate(prompt: [.user("req \(index)")]).text }
            }
            var collected: [String] = []
            for try await text in group { collected.append(text) }
            return collected
        }
        #expect(texts == Array(repeating: "abc", count: 4))
        #expect(backend.counters.requests == 4)
        #expect(backend.counters.maxConcurrentGenerations == 1)
        #expect(backend.counters.loads == 1)
    }

    @Test("Regression: unload() during an in-flight load releases the late session instead of caching it")
    func unloadDuringInFlightLoadDoesNotResurrectSession() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(uninterruptibleLoadDelay: 0.4)
        let provider = makeProvider(url, backend: backend)

        let prepareTask = Task { try await provider.prepare() }
        try await Task.sleep(for: .milliseconds(100))
        await provider.unload()
        let outcome = await measureOutcome { try await prepareTask.value }

        #expect(outcome.error is CancellationError)
        #expect(backend.counters.loads == 1)
        #expect(backend.counters.sessionUnloads == 1, "late-arriving session must be unloaded, not cached")

        try await provider.prepare()
        #expect(backend.counters.loads == 2)
        await provider.unload()
        #expect(backend.counters.sessionUnloads == 2)
    }

    @Test("Regression: a stream cancelled while queued never executes on the backend")
    func cancelledQueuedStreamNeverRuns() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(chunks: Array(repeating: "t", count: 10), delayPerChunk: .milliseconds(40))
        let provider = makeProvider(url, backend: backend)

        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let first = Task { () -> Int in
            var count = 0
            for try await chunk in provider.stream(prompt: [.user("first")], tools: [], options: GenerationOptions()) {
                guard let delta = chunk.deltaText, !delta.isEmpty else { continue }
                count += 1
                if count == 1 { startedContinuation.yield() }
            }
            return count
        }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()

        let second = Task {
            for try await _ in provider.stream(prompt: [.user("second")], tools: [], options: GenerationOptions()) {}
        }
        try await Task.sleep(for: .milliseconds(60))
        second.cancel()
        let secondOutcome = await measureOutcome { try await second.value }
        #expect(secondOutcome.elapsed < .seconds(1))

        #expect(try await first.value == 10)
        try await Task.sleep(for: .milliseconds(200))
        #expect(backend.counters.requests == 1, "cancelled queued request must not reach the llama context")

        // The generation slot is free again.
        let response = try await provider.generate(prompt: [.user("third")])
        #expect(response.text == String(repeating: "t", count: 10))
        #expect(backend.counters.requests == 2)
        #expect(backend.counters.maxConcurrentGenerations == 1)
    }

    @Test("Regression: cancelling generate mid-stream throws CancellationError instead of a partial response")
    func cancelledGenerateThrows() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(chunks: Array(repeating: "x", count: 30), delayPerChunk: .milliseconds(30))
        let provider = makeProvider(url, backend: backend)

        let task = Task { try await provider.generate(prompt: [.user("long")]) }
        try await Task.sleep(for: .milliseconds(150))
        task.cancel()
        switch await task.result {
        case .success(let response):
            Issue.record("cancelled generate returned a partial response: \(response.text.count) chars")
        case .failure(let error):
            #expect(error is CancellationError)
        }
    }

    @Test("Platform contract: the native backend fails closed with a typed error on this slice")
    func nativeBackendPlatformContract() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        // Public initializer => real LlamaNativeBackend; explicit tiny peak bypasses the device budget gate.
        let provider = LlamaLocalProvider(modelURL: url, predictedPeakMemoryBytes: 1)
        #if canImport(llama)
        // A header-only GGUF has no tensors, so llama.cpp must refuse it rather than crash.
        await #expect(throws: LlamaProviderError.self) { try await provider.prepare() }
        #else
        await #expect(throws: LlamaProviderError.unavailableOnPlatform) { try await provider.prepare() }
        await #expect(throws: LlamaProviderError.unavailableOnPlatform) {
            _ = try await provider.generate(prompt: [.user("hi")])
        }
        #endif
    }
}

@Suite("ArchonInference verification: LlamaModelManager and LlamaModelRuntimeAdapter")
struct LlamaVerificationManagerTests {
    @Test("Unregistered IDs report .unregistered and typed errors for load/switch")
    func managerUnregistered() async {
        let manager = LlamaModelManager(backend: VerificationBackend())
        #expect(await manager.state(for: "ghost") == .unregistered)
        #expect(await manager.provider(for: "ghost") == nil)
        await #expect(throws: LlamaProviderError.modelNotRegistered("ghost")) {
            try await manager.load(modelID: "ghost", on: roomyDevice())
        }
        await #expect(throws: LlamaProviderError.modelNotRegistered("ghost")) {
            try await manager.switchTo(modelID: "ghost", on: roomyDevice())
        }
        await manager.unload(modelID: "ghost")
        #expect(await manager.state(for: "ghost") == .unregistered)
        #expect(await manager.loadedModelIDs().isEmpty)
        #expect(await manager.loadedMemoryBytes() == 0)

        let publicManager = LlamaModelManager()
        #expect(await publicManager.state(for: "x") == .unregistered)
    }

    @Test("LlamaRegisteredModel derives capabilities from configuration unless overridden")
    func registeredModelDefaults() {
        let url = URL(fileURLWithPath: "/m/a.gguf")
        let model = LlamaRegisteredModel(id: "a", source: .localFile(url))
        #expect(model.id == "a")
        #expect(model.configuration == .standard)
        #expect(model.predictedPeakMemoryBytes == nil)
        #expect(model.capabilities.maxContextTokens == 4096)
        #expect(model.capabilities.supportsJSONSchema)
        #expect(model.capabilities.isOnDevice)
        let custom = ModelCapabilities(supportsToolCalling: false, maxContextTokens: 1024, isOnDevice: true)
        let overridden = LlamaRegisteredModel(
            id: "b",
            source: .localFile(url),
            configuration: .memoryConstrained,
            capabilities: custom,
            predictedPeakMemoryBytes: 42
        )
        #expect(overridden.capabilities == custom)
        #expect(overridden.predictedPeakMemoryBytes == 42)
        #expect(overridden != model)
        let states: [LlamaManagedModelState] = [.unregistered, .registered, .warming, .ready, .cancelled, .failed, .unloaded]
        #expect(states.map(\.rawValue) == ["unregistered", "registered", "warming", "ready", "cancelled", "failed", "unloaded"])
        #expect(states.allSatisfy { LlamaManagedModelState(rawValue: $0.rawValue) == $0 })
    }

    @Test("State machine: registered -> ready -> unloaded, failed on backend error, validation errors keep registered")
    func managerStateTransitions() async throws {
        let dir = try writeVerificationGGUF(named: "a.gguf").deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try writeVerificationGGUF(named: "b.gguf", in: dir)
        let backend = VerificationBackend()
        let manager = LlamaModelManager(backend: backend)
        await manager.register(LlamaRegisteredModel(id: "a", source: .localFile(dir.appendingPathComponent("a.gguf")), predictedPeakMemoryBytes: 1_000))
        await manager.register(LlamaRegisteredModel(id: "b", source: .localFile(dir.appendingPathComponent("b.gguf")), predictedPeakMemoryBytes: 2_500))
        #expect(await manager.state(for: "a") == .registered)

        try await manager.load(modelID: "a", on: roomyDevice())
        try await manager.load(modelID: "a", on: roomyDevice())
        try await manager.load(modelID: "b", on: roomyDevice())
        #expect(backend.counters.loads == 2)
        #expect(await manager.loadedModelIDs() == ["a", "b"])
        #expect(await manager.loadedMemoryBytes() == 3_500)
        let providerA = try #require(await manager.provider(for: "a"))
        #expect(providerA.predictedPeakMemoryBytes == 1_000)
        #expect(try await providerA.generate(prompt: [.user("hi")]).text == "Hello world")

        // Re-registering a ready model keeps its lifecycle state.
        await manager.register(LlamaRegisteredModel(id: "a", source: .localFile(dir.appendingPathComponent("a.gguf")), predictedPeakMemoryBytes: 1_000))
        #expect(await manager.state(for: "a") == .ready)

        await manager.unload(modelID: "a")
        #expect(await manager.state(for: "a") == .unloaded)
        #expect(await manager.provider(for: "a") == nil)
        #expect(await manager.loadedMemoryBytes() == 2_500)

        await manager.unloadAll()
        #expect(await manager.loadedModelIDs().isEmpty)
        #expect(await manager.state(for: "b") == .unloaded)
        #expect(backend.counters.sessionUnloads == 2)

        let failing = LlamaModelManager(backend: VerificationBackend(loadFailure: .modelLoadFailed("boom")))
        await failing.register(LlamaRegisteredModel(id: "a", source: .localFile(dir.appendingPathComponent("a.gguf")), predictedPeakMemoryBytes: 1_000))
        await #expect(throws: LlamaProviderError.modelLoadFailed("boom")) {
            try await failing.load(modelID: "a", on: roomyDevice())
        }
        #expect(await failing.state(for: "a") == .failed)
        #expect(await failing.provider(for: "a") == nil)

        await failing.register(LlamaRegisteredModel(id: "missing", source: .localFile(dir.appendingPathComponent("zzz.gguf")), predictedPeakMemoryBytes: 1))
        await #expect(throws: LlamaProviderError.self) {
            try await failing.load(modelID: "missing", on: roomyDevice())
        }
        #expect(await failing.state(for: "missing") == .registered)

        await failing.register(LlamaRegisteredModel(
            id: "badcfg",
            source: .localFile(dir.appendingPathComponent("a.gguf")),
            configuration: LlamaConfiguration(contextLength: 64, batchSize: 32)
        ))
        await #expect(throws: LlamaProviderError.invalidConfiguration("contextLength must be within 128...1048576.")) {
            try await failing.load(modelID: "badcfg", on: roomyDevice())
        }
        #expect(await failing.state(for: "badcfg") == .registered)
    }

    @Test("Thermal critical blocks loads; budget equal to remaining capacity is accepted")
    func managerThermalAndBudgetBoundaries() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let device = roomyDevice()
        let budget = device.recommendedModelMemoryBytes
        #expect(budget > 0)
        let manager = LlamaModelManager(backend: VerificationBackend())
        await manager.register(LlamaRegisteredModel(id: "fit", source: .localFile(url), predictedPeakMemoryBytes: budget))
        await manager.register(LlamaRegisteredModel(id: "over", source: .localFile(url), predictedPeakMemoryBytes: budget + 1))

        await #expect(throws: LlamaProviderError.insufficientMemory(predictedPeakBytes: budget, availableBudgetBytes: 0)) {
            try await manager.load(modelID: "fit", on: roomyDevice(thermal: .critical))
        }
        #expect(await manager.state(for: "fit") == .registered)

        await #expect(throws: LlamaProviderError.insufficientMemory(predictedPeakBytes: budget + 1, availableBudgetBytes: budget)) {
            try await manager.load(modelID: "over", on: device)
        }
        try await manager.load(modelID: "fit", on: roomyDevice(thermal: .fair))
        #expect(await manager.state(for: "fit") == .ready)
        #expect(await manager.loadedMemoryBytes() == budget)
    }

    @Test("Concurrent loads of one model share a single backend load")
    func managerConcurrentLoadDedup() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(uninterruptibleLoadDelay: 0.2)
        let manager = LlamaModelManager(backend: backend)
        await manager.register(LlamaRegisteredModel(id: "m", source: .localFile(url), predictedPeakMemoryBytes: 1_000))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask { try await manager.load(modelID: "m", on: roomyDevice()) }
            }
            try await group.waitForAll()
        }
        #expect(backend.counters.loads == 1)
        #expect(await manager.state(for: "m") == .ready)
    }

    @Test("Unloading a warming model cancels the load and releases the session")
    func managerUnloadWhileWarming() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend(uninterruptibleLoadDelay: 0.4)
        let manager = LlamaModelManager(backend: backend)
        await manager.register(LlamaRegisteredModel(id: "m", source: .localFile(url), predictedPeakMemoryBytes: 1_000))
        let loadTask = Task { try await manager.load(modelID: "m", on: roomyDevice()) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await manager.state(for: "m") == .warming)
        await manager.unload(modelID: "m")
        let outcome = await measureOutcome { try await loadTask.value }
        #expect(outcome.error is CancellationError)
        #expect(await manager.state(for: "m") == .cancelled)
        #expect(await manager.loadedModelIDs().isEmpty)
        #expect(await manager.provider(for: "m") == nil)
        #expect(backend.counters.sessionUnloads == backend.counters.loads)
    }

    @Test("Memory pressure: .normal is a no-op, .warning and .critical unload everything")
    func managerMemoryPressure() async throws {
        let url = try writeVerificationGGUF()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backend = VerificationBackend()
        let manager = LlamaModelManager(backend: backend)
        await manager.register(LlamaRegisteredModel(id: "m", source: .localFile(url), predictedPeakMemoryBytes: 1_000))
        try await manager.load(modelID: "m", on: roomyDevice())
        await manager.handleMemoryPressure(.normal)
        #expect(await manager.loadedModelIDs() == ["m"])
        await manager.handleMemoryPressure(.warning)
        #expect(await manager.loadedModelIDs().isEmpty)
        #expect(await manager.state(for: "m") == .unloaded)
        #expect(backend.counters.sessionUnloads == 1)

        try await manager.switchTo(modelID: "m", on: roomyDevice())
        #expect(await manager.state(for: "m") == .ready)
        await manager.handleMemoryPressure(.critical)
        #expect(await manager.loadedMemoryBytes() == 0)
        #expect(backend.counters.sessionUnloads == 2)
    }

    @Test("Runtime adapter resolves the first sorted .gguf in a directory, reuses providers, and rejects bad artifacts")
    func runtimeAdapterResolution() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("archon-inference-adapter-\(UUID().uuidString)", isDirectory: true)
        let weights = root.appendingPathComponent("weights", isDirectory: true)
        try FileManager.default.createDirectory(at: weights, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try writeVerificationGGUF(named: "b.gguf", in: weights)
        _ = try writeVerificationGGUF(named: "a.gguf", in: weights)
        try Data("notes".utf8).write(to: weights.appendingPathComponent("README.txt"))

        func installed(_ id: String, at directory: URL, format: ArchonModelFormat = .gguf, memory: Int64? = 2_000) -> InstalledModel {
            let variant = ModelVariant(
                id: id,
                name: id,
                modelID: "example/\(id)",
                source: .localImport,
                format: format,
                runtime: .unknown,
                estimatedMemoryBytes: memory
            )
            return InstalledModel(id: id, directoryURL: directory, manifest: ArchonModelManifest(variant: variant, modelName: id))
        }

        let backend = VerificationBackend()
        let adapter = LlamaModelRuntimeAdapter(configuration: .memoryConstrained, backend: backend)
        let model = installed("dir", at: root)
        #expect(await adapter.provider(for: "dir") == nil)
        try await adapter.load(model: model)
        let provider = try #require(await adapter.provider(for: "dir"))
        #expect(provider.source.primaryURL?.lastPathComponent == "a.gguf")
        #expect(provider.configuration == .memoryConstrained)
        #expect(provider.predictedPeakMemoryBytes == 2_000)

        try await adapter.load(model: model)
        #expect(await adapter.provider(for: "dir") === provider)
        #expect(backend.counters.loads == 1)

        await adapter.unload(model: model)
        #expect(await adapter.provider(for: "dir") == nil)
        #expect(backend.counters.sessionUnloads == 1)
        await adapter.unload(model: model)
        #expect(backend.counters.sessionUnloads == 1)

        let missing = installed("missing", at: root.appendingPathComponent("does-not-exist", isDirectory: true))
        await #expect(throws: ArchonModelsError.self) { try await adapter.load(model: missing) }

        let errorRoots = FileManager.default.temporaryDirectory
            .appendingPathComponent("archon-inference-adapter-errors-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: errorRoots) }
        let emptyRoot = errorRoots.appendingPathComponent("empty-root", isDirectory: true)
        let emptyWeights = emptyRoot.appendingPathComponent("weights", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyWeights, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: emptyWeights.appendingPathComponent("model.bin"))
        await #expect(throws: ArchonModelsError.self) { try await adapter.load(model: installed("nogguf", at: emptyRoot)) }

        let binRoot = errorRoots.appendingPathComponent("bin-root", isDirectory: true)
        try FileManager.default.createDirectory(at: binRoot, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: binRoot.appendingPathComponent("model.bin"))
        await #expect(throws: ArchonModelsError.self) { try await adapter.load(model: installed("bin", at: binRoot)) }

        await #expect(throws: ArchonModelsError.self) {
            try await adapter.load(model: installed("mlx", at: root, format: .mlx))
        }

        let badConfig = LlamaModelRuntimeAdapter(configuration: LlamaConfiguration(batchSize: 0), backend: backend)
        await #expect(throws: LlamaProviderError.invalidConfiguration("batchSize must be within 1...contextLength.")) {
            try await badConfig.load(model: model)
        }

        let zeroEstimate = LlamaModelRuntimeAdapter(configuration: .standard, backend: VerificationBackend())
        try await zeroEstimate.load(model: installed("zero", at: root, memory: 0))
        #expect(await zeroEstimate.provider(for: "zero")?.predictedPeakMemoryBytes == nil)

        let publicAdapter = LlamaModelRuntimeAdapter()
        #expect(await publicAdapter.provider(for: "dir") == nil)
    }
}
