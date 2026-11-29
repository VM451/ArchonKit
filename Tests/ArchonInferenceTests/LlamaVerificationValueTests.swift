import Foundation
import ArchonAgent
import Testing
@testable import ArchonInference

@Suite("ArchonInference verification: configuration, errors, sources, metadata, runtime info")
struct LlamaVerificationValueTests {
    @Test("LlamaConfiguration defaults, .standard and .memoryConstrained presets expose documented values")
    func configurationDefaultsAndPresets() throws {
        let standard = LlamaConfiguration.standard
        #expect(standard == LlamaConfiguration())
        #expect(standard.contextLength == 4096)
        #expect(standard.batchSize == 512)
        #expect(standard.gpuLayerCount == -1)
        #expect(standard.threadCount == nil)
        #expect(standard.useMemoryMap)
        #expect(standard.useFlashAttention == nil)
        #expect(standard.topK == 40)
        #expect(standard.minP == 0.05)
        #expect(standard.repeatPenalty == 1.1)
        #expect(standard.repeatLastN == 64)
        #expect(standard.seed == nil)
        #expect(standard.chatTemplateOverride == nil)
        #expect(standard.jsonGrammarEnabled)
        #expect(standard.customGBNFGrammar == nil)
        #expect(!standard.allowSymlinks)
        try standard.validate()

        let constrained = LlamaConfiguration.memoryConstrained
        #expect(constrained.contextLength == 2048)
        #expect(constrained.batchSize == 256)
        #expect(constrained.gpuLayerCount == -1)
        #expect(constrained.useMemoryMap)
        #expect(constrained != standard)
        try constrained.validate()

        var mutated = standard
        mutated.seed = 42
        mutated.threadCount = 2
        mutated.useFlashAttention = false
        mutated.chatTemplateOverride = "chatml"
        mutated.customGBNFGrammar = "root ::= \"x\""
        #expect(mutated != standard)
        #expect(mutated.seed == 42)
        try mutated.validate()
    }

    @Test("LlamaConfiguration.validate enforces every documented boundary, inclusive and exclusive")
    func configurationValidationBoundaries() throws {
        func problem(_ configuration: LlamaConfiguration) -> String? {
            do {
                try configuration.validate()
                return nil
            } catch LlamaProviderError.invalidConfiguration(let reason) {
                return reason
            } catch {
                return "unexpected \(error)"
            }
        }
        let contextMessage = "contextLength must be within 128...1048576."
        let batchMessage = "batchSize must be within 1...contextLength."
        let threadMessage = "threadCount must be positive when specified."
        let minPMessage = "minP must be finite within 0...1."
        let penaltyMessage = "repeatPenalty must be finite and greater than zero."
        let lastNMessage = "repeatLastN must be non-negative."

        #expect(problem(LlamaConfiguration(contextLength: 128, batchSize: 128)) == nil)
        #expect(problem(LlamaConfiguration(contextLength: 127, batchSize: 64)) == contextMessage)
        #expect(problem(LlamaConfiguration(contextLength: 1_048_576, batchSize: 512)) == nil)
        #expect(problem(LlamaConfiguration(contextLength: 1_048_577, batchSize: 512)) == contextMessage)
        #expect(problem(LlamaConfiguration(contextLength: Int.min, batchSize: 1)) == contextMessage)

        #expect(problem(LlamaConfiguration(batchSize: 1)) == nil)
        #expect(problem(LlamaConfiguration(batchSize: 0)) == batchMessage)
        #expect(problem(LlamaConfiguration(contextLength: 4096, batchSize: 4096)) == nil)
        #expect(problem(LlamaConfiguration(contextLength: 4096, batchSize: 4097)) == batchMessage)

        #expect(problem(LlamaConfiguration(threadCount: 1)) == nil)
        #expect(problem(LlamaConfiguration(threadCount: 0)) == threadMessage)
        #expect(problem(LlamaConfiguration(threadCount: -4)) == threadMessage)

        #expect(problem(LlamaConfiguration(minP: 0)) == nil)
        #expect(problem(LlamaConfiguration(minP: 1)) == nil)
        #expect(problem(LlamaConfiguration(minP: -0.001)) == minPMessage)
        #expect(problem(LlamaConfiguration(minP: 1.001)) == minPMessage)
        #expect(problem(LlamaConfiguration(minP: .nan)) == minPMessage)
        #expect(problem(LlamaConfiguration(minP: .infinity)) == minPMessage)

        #expect(problem(LlamaConfiguration(repeatPenalty: 0.0001)) == nil)
        #expect(problem(LlamaConfiguration(repeatPenalty: 0)) == penaltyMessage)
        #expect(problem(LlamaConfiguration(repeatPenalty: -1)) == penaltyMessage)
        #expect(problem(LlamaConfiguration(repeatPenalty: .infinity)) == penaltyMessage)
        #expect(problem(LlamaConfiguration(repeatPenalty: .nan)) == penaltyMessage)

        #expect(problem(LlamaConfiguration(repeatLastN: 0)) == nil)
        #expect(problem(LlamaConfiguration(repeatLastN: -1)) == lastNMessage)

        // Options that validate() intentionally does not constrain (documented as "<= 0 disables").
        #expect(problem(LlamaConfiguration(gpuLayerCount: 0, topK: 0)) == nil)
        #expect(problem(LlamaConfiguration(gpuLayerCount: -1, topK: -5)) == nil)

        // The first violated rule wins: context is checked before batch.
        #expect(problem(LlamaConfiguration(contextLength: 64, batchSize: 0)) == contextMessage)
    }

