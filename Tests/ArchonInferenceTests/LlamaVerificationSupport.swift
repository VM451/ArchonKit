import Foundation
import ArchonAgent
@testable import ArchonInference

/// Thread-safe counters shared between verification stubs and assertions.
final class VerificationCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var _loads = 0
    private var _sessionUnloads = 0
    private var _requests = 0
    private var _activeGenerations = 0
    private var _maxConcurrentGenerations = 0

    var loads: Int { lock.withLock { _loads } }
    var sessionUnloads: Int { lock.withLock { _sessionUnloads } }
    var requests: Int { lock.withLock { _requests } }
    var maxConcurrentGenerations: Int { lock.withLock { _maxConcurrentGenerations } }

    func recordLoad() { lock.withLock { _loads += 1 } }
    func recordSessionUnload() { lock.withLock { _sessionUnloads += 1 } }
    func recordRequest() { lock.withLock { _requests += 1 } }
    func beginGeneration() {
        lock.withLock {
            _activeGenerations += 1
            _maxConcurrentGenerations = max(_maxConcurrentGenerations, _activeGenerations)
        }
    }
    func endGeneration() { lock.withLock { _activeGenerations -= 1 } }
}

/// Replaces only the native llama.cpp boundary (model file load + token decode);
/// every ArchonInference type above it runs unmodified.
final class VerificationBackend: LlamaBackendDriver, @unchecked Sendable {
    let counters = VerificationCounters()
    let chunks: [String]
    let delayPerChunk: Duration
    let promptTokens: Int
    /// Simulates an uninterruptible native load (llama_model_load_from_file ignores Swift cancellation).
    let uninterruptibleLoadDelay: TimeInterval
    let loadFailure: LlamaProviderError?

    init(
        chunks: [String] = ["Hello", " world"],
        delayPerChunk: Duration = .zero,
        promptTokens: Int = 7,
        uninterruptibleLoadDelay: TimeInterval = 0,
        loadFailure: LlamaProviderError? = nil
    ) {
        self.loadFailure = loadFailure
        self.chunks = chunks
        self.delayPerChunk = delayPerChunk
        self.promptTokens = promptTokens
        self.uninterruptibleLoadDelay = uninterruptibleLoadDelay
    }

    func loadSession(
        source: LlamaModelSource,
        configuration: LlamaConfiguration,
        metadata: LlamaGGUFMetadata
    ) async throws -> any LlamaLoadedSession {
        if uninterruptibleLoadDelay > 0 {
            let delay = uninterruptibleLoadDelay
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    continuation.resume()
                }
            }
        }
        if let loadFailure {
            throw loadFailure
        }
        counters.recordLoad()
        return VerificationSession(
            effectiveContextLength: configuration.contextLength,
            chunks: chunks,
            delayPerChunk: delayPerChunk,
            promptTokens: promptTokens,
            counters: counters
        )
    }
}

final class VerificationSession: LlamaLoadedSession, @unchecked Sendable {
    let effectiveContextLength: Int
    private let chunks: [String]
    private let delayPerChunk: Duration
    private let promptTokens: Int
    private let counters: VerificationCounters

    init(
        effectiveContextLength: Int,
        chunks: [String],
        delayPerChunk: Duration,
        promptTokens: Int,
        counters: VerificationCounters
    ) {
        self.effectiveContextLength = effectiveContextLength
        self.chunks = chunks
        self.delayPerChunk = delayPerChunk
        self.promptTokens = promptTokens
        self.counters = counters
    }

    func generateStream(
        prompt: [ChatMessage],
        tools: [ToolDefinition],
        options: GenerationOptions,
        configuration: LlamaConfiguration
    ) -> AsyncThrowingStream<LlamaStreamTokenEvent, Error> {
        counters.recordRequest()
        let chunks = self.chunks
        let delay = self.delayPerChunk
        let promptTokens = self.promptTokens
        let counters = self.counters
        return AsyncThrowingStream { continuation in
            let task = Task {
                counters.beginGeneration()
                defer { counters.endGeneration() }
                do {
                    var emitted = 0
                    for chunk in chunks {
                        try Task.checkCancellation()
                        if delay > .zero {
                            try await Task.sleep(for: delay)
                        }
                        emitted += 1
                        continuation.yield(.textDelta(chunk))
                    }
                    continuation.yield(.completed(promptTokens: promptTokens, completionTokens: emitted, hitEOG: true))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func unload() async {
        counters.recordSessionUnload()
    }
}

/// Writes a small, valid GGUF v3 header into a fresh temporary directory.
func writeVerificationGGUF(
    named name: String = "model.gguf",
    in directory: URL? = nil,
    blockCount: UInt32? = nil,
    headCountKV: UInt32? = nil,
    embeddingLength: UInt32? = nil,
    headCount: UInt32? = nil,
    padding: Int = 0
) throws -> URL {
    let dir = directory ?? FileManager.default.temporaryDirectory
        .appendingPathComponent("archon-inference-verify-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var kvCount: UInt64 = 1
    for value in [blockCount, headCountKV, embeddingLength, headCount] where value != nil { kvCount += 1 }
    var data = makeGGUFHeader(version: 3, tensorCount: 1, kvCount: kvCount)
    appendKVString("general.architecture", "llama", to: &data)
    if let blockCount { appendKVUInt32("llama.block_count", blockCount, to: &data) }
    if let headCountKV { appendKVUInt32("llama.attention.head_count_kv", headCountKV, to: &data) }
    if let embeddingLength { appendKVUInt32("llama.embedding_length", embeddingLength, to: &data) }
    if let headCount { appendKVUInt32("llama.attention.head_count", headCount, to: &data) }
    if padding > 0 { data.append(Data(repeating: 0, count: padding)) }
    let url = dir.appendingPathComponent(name)
    try data.write(to: url)
    return url
}

/// Awaits `operation` and reports the thrown error (if any) with the elapsed wall time.
func measureOutcome(
    _ operation: @escaping @Sendable () async throws -> Void
) async -> (error: (any Error)?, elapsed: Duration) {
    let clock = ContinuousClock()
    let start = clock.now
    do {
        try await operation()
        return (nil, clock.now - start)
    } catch {
        return (error, clock.now - start)
    }
}