    @Test("LlamaConfiguration round-trips through Codable and is usable as a Hashable key")
    func configurationCodableAndHashable() throws {
        let original = LlamaConfiguration(
            contextLength: 8192,
            batchSize: 1024,
            gpuLayerCount: 12,
            threadCount: 3,
            useMemoryMap: false,
            useFlashAttention: true,
            topK: 10,
            minP: 0.2,
            repeatPenalty: 1.3,
            repeatLastN: 128,
            seed: 7,
            chatTemplateOverride: "llama3",
            jsonGrammarEnabled: false,
            customGBNFGrammar: "root ::= [a-z]+",
            allowSymlinks: true
        )
        let decoded = try JSONDecoder().decode(LlamaConfiguration.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
        #expect(decoded.customGBNFGrammar == "root ::= [a-z]+")
        #expect(decoded.allowSymlinks)
        #expect(Set([original, decoded, .standard]).count == 2)
    }

    @Test("LlamaProviderError exposes a distinct, payload-bearing description for every case")
    func providerErrorDescriptions() {
        let cases: [(LlamaProviderError, String)] = [
            (.emptyPrompt, "non-empty chat message"),
            (.invalidOptions("temp bad"), "temp bad"),
            (.invalidConfiguration("ctx bad"), "ctx bad"),
            (.contextWindowExceeded(900, 128), "(900 tokens) exceeded limit (128 tokens)"),
            (.invalidModelPath("/nope"), "/nope"),
            (.symlinkRejected("/link.gguf"), "/link.gguf"),
            (.invalidGGUF("bad magic"), "bad magic"),
            (.memoryEstimateUnavailable, "peak-memory estimate"),
            (.insufficientMemory(predictedPeakBytes: 2_000, availableBudgetBytes: 1_000), "2000 bytes exceeds the current safe model budget of 1000 bytes"),
            (.unavailableOnPlatform, "unavailable on this platform"),
            (.modelLoadFailed("load boom"), "load boom"),
            (.contextCreationFailed("ctx boom"), "ctx boom"),
            (.tokenizationFailed("tok boom"), "tok boom"),
            (.decodeFailed(-3), "status -3"),
            (.grammarInitializationFailed, "GBNF grammar"),
            (.modelNotRegistered("phi"), "'phi'"),
        ]
        var descriptions = Set<String>()
        for (error, fragment) in cases {
            let description = error.errorDescription ?? ""
            #expect(description.contains(fragment), "\(error) -> \(description)")
            #expect((error as NSError).localizedDescription == description)
            descriptions.insert(description)
        }
        #expect(descriptions.count == cases.count)
        #expect(LlamaProviderError.invalidGGUF("a") != .invalidGGUF("b"))
        #expect(LlamaProviderError.decodeFailed(1) == .decodeFailed(1))
    }

    @Test("InferenceSelectionError.noAvailableBackend explains the required inputs")
    func inferenceSelectionErrorDescription() {
        let error = InferenceSelectionError.noAvailableBackend
        #expect(error.errorDescription == "Supply an Apple Core AI model or GGUF model supported by this device.")
        #expect((error as NSError).localizedDescription == error.errorDescription)
        #expect(error == .noAvailableBackend)
    }

    @Test("LlamaModelSource reports file URLs, primary URL, and stable identifiers for every shape")
    func modelSourceAccessors() {
        let a = URL(fileURLWithPath: "/models/a-00001-of-00002.gguf")
        let b = URL(fileURLWithPath: "/models/a-00002-of-00002.gguf")

        let single = LlamaModelSource.localFile(a)
        #expect(single.fileURLs == [a])
        #expect(single.primaryURL == a)
        #expect(single.identifier == "/models/a-00001-of-00002.gguf")

        let split = LlamaModelSource.splitLocalFiles([a, b])
        #expect(split.fileURLs == [a, b])
        #expect(split.primaryURL == a)
        #expect(split.identifier == "/models/a-00001-of-00002.gguf#shards(2)")
        #expect(LlamaModelSource.splitLocalFiles([b, a]).primaryURL == b)

        let empty = LlamaModelSource.splitLocalFiles([])
        #expect(empty.fileURLs.isEmpty)
        #expect(empty.primaryURL == nil)
        #expect(empty.identifier == "empty-split")

        #expect(single != split)
        #expect(Set([single, split, empty, .localFile(a)]).count == 3)
    }

    @Test("estimatedMemory uses exact KV-cache arithmetic when per-token bytes are known")
    func memoryEstimateExactArithmetic() {
        let metadata = LlamaGGUFMetadata(
            formatVersion: 3,
            tensorCount: 1,
            metadataKVCount: 1,
            fileSizeBytes: 1_000,
            kvCacheBytesPerToken: 32_768
        )
        let estimate = metadata.estimatedMemory(contextLength: 4096)
        #expect(estimate == LlamaMemoryEstimate(
            weightsBytes: 1_000,
            runtimeOverheadBytes: 134_217_728,
            kvCacheBytes: 134_217_728,
            safetyMarginBytes: 67_108_864,
            peakBytes: 335_545_320,
            isHeuristic: false
        ))

        // Large weights switch the overhead/safety floors to percentages.
        let big = LlamaGGUFMetadata(
            formatVersion: 3,
            tensorCount: 1,
            metadataKVCount: 1,
            fileSizeBytes: 4_000_000_000,
            kvCacheBytesPerToken: 1_000
        ).estimatedMemory(contextLength: 1_000)
        #expect(big.runtimeOverheadBytes == 800_000_000)
        #expect(big.kvCacheBytes == 1_000_000)
        #expect(big.safetyMarginBytes == 480_100_000)
        #expect(big.peakBytes == 5_281_100_000)
        #expect(big.peakBytes > big.weightsBytes + big.runtimeOverheadBytes + big.kvCacheBytes)
    }

    @Test("estimatedMemory falls back to a flagged heuristic and clamps non-positive context lengths")
    func memoryEstimateHeuristicAndClamping() {
        let noKV = LlamaGGUFMetadata(formatVersion: 3, tensorCount: 1, metadataKVCount: 1, fileSizeBytes: 1_000)
        let heuristic = noKV.estimatedMemory(contextLength: 4096)
        #expect(heuristic.isHeuristic)
        #expect(heuristic.kvCacheBytes == 67_108_864)
        #expect(heuristic.peakBytes == 268_436_456)

        let zeroKV = LlamaGGUFMetadata(
            formatVersion: 3, tensorCount: 1, metadataKVCount: 1, fileSizeBytes: 1_000, kvCacheBytesPerToken: 0
        )
        #expect(zeroKV.estimatedMemory(contextLength: 4096).isHeuristic)

        // Heuristic KV grows with context but caps at 8x the 4096 baseline.
        let heavy = LlamaGGUFMetadata(formatVersion: 3, tensorCount: 1, metadataKVCount: 1, fileSizeBytes: 10_000_000_000)
        let base = heavy.estimatedMemory(contextLength: 4096).kvCacheBytes
        #expect(base == 1_000_000_000)
        #expect(heavy.estimatedMemory(contextLength: 8192).kvCacheBytes == 2_000_000_000)
        #expect(heavy.estimatedMemory(contextLength: 32_768).kvCacheBytes == 8_000_000_000)
        #expect(heavy.estimatedMemory(contextLength: 1_048_576).kvCacheBytes == 8_000_000_000)
        #expect(heavy.estimatedMemory(contextLength: 16).kvCacheBytes == base)

        let perToken = LlamaGGUFMetadata(
            formatVersion: 3, tensorCount: 1, metadataKVCount: 1, fileSizeBytes: 1_000, kvCacheBytesPerToken: 10
        )
        #expect(perToken.estimatedMemory(contextLength: 0).kvCacheBytes == 10)
        #expect(perToken.estimatedMemory(contextLength: -50).kvCacheBytes == 10)

        // A zero-byte file still yields a positive, non-zero peak (never "free").
        let empty = LlamaGGUFMetadata(formatVersion: 3, tensorCount: 0, metadataKVCount: 0, fileSizeBytes: 0)
        let emptyEstimate = empty.estimatedMemory(contextLength: 128)
        #expect(emptyEstimate.weightsBytes == 0)
        #expect(emptyEstimate.peakBytes > 0)
    }

    @Test("estimatedMemory saturates at UInt64.max instead of overflowing")
    func memoryEstimateSaturatesOnOverflow() {
        let huge = LlamaGGUFMetadata(
            formatVersion: 3,
            tensorCount: 1,
            metadataKVCount: 1,
            fileSizeBytes: UInt64.max - 10,
            kvCacheBytesPerToken: UInt64.max / 2
        )
        let estimate = huge.estimatedMemory(contextLength: 1_048_576)
        #expect(estimate.kvCacheBytes == UInt64.max)
        #expect(estimate.peakBytes == UInt64.max)
        #expect(!estimate.isHeuristic)
    }

    @Test("LlamaGGUFMetadata and LlamaMemoryEstimate round-trip through Codable with documented defaults")
    func metadataCodable() throws {
        let metadata = LlamaGGUFMetadata(
            formatVersion: 3,
            tensorCount: 291,
            metadataKVCount: 24,
            architecture: "llama",
            modelName: "tiny",
            fileTypeCode: 15,
            quantizationLabel: "Q4_K_M",
            parameterCount: 1_100_000_000,
            contextLength: 2048,
            embeddingLength: 2048,
            blockCount: 22,
            attentionHeadCount: 32,
            attentionHeadCountKV: 4,
            keyLength: 64,
            valueLength: 64,
            chatTemplate: "{{ messages }}",
            fileSizeBytes: 668_788_096,
            shardCount: 2,
            kvCacheBytesPerToken: 22_528
        )
        let decoded = try JSONDecoder().decode(LlamaGGUFMetadata.self, from: JSONEncoder().encode(metadata))
        #expect(decoded == metadata)
        #expect(decoded.shardCount == 2)
        #expect(decoded.keyLength == 64)
        #expect(decoded.valueLength == 64)
        #expect(decoded.chatTemplate == "{{ messages }}")

        let minimal = LlamaGGUFMetadata(formatVersion: 2, tensorCount: 0, metadataKVCount: 0, fileSizeBytes: 24)
        #expect(minimal.shardCount == 1)
        #expect(minimal.architecture == nil)
        #expect(minimal.kvCacheBytesPerToken == nil)

        let estimate = metadata.estimatedMemory(contextLength: 2048)
        let decodedEstimate = try JSONDecoder().decode(LlamaMemoryEstimate.self, from: JSONEncoder().encode(estimate))
        #expect(decodedEstimate == estimate)
        #expect(decodedEstimate.weightsBytes == 668_788_096)
    }

    @Test("LlamaGGUFInspector derives KV bytes/token from embedding/head metadata of a real file")
    func inspectorDerivesKVFromHeadMetadata() throws {
        let url = try writeVerificationGGUF(blockCount: 2, headCountKV: 2, embeddingLength: 256, headCount: 4, padding: 512)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let metadata = try LlamaGGUFInspector.inspect(source: .localFile(url))
        // headDim = 256 / 4 = 64; (K 64 + V 64) * 2 kv heads * 2 bytes * 2 blocks = 1024 bytes/token.
        #expect(metadata.kvCacheBytesPerToken == 1_024)
        #expect(metadata.blockCount == 2)
        #expect(metadata.attentionHeadCountKV == 2)
        #expect(metadata.shardCount == 1)
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        #expect(metadata.fileSizeBytes == size?.uint64Value)
        #expect(metadata.estimatedMemory(contextLength: 2048).kvCacheBytes == 1_024 * 2048)
    }

    @Test("LlamaGGUFInspector fails closed on empty sources, non-file URLs, directories, and truncated files")
    func inspectorRejectsMalformedSources() throws {
        #expect(throws: LlamaProviderError.invalidModelPath("GGUF model source contains no file URLs.")) {
            try LlamaGGUFInspector.inspect(source: .splitLocalFiles([]))
        }
        #expect(throws: LlamaProviderError.invalidModelPath("Only local file:// URLs are permitted.")) {
            try LlamaGGUFInspector.inspect(source: .localFile(URL(string: "https://example.com/model.gguf")!))
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("archon-inference-malformed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let missing = dir.appendingPathComponent("missing.gguf")
        #expect {
            try LlamaGGUFInspector.inspect(source: .localFile(missing))
        } throws: { error in
            guard case LlamaProviderError.invalidModelPath(let reason) = error else { return false }
            return reason.hasPrefix("GGUF file does not exist at ") && reason.hasSuffix("missing.gguf.")
        }

        #expect {
            try LlamaGGUFInspector.inspect(source: .localFile(dir))
        } throws: { error in
            guard case LlamaProviderError.invalidModelPath(let reason) = error else { return false }
            return reason.contains("must be a regular file")
        }

        let truncated = dir.appendingPathComponent("truncated.gguf")
        try Data([0x47, 0x47, 0x55, 0x46]).write(to: truncated)
        #expect(throws: LlamaProviderError.invalidGGUF("File at truncated.gguf is too small to contain a valid GGUF header.")) {
            try LlamaGGUFInspector.inspect(source: .localFile(truncated))
        }

        let tooManyTensors = dir.appendingPathComponent("tensors.gguf")
        var data = makeGGUFHeader(version: 3, tensorCount: 1_000_001, kvCount: 0)
        data.append(Data(repeating: 0, count: 64))
        try data.write(to: tooManyTensors)
        #expect(throws: LlamaProviderError.invalidGGUF("GGUF tensor count 1000001 exceeds safe inspection ceiling.")) {
            try LlamaGGUFInspector.inspect(source: .localFile(tooManyTensors))
        }

        // A valid first shard does not excuse an invalid later shard.
        let good = try writeVerificationGGUF(named: "good.gguf", in: dir)
        #expect(throws: LlamaProviderError.self) {
            try LlamaGGUFInspector.inspect(source: .splitLocalFiles([good, truncated]))
        }
    }

    @Test("LlamaGGUFInspector follows symlinks only when allowSymlinks is true")
    func inspectorSymlinkOptIn() throws {
        let target = try writeVerificationGGUF()
        let dir = target.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appendingPathComponent("link.gguf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect {
            try LlamaGGUFInspector.inspect(source: .localFile(link))
        } throws: { error in
            guard case LlamaProviderError.symlinkRejected(let path) = error else { return false }
            return path.hasSuffix("link.gguf")
        }
        let viaLink = try LlamaGGUFInspector.inspect(source: .localFile(link), allowSymlinks: true)
        #expect(viaLink.architecture == "llama")

        let provider = LlamaLocalProvider(modelURL: link, configuration: LlamaConfiguration(allowSymlinks: true))
        #expect(try provider.inspectMetadata().architecture == "llama")
        let strict = LlamaLocalProvider(modelURL: link)
        #expect {
            try strict.inspectMetadata()
        } throws: { error in
            guard case LlamaProviderError.symlinkRejected = error else { return false }
            return true
        }
    }

    @Test("LlamaRuntimeInfo is Codable/Equatable and LlamaNativeRuntime.info matches the linked slice")
    func runtimeInfoContract() throws {
        let info = LlamaRuntimeInfo(
            isAvailable: true,
            llamaVersion: "b1",
            supportsMemoryMap: true,
            supportsGPUOffload: false,
            maxDevices: 2,
            builtinChatTemplates: ["chatml", "llama3"]
        )
        let decoded = try JSONDecoder().decode(LlamaRuntimeInfo.self, from: JSONEncoder().encode(info))
        #expect(decoded == info)
        #expect(decoded.maxDevices == 2)
        #expect(decoded.builtinChatTemplates == ["chatml", "llama3"])
        #expect(!decoded.supportsGPUOffload)

        let live = LlamaNativeRuntime.info()
        #expect(live == LlamaNativeRuntime.info())
        #if canImport(llama)
        #expect(live.isAvailable)
        #expect(live.builtinChatTemplates == live.builtinChatTemplates.sorted())
        #else
        // Platform limitation: this slice links no llama.xcframework (e.g. iOS Simulator).
        #expect(live == LlamaRuntimeInfo(
            isAvailable: false,
            llamaVersion: nil,
            supportsMemoryMap: false,
            supportsGPUOffload: false,
            maxDevices: 0,
            builtinChatTemplates: []
        ))
        #endif
    }

    @Test("ArchonInference.CoreAIModel stores inputs and makeProvider never selects an unavailable backend")
    func coreAIModelAndSelection() async throws {
        let directory = URL(fileURLWithPath: "/tmp/coreai-model", isDirectory: true)
        let model = ArchonInference.CoreAIModel(
            directory: directory,
            maxContextTokens: 8192,
            predictedPeakMemoryBytes: 3_000_000_000
        )
        #expect(model.directory == directory)
        #expect(model.maxContextTokens == 8192)
        #expect(model.predictedPeakMemoryBytes == 3_000_000_000)

        #if targetEnvironment(simulator)
        #expect(!ArchonInference.isCoreAIAvailable)
        #endif
        #if !(canImport(CoreAILanguageModels) && canImport(FoundationModels))
        #expect(!ArchonInference.isCoreAIAvailable)
        #endif
        #expect(ArchonInference.isCoreAIAvailable == ArchonInference.isCoreAIAvailable)

        let gguf = URL(fileURLWithPath: "/tmp/archon-\(UUID().uuidString).gguf")
        #if canImport(llama)
        let provider = try await ArchonInference.makeProvider(
            ggufModelURL: gguf,
            llamaConfiguration: .memoryConstrained
        )
        let llama = try #require(provider as? LlamaLocalProvider)
        #expect(llama.configuration == .memoryConstrained)
        #expect(llama.source == .localFile(gguf))
        #expect(llama.id == "llama.\(gguf.path)")
        #else
        // Platform limitation: without llama.cpp the GGUF fallback must fail closed, not pretend.
        await #expect(throws: InferenceSelectionError.noAvailableBackend) {
            _ = try await ArchonInference.makeProvider(ggufModelURL: gguf)
        }
        if !ArchonInference.isCoreAIAvailable {
            await #expect(throws: InferenceSelectionError.noAvailableBackend) {
                _ = try await ArchonInference.makeProvider(coreAIModel: model, ggufModelURL: gguf)
            }
        }
        #endif
    }
}
