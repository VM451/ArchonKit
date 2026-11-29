import ArchonCore
import Foundation
import NaturalLanguage
import Testing
@testable import ArchonMemory

private typealias F = VerificationFixtures

/// External-I/O stand-in for the HTTP providers. `OpenAIProvider` and
/// `OllamaProvider` use `URLSession.shared`, so the only seam is a registered
/// `URLProtocol`. It intercepts nothing but `*.archon-verification.test`
/// hosts, records the request the provider built, and replays a scripted
/// response. The provider code (request building, status handling, JSON
/// decoding) is the real implementation.
final class VerificationURLProtocol: URLProtocol, @unchecked Sendable {
    struct Stub: Sendable {
        var status: Int = 200
        var body: Data = Data()
    }

    struct Recorded: Sendable {
        let url: URL
        let method: String?
        let headers: [String: String]
        let body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [String: Stub] = [:]
    nonisolated(unsafe) private static var recorded: [String: [Recorded]] = [:]
    nonisolated(unsafe) private static var registered = false

    /// Returns a unique base host whose requests are answered with `stub`.
    static func makeHost(_ stub: Stub) -> String {
        let host = "\(UUID().uuidString.lowercased()).archon-verification.test"
        lock.lock()
        defer { lock.unlock() }
        if !registered {
            URLProtocol.registerClass(VerificationURLProtocol.self)
            registered = true
        }
        stubs[host] = stub
        return host
    }

    static func requests(for host: String) -> [Recorded] {
        lock.lock()
        defer { lock.unlock() }
        return recorded[host] ?? []
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".archon-verification.test") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host else { return }
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                body.append(buffer, count: read)
            }
            stream.close()
        }
        Self.lock.lock()
        Self.recorded[host, default: []].append(Recorded(
            url: url,
            method: request.httpMethod,
            headers: request.allHTTPHeaderFields ?? [:],
            body: body
        ))
        let stub = Self.stubs[host] ?? Stub(status: 500)
        Self.lock.unlock()

        let response = HTTPURLResponse(url: url, statusCode: stub.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private struct Payload: Codable, Equatable, Sendable {
    let answer: String
    let count: Int
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func nsError(_ error: (any Error)?) -> (domain: String, code: Int)? {
    guard let error else { return nil }
    let ns = error as NSError
    return (ns.domain, ns.code)
}

@Suite("Verification: memory extraction and summarization")
struct ExtractionVerificationTests {
    private func makeExtractor(
        llm: ScriptedLLMProvider,
        store: LocalVectorStore,
        graph: LocalGraphStore? = nil,
        prompt: String? = nil,
        policy: MemoryExtractionPolicy = .standard,
        embedding: any EmbeddingProvider = KeywordEmbeddingProvider()
    ) -> MemoryExtractor {
        MemoryExtractor(
            vectorStore: store,
            graphStore: graph,
            embeddingProvider: embedding,
            llmProvider: llm,
            customExtractionPrompt: prompt,
            policy: policy
        )
    }

    @Test("Empty input returns an empty changeset without consulting any provider")
    func emptyMessages() async throws {
        let llm = ScriptedLLMProvider(json: nil)
        let store = try LocalVectorStore(inMemory: true)
        // A failing embedder proves no provider call is made on the empty path.
        let extractor = makeExtractor(llm: llm, store: store, embedding: FailingEmbeddingProvider())
        let changeset = try await extractor.extractAndApply(messages: [])
        #expect(changeset.changes.isEmpty && changeset.affectedItems.isEmpty && changeset.skipped.isEmpty)
        #expect(await llm.prompts.isEmpty)
    }

    @Test("ADD stores a scoped item, merges metadata, logs history and extracts 'lives in' triples")
    func addOperation() async throws {
        let llm = ScriptedLLMProvider()
        try await llm.script(operations: [
            MemoryOperation(event: .add, memory: "Alex lives in Bangkok.", metadata: ["source": "op", "k": "op"]),
            MemoryOperation(event: .noChange, memory: "nothing new")
        ])
        let store = try LocalVectorStore(inMemory: true)
        let graph = try LocalGraphStore(inMemory: true)
        let extractor = makeExtractor(llm: llm, store: store, graph: graph)

        let changeset = try await extractor.extractAndApply(
            messages: [Message(role: .user, content: "I live in Bangkok"), Message(role: .assistant, content: "Noted")],
            userId: "u", agentId: "a", runId: "r",
            metadata: ["k": "call", "base": "call"]
        )
        #expect(changeset.changes.map(\.event) == [.add, .noChange])
        #expect(changeset.skipped.isEmpty)
        let item = try #require(changeset.affectedItems.first)
        #expect(changeset.affectedItems.count == 1)
        #expect(item.memory == "Alex lives in Bangkok.")
        #expect(item.userId == "u" && item.agentId == "a" && item.runId == "r")
        #expect(item.metadata == ["k": "op", "base": "call", "source": "op"], "operation metadata overrides call metadata")
        #expect(item.vector == (try await KeywordEmbeddingProvider().embed(text: "Alex lives in Bangkok.")))
        #expect(try await store.fetch(id: item.id)?.memory == item.memory)

        let history = try await store.fetchHistory(memoryId: item.id, userId: nil)
        #expect(history.count == 1 && history[0].action == .add && history[0].newMemory == item.memory && history[0].userId == "u")

        let triples = try await graph.fetchTriples(userId: "u")
        #expect(triples.count == 1)
        #expect(triples.first?.sourceEntityName == "Alex" && triples.first?.relationshipType == "lives_in" && triples.first?.targetEntityName == "Bangkok")

        // The default prompt embeds the role-prefixed conversation and "None" for no candidates.
        let prompt = try #require(await llm.prompts.first)
        #expect(prompt.contains("User: I live in Bangkok\nAssistant: Noted"))
        #expect(prompt.contains("Existing Candidate Memories:\nNone"))
    }

    @Test("Graph extraction is skipped when the policy disables it or no graph store is supplied")
    func graphExtractionPolicy() async throws {
        let llm = ScriptedLLMProvider()
        try await llm.script(operations: [MemoryOperation(event: .add, memory: "Sam lives in Paris")])
        let graph = try LocalGraphStore(inMemory: true)
        let disabled = makeExtractor(llm: llm, store: try LocalVectorStore(inMemory: true), graph: graph, policy: MemoryExtractionPolicy(enableGraphExtraction: false))
        let changeset = try await disabled.extractAndApply(messages: [Message(role: .user, content: "hi")], userId: "u")
        #expect(changeset.affectedItems.count == 1)
        #expect(try await graph.fetchEntities(userId: "u").isEmpty)

        let noGraph = makeExtractor(llm: llm, store: try LocalVectorStore(inMemory: true))
        #expect(try await noGraph.extractAndApply(messages: [Message(role: .user, content: "hi")]).affectedItems.count == 1)
    }

    @Test("Candidate memories are listed in the prompt and bounded by maxCandidates; custom prompts substitute the conversation")
    func promptConstruction() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let embedder = KeywordEmbeddingProvider()
        var ids: [UUID] = []
        for index in 0..<3 {
            let text = "coffee preference number \(index)"
            let item = MemoryItem(memory: text, vector: try await embedder.embed(text: text), userId: "u")
            ids.append(item.id)
            try await store.save(item: item)
        }
        try await store.save(item: MemoryItem(memory: "coffee for someone else", vector: try await embedder.embed(text: "coffee for someone else"), userId: "other"))

        let llm = ScriptedLLMProvider(json: #"{"memory_operations": []}"#)
        let extractor = makeExtractor(llm: llm, store: store, policy: MemoryExtractionPolicy(maxCandidates: 2))
        let changeset = try await extractor.extractAndApply(messages: [Message(role: .user, content: "coffee preference")], userId: "u")
        #expect(changeset.changes.isEmpty && changeset.affectedItems.isEmpty)
        let prompt = try #require(await llm.prompts.first)
        let listed = ids.filter { prompt.contains("ID: \($0.uuidString) | Memory: coffee preference number") }
        #expect(listed.count == 2, "maxCandidates bounds the candidate list")
        #expect(!prompt.contains("coffee for someone else"), "candidates are scoped to the caller's user")

        let custom = makeExtractor(llm: llm, store: store, prompt: "BEGIN {{conversation}} END")
        _ = try await custom.extractAndApply(messages: [Message(role: .system, content: "be brief"), Message(role: .user, content: "hello")])
        #expect(await llm.prompts.last == "BEGIN System: be brief\nUser: hello END")
    }

    @Test("UPDATE supersedes the chain head with a new version and keeps the old one as history")
    func updateOperation() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let embedder = KeywordEmbeddingProvider()
        let original = MemoryItem(
            memory: "Likes tea", vector: try await embedder.embed(text: "Likes tea"),
            userId: "owner", agentId: "agent", metadata: ["a": "1", "b": "1"],
            accessCount: 4, scoreWeight: 2.5, createdAt: F.epoch, version: 3
        )
        try await store.save(item: original)

        let llm = ScriptedLLMProvider()
        try await llm.script(operations: [MemoryOperation(event: .update, memory: "Likes coffee", oldMemory: "Likes tea", id: original.id.uuidString, metadata: ["b": "2"])])
        let extractor = makeExtractor(llm: llm, store: store)
        let changeset = try await extractor.extractAndApply(messages: [Message(role: .user, content: "coffee now")], userId: "caller", runId: "run")

        let updated = try #require(changeset.affectedItems.first)
        #expect(changeset.changes.map(\.event) == [.update] && changeset.skipped.isEmpty)
        #expect(updated.id != original.id && updated.memory == "Likes coffee")
        #expect(updated.hash == MemoryItem.computeHash(for: "Likes coffee"))
        #expect(updated.version == 4 && updated.accessCount == 5 && updated.scoreWeight == 2.5)
        #expect(updated.createdAt == F.epoch)
        #expect(updated.userId == "owner" && updated.agentId == "agent" && updated.runId == "run", "existing scope wins; missing scope is filled from the call")
        #expect(updated.metadata == ["a": "1", "b": "2"])
        #expect(updated.validTo == nil && updated.supersededById == nil)

        let old = try #require(try await store.fetch(id: original.id))
        #expect(old.supersededById == updated.id && old.validTo != nil && !old.isDeleted)
        let history = try await store.fetchHistory(memoryId: updated.id, userId: nil)
        #expect(history.count == 1 && history[0].action == .update && history[0].oldMemory == "Likes tea" && history[0].newMemory == "Likes coffee" && history[0].userId == "caller")

        // Updating the superseded (mid-chain) id extends the chain at its head instead of forking.
        try await llm.script(operations: [MemoryOperation(event: .update, memory: "Likes espresso", id: original.id.uuidString)])
        let second = try await extractor.extractAndApply(messages: [Message(role: .user, content: "espresso")])
        let newest = try #require(second.affectedItems.first)
        #expect(newest.version == 5)
        #expect(try await store.fetch(id: updated.id)?.supersededById == newest.id)
        #expect(try await store.fetch(id: original.id)?.supersededById == updated.id, "the original pointer is not rewritten")
        #expect(try await extractor.resolveSupersessionHead(for: original.id).id == newest.id)
    }

    @Test("UPDATE operations with unusable targets are skipped with a typed reason and change nothing")
    func updateSkips() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let missing = UUID()
        let deleted = MemoryItem(memory: "deleted", vector: [1, 0], isDeleted: true)
        let expired = MemoryItem(memory: "expired", vector: [1, 0], validTo: Date(timeIntervalSinceNow: -60))
        let dangling = UUID()
        let broken = MemoryItem(memory: "broken", vector: [1, 0], supersededById: dangling)
        for item in [deleted, expired, broken] { try await store.save(item: item) }

        let operations = [
            MemoryOperation(event: .update, memory: "x", id: nil),
            MemoryOperation(event: .update, memory: "x", id: "not-a-uuid"),
            MemoryOperation(event: .update, memory: "x", id: missing.uuidString),
            MemoryOperation(event: .update, memory: "x", id: deleted.id.uuidString),
            MemoryOperation(event: .update, memory: "x", id: expired.id.uuidString),
            MemoryOperation(event: .update, memory: "x", id: broken.id.uuidString)
        ]
        let llm = ScriptedLLMProvider()
        try await llm.script(operations: operations)
        let changeset = try await makeExtractor(llm: llm, store: store).extractAndApply(messages: [Message(role: .user, content: "x")])

        #expect(changeset.changes.isEmpty && changeset.affectedItems.isEmpty)
        #expect(changeset.skipped.map(\.operation) == operations)
        #expect(changeset.skipped.map(\.reason) == [
            .invalidTargetID(nil),
            .invalidTargetID("not-a-uuid"),
            .targetMissing(missing),
            .targetDeleted(deleted.id),
            .targetExpired(expired.id),
            .supersessionChainBroken(dangling)
        ])
        #expect(try await store.fetch(id: expired.id)?.memory == "expired")
        #expect(try await store.fetchHistory(memoryId: nil, userId: nil).isEmpty)
    }

    @Test("resolveSupersessionHead follows chains and rejects missing, deleted, dangling and cyclic chains")
    func resolveHead() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let extractor = makeExtractor(llm: ScriptedLLMProvider(), store: store)

        let head = MemoryItem(memory: "v3", vector: [1])
        let middle = MemoryItem(memory: "v2", vector: [1], supersededById: head.id)
        let first = MemoryItem(memory: "v1", vector: [1], supersededById: middle.id)
        for item in [head, middle, first] { try await store.save(item: item) }
        #expect(try await extractor.resolveSupersessionHead(for: first.id).id == head.id)
        #expect(try await extractor.resolveSupersessionHead(for: head.id).id == head.id)

        let missing = UUID()
        await #expect(throws: ArchonMemoryError.supersessionTargetInvalid(missing)) {
            try await extractor.resolveSupersessionHead(for: missing)
        }
        let deleted = MemoryItem(memory: "gone", vector: [1], isDeleted: true)
        try await store.save(item: deleted)
        await #expect(throws: ArchonMemoryError.supersessionTargetInvalid(deleted.id)) {
            try await extractor.resolveSupersessionHead(for: deleted.id)
        }
        let toDeleted = MemoryItem(memory: "points at deleted", vector: [1], supersededById: deleted.id)
        try await store.save(item: toDeleted)
        await #expect(throws: ArchonMemoryError.supersessionChainBroken(deleted.id)) {
            try await extractor.resolveSupersessionHead(for: toDeleted.id)
        }

        let aID = UUID(), bID = UUID()
        try await store.save(item: MemoryItem(id: aID, memory: "a", vector: [1], supersededById: bID))
        try await store.save(item: MemoryItem(id: bID, memory: "b", vector: [1], supersededById: aID))
        await #expect(throws: ArchonMemoryError.supersessionChainBroken(aID)) {
            try await extractor.resolveSupersessionHead(for: aID)
        }
        let selfID = UUID()
        try await store.save(item: MemoryItem(id: selfID, memory: "self", vector: [1], supersededById: selfID))
        await #expect(throws: ArchonMemoryError.supersessionChainBroken(selfID)) {
            try await extractor.resolveSupersessionHead(for: selfID)
        }
    }

    @Test("DELETE tombstones only when the policy allows it and ignores unusable targets")
    func deleteOperation() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let item = MemoryItem(memory: "obsolete fact", vector: [1, 0], userId: "u")
        try await store.save(item: item)
        let llm = ScriptedLLMProvider()
        let operations = [
            MemoryOperation(event: .delete, memory: "", id: item.id.uuidString),
            MemoryOperation(event: .delete, memory: "", id: "garbage"),
            MemoryOperation(event: .delete, memory: "", id: UUID().uuidString),
            MemoryOperation(event: .delete, memory: "", id: nil)
        ]
        try await llm.script(operations: operations)

        let guarded = makeExtractor(llm: llm, store: store, policy: MemoryExtractionPolicy(allowAutomaticDeletion: false))
        let refused = try await guarded.extractAndApply(messages: [Message(role: .user, content: "forget it")], userId: "u")
        #expect(refused.changes.isEmpty && refused.affectedItems.isEmpty)
        #expect(try await store.fetch(id: item.id)?.isDeleted == false)

        let permissive = makeExtractor(llm: llm, store: store, policy: MemoryExtractionPolicy(allowAutomaticDeletion: true))
        let applied = try await permissive.extractAndApply(messages: [Message(role: .user, content: "forget it")], userId: "u")
        #expect(applied.changes == [operations[0]], "only the resolvable target is reported as executed")
        #expect(applied.affectedItems.isEmpty)
        #expect(try await store.fetch(id: item.id)?.isDeleted == true)
        let history = try await store.fetchHistory(memoryId: item.id, userId: nil)
        #expect(history.count == 1 && history[0].action == .delete && history[0].oldMemory == "obsolete fact")
    }

    @Test("Provider failures propagate and leave the store untouched")
    func providerFailures() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let failingLLM = makeExtractor(llm: ScriptedLLMProvider(json: nil), store: store)
        await #expect(throws: VerificationProviderError.self) {
            try await failingLLM.extractAndApply(messages: [Message(role: .user, content: "hi")])
        }
        let malformed = makeExtractor(llm: ScriptedLLMProvider(json: #"{"memory_operations": [{"event": "EXPLODE", "memory": "x"}]}"#), store: store)
        await #expect(throws: DecodingError.self) {
            try await malformed.extractAndApply(messages: [Message(role: .user, content: "hi")])
        }
        let failingEmbedder = makeExtractor(llm: ScriptedLLMProvider(json: #"{"memory_operations": []}"#), store: store, embedding: FailingEmbeddingProvider())
        await #expect(throws: VerificationProviderError.self) {
            try await failingEmbedder.extractAndApply(messages: [Message(role: .user, content: "hi")])
        }
        #expect(try await store.fetchAll(filters: MemoryFilter(includeDeleted: true, activeAt: nil), limit: nil, offset: nil).isEmpty)
    }

    @Test("DialogueSummarizer builds the right prompt and falls back to an extractive summary")
    func summarizer() async throws {
        let llm = ScriptedLLMProvider(json: #"{"summary": "They discussed tea."}"#)
        let summarizer = DialogueSummarizer(llmProvider: llm)
        let messages = [Message(role: .user, content: "I like tea"), Message(role: .assistant, content: "Green or black?")]

        // Empty input never calls the provider.
        #expect(try await summarizer.summarize(messages: []) == "")
        #expect(try await summarizer.summarize(messages: [], priorSummary: "kept") == "kept")
        #expect(await llm.prompts.isEmpty)

        #expect(try await summarizer.summarize(messages: messages) == "They discussed tea.")
        let fresh = try #require(await llm.prompts.last)
        #expect(fresh.contains("Dialogue:\nUser: I like tea\nAssistant: Green or black?"))
        #expect(!fresh.contains("Existing Summary"))

        #expect(try await summarizer.summarize(messages: messages, priorSummary: "Earlier chat.") == "They discussed tea.")
        let rolling = try #require(await llm.prompts.last)
        #expect(rolling.contains("Existing Summary:\nEarlier chat.") && rolling.contains("New Dialogue Turns:\nUser: I like tea"))
        _ = try await summarizer.summarize(messages: messages, priorSummary: "")
        #expect(await llm.prompts.last == fresh, "an empty prior summary uses the fresh-summary prompt")

        // Fallbacks: provider error, null summary, empty summary. Only the first three turns are quoted.
        let four = messages + [Message(role: .user, content: "Black"), Message(role: .assistant, content: "Fourth")]
        let expected = "Summary of 4 conversation turns: I like tea; Green or black?; Black"
        for json in [nil, #"{"summary": null}"#, #"{"summary": ""}"#, "{}"] as [String?] {
            #expect(try await DialogueSummarizer(llmProvider: ScriptedLLMProvider(json: json)).summarize(messages: four) == expected)
        }
        #expect(try await DialogueSummarizer(llmProvider: MockLLMProvider()).summarize(messages: four) == expected)
    }
}

@Suite("Verification: embedding and LLM providers")
struct ProviderVerificationTests {
    @Test("MockEmbeddingProvider returns in-process deterministic unit vectors of the configured dimension")
    func mockEmbedding() async throws {
        #expect(MockEmbeddingProvider().vectorDimension == 128)
        let provider = MockEmbeddingProvider(vectorDimension: 16)
        let first = try await provider.embed(text: "hello world")
        #expect(first.count == 16)
        #expect(first == (try await provider.embed(text: "hello world")))
        #expect(abs(VectorMath.cosineSimilarity(first, first) - 1) < 1e-5)
        #expect(first.allSatisfy { $0.isFinite && $0 >= 0 })
        let batch = try await provider.embed(batch: ["hello world", "", "other"])
        #expect(batch.count == 3 && batch[0] == first && batch.allSatisfy { $0.count == 16 })
        #expect(try await provider.embed(batch: []).isEmpty)
        #expect(try await MockEmbeddingProvider(vectorDimension: 0).embed(text: "x").isEmpty)
    }

    @Test("MockLLMProvider replays its operations for extraction and decodes '{}' for other schemas")
    func mockLLM() async throws {
        struct AllOptional: Codable, Sendable, Equatable { let value: String? }
        struct Required: Codable, Sendable { let value: String }
        let operations = [MemoryOperation(event: .add, memory: "fact")]
        var provider = MockLLMProvider(mockOperations: operations)
        #expect(MockLLMProvider().mockOperations.isEmpty)
        #expect(try await provider.generateStructuredOutput(prompt: "p", responseSchema: StructuredExtractionResponse.self).memoryOperations == operations)
        provider.mockOperations = []
        #expect(try await provider.generateStructuredOutput(prompt: "p", responseSchema: StructuredExtractionResponse.self).memoryOperations.isEmpty)
        #expect(try await provider.generateStructuredOutput(prompt: "p", responseSchema: AllOptional.self) == AllOptional(value: nil))
        await #expect(throws: DecodingError.self) {
            try await provider.generateStructuredOutput(prompt: "p", responseSchema: Required.self)
        }
    }

    @Test("ArchonMemoryProviderAdapter forwards prompt, schema, results and errors to the wrapped provider")
    func providerAdapter() async throws {
        let scripted = ScriptedLLMProvider(json: #"{"answer": "yes", "count": 2}"#)
        let adapter = ArchonMemoryProviderAdapter(provider: scripted)
        #expect(try await adapter.generateStructuredOutput(prompt: "the prompt", responseSchema: Payload.self) == Payload(answer: "yes", count: 2))
        #expect(await scripted.prompts == ["the prompt"])
        await scripted.script(nil)
        await #expect(throws: VerificationProviderError.self) {
            try await adapter.generateStructuredOutput(prompt: "again", responseSchema: Payload.self)
        }
        // The adapter is usable wherever an LLMProvider is required.
        let client = try await F.makeClient(llm: adapter)
        await scripted.script(#"{"memory_operations": [{"event": "ADD", "memory": "adapter fact"}]}"#)
        #expect(try await client.add(messages: [Message(role: .user, content: "hi")], userId: "u").affectedItems.map(\.memory) == ["adapter fact"])
    }

    @Test("OpenAIProvider builds authenticated embedding requests and decodes vectors")
    func openAIEmbeddings() async throws {
        #expect(OpenAIProvider(apiKey: "k").modelName == "gpt-4o-mini")
        #expect(OpenAIProvider(apiKey: "k").embeddingModelName == "text-embedding-3-small")
        #expect(OpenAIProvider(apiKey: "k").vectorDimension == 1536)

        let body = try JSONSerialization.data(withJSONObject: ["data": [["embedding": [0.5, 1.5]], ["embedding": [2.0, -1.0]]]])
        let host = VerificationURLProtocol.makeHost(.init(body: body))
        let provider = OpenAIProvider(apiKey: "sk-test", modelName: "chat-m", embeddingModelName: "embed-m", vectorDimension: 2, baseURL: URL(string: "https://\(host)/v1")!)
        #expect(provider.modelName == "chat-m" && provider.embeddingModelName == "embed-m" && provider.vectorDimension == 2)

        #expect(try await provider.embed(batch: ["a", "b"]) == [[0.5, 1.5], [2.0, -1.0]])
        #expect(try await provider.embed(text: "a") == [0.5, 1.5], "single embed returns the first vector")

        let requests = VerificationURLProtocol.requests(for: host)
        #expect(requests.count == 2)
        let request = try #require(requests.first)
        #expect(request.url.absoluteString == "https://\(host)/v1/embeddings" && request.method == "POST")
        #expect(request.headers["Authorization"] == "Bearer sk-test" && request.headers["Content-Type"] == "application/json")
        let sent = try jsonObject(request.body)
        #expect(sent["model"] as? String == "embed-m" && sent["input"] as? [String] == ["a", "b"])
        #expect(try jsonObject(requests[1].body)["input"] as? [String] == ["a"])
    }

    @Test("OpenAIProvider surfaces HTTP, shape and empty-result failures as typed NSErrors")
    func openAIEmbeddingErrors() async throws {
        func provider(_ stub: VerificationURLProtocol.Stub) -> OpenAIProvider {
            OpenAIProvider(apiKey: "k", baseURL: URL(string: "https://\(VerificationURLProtocol.makeHost(stub))/v1")!)
        }
        var caught: (any Error)?
        do { _ = try await provider(.init(status: 401, body: Data("{}".utf8))).embed(batch: ["a"]) } catch { caught = error }
        #expect(nsError(caught)?.domain == "ArchonMemory.OpenAIProvider" && nsError(caught)?.code == 2)

        caught = nil
        do { _ = try await provider(.init(body: Data(#"{"unexpected": true}"#.utf8))).embed(batch: ["a"]) } catch { caught = error }
        #expect(nsError(caught)?.domain == "ArchonMemory.OpenAIProvider" && nsError(caught)?.code == 3)

        caught = nil
        do { _ = try await provider(.init(body: Data(#"{"data": []}"#.utf8))).embed(text: "a") } catch { caught = error }
        #expect(nsError(caught)?.domain == "ArchonMemory.OpenAIProvider" && nsError(caught)?.code == 1)

        caught = nil
        do { _ = try await provider(.init(body: Data("not json".utf8))).embed(batch: ["a"]) } catch { caught = error }
        #expect(caught != nil && nsError(caught)?.domain != "ArchonMemory.OpenAIProvider", "JSON parse errors propagate unchanged")
    }

    @Test("OpenAIProvider chat completions send a JSON-mode request and decode the message content")
    func openAIChat() async throws {
        let content = #"{"answer": "forty-two", "count": 42}"#
        let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
        let host = VerificationURLProtocol.makeHost(.init(body: body))
        let provider = OpenAIProvider(apiKey: "sk-chat", modelName: "chat-m", baseURL: URL(string: "https://\(host)/v1")!)
        #expect(try await provider.generateStructuredOutput(prompt: "What is it?", responseSchema: Payload.self) == Payload(answer: "forty-two", count: 42))

        let request = try #require(VerificationURLProtocol.requests(for: host).first)
        #expect(request.url.absoluteString == "https://\(host)/v1/chat/completions" && request.method == "POST")
        #expect(request.headers["Authorization"] == "Bearer sk-chat")
        let sent = try jsonObject(request.body)
        #expect(sent["model"] as? String == "chat-m")
        #expect((sent["response_format"] as? [String: String]) == ["type": "json_object"])
        #expect(sent["temperature"] as? Double == 0.1)
        let messages = try #require(sent["messages"] as? [[String: String]])
        #expect(messages.map { $0["role"] } == ["system", "user"] && messages.last?["content"] == "What is it?")

        func failing(_ stub: VerificationURLProtocol.Stub) async -> (any Error)? {
            let provider = OpenAIProvider(apiKey: "k", baseURL: URL(string: "https://\(VerificationURLProtocol.makeHost(stub))/v1")!)
            do { _ = try await provider.generateStructuredOutput(prompt: "p", responseSchema: Payload.self); return nil } catch { return error }
        }
        #expect(nsError(await failing(.init(status: 500)))?.code == 4)
        #expect(nsError(await failing(.init(body: Data(#"{"choices": []}"#.utf8))))?.code == 5)
        let wrongShape = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": #"{"answer": 1}"#]]]])
        #expect(await failing(.init(body: wrongShape)) is DecodingError)
    }

    @Test("OpenAIProvider performs no request under ZeroCloudMode")
    func openAIZeroCloud() async throws {
        let host = VerificationURLProtocol.makeHost(.init(body: Data(#"{"data": []}"#.utf8)))
        let provider = OpenAIProvider(apiKey: "k", baseURL: URL(string: "https://\(host)/v1")!)
        await ArchonNetworkSecurity.withZeroCloud {
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "OpenAI embeddings")) {
                try await provider.embed(batch: ["a"])
            }
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "OpenAI embeddings")) {
                try await provider.embed(text: "a")
            }
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "OpenAI chat completions")) {
                try await provider.generateStructuredOutput(prompt: "p", responseSchema: Payload.self)
            }
        }
        #expect(VerificationURLProtocol.requests(for: host).isEmpty)
    }

    @Test("OllamaProvider builds local requests, normalizes embeddings and decodes chat content")
    func ollama() async throws {
        let defaults = OllamaProvider()
        #expect(defaults.modelName == "llama3:latest" && defaults.embeddingModelName == "nomic-embed-text" && defaults.vectorDimension == 768)

        let embedHost = VerificationURLProtocol.makeHost(.init(body: Data(#"{"embedding": [3.0, 4.0]}"#.utf8)))
        let embedder = OllamaProvider(modelName: "chat-m", embeddingModelName: "embed-m", vectorDimension: 2, baseURL: URL(string: "http://\(embedHost)")!)
        let vector = try await embedder.embed(text: "hello")
        #expect(abs(vector[0] - 0.6) < 1e-6 && abs(vector[1] - 0.8) < 1e-6, "embeddings are L2-normalized")
        #expect(try await embedder.embed(batch: ["a", "b"]).count == 2)
        #expect(try await embedder.embed(batch: []).isEmpty)
        let embedRequests = VerificationURLProtocol.requests(for: embedHost)
        #expect(embedRequests.count == 3)
        #expect(embedRequests[0].url.absoluteString == "http://\(embedHost)/api/embeddings" && embedRequests[0].method == "POST")
        let sentEmbed = try jsonObject(embedRequests[0].body)
        #expect(sentEmbed["model"] as? String == "embed-m" && sentEmbed["prompt"] as? String == "hello")

        let chatBody = try JSONSerialization.data(withJSONObject: ["message": ["role": "assistant", "content": #"{"answer": "local", "count": 1}"#]])
        let chatHost = VerificationURLProtocol.makeHost(.init(body: chatBody))
        let chat = OllamaProvider(modelName: "chat-m", baseURL: URL(string: "http://\(chatHost)")!)
        #expect(try await chat.generateStructuredOutput(prompt: "Q", responseSchema: Payload.self) == Payload(answer: "local", count: 1))
        let chatRequest = try #require(VerificationURLProtocol.requests(for: chatHost).first)
        #expect(chatRequest.url.absoluteString == "http://\(chatHost)/api/chat")
        let sentChat = try jsonObject(chatRequest.body)
        #expect(sentChat["model"] as? String == "chat-m" && sentChat["format"] as? String == "json" && sentChat["stream"] as? Bool == false)
        #expect((sentChat["messages"] as? [[String: String]])?.last == ["role": "user", "content": "Q"])
    }

    @Test("OllamaProvider reports HTTP and shape failures with distinct error codes")
    func ollamaErrors() async throws {
        func provider(_ stub: VerificationURLProtocol.Stub) -> OllamaProvider {
            OllamaProvider(baseURL: URL(string: "http://\(VerificationURLProtocol.makeHost(stub))")!)
        }
        func code(_ operation: () async throws -> Void) async -> Int? {
            do { try await operation(); return nil } catch {
                let ns = error as NSError
                return ns.domain == "ArchonMemory.OllamaProvider" ? ns.code : -1
            }
        }
        #expect(await code { _ = try await provider(.init(status: 503)).embed(text: "a") } == 1)
        #expect(await code { _ = try await provider(.init(body: Data(#"{"embedding": "nope"}"#.utf8))).embed(text: "a") } == 2)
        #expect(await code { _ = try await provider(.init(status: 404)).generateStructuredOutput(prompt: "p", responseSchema: Payload.self) } == 3)
        #expect(await code { _ = try await provider(.init(body: Data(#"{"message": {}}"#.utf8))).generateStructuredOutput(prompt: "p", responseSchema: Payload.self) } == 4)
        #expect(await code { _ = try await provider(.init(body: Data(#"{"embedding": [1.0]}"#.utf8))).embed(batch: ["a"]) } == nil)
    }

    @Test("OllamaProvider under ZeroCloudMode only talks to explicit http loopback endpoints")
    func ollamaZeroCloud() async throws {
        let host = VerificationURLProtocol.makeHost(.init(body: Data(#"{"embedding": [1.0]}"#.utf8)))
        for url in ["http://\(host)", "https://localhost:11434", "http://192.168.1.10:11434"] {
            let provider = OllamaProvider(baseURL: URL(string: url)!)
            await ArchonNetworkSecurity.withZeroCloud {
                await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "Ollama")) {
                    try await provider.embed(text: "a")
                }
                await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "Ollama")) {
                    try await provider.embed(batch: ["a"])
                }
                await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "Ollama")) {
                    try await provider.generateStructuredOutput(prompt: "p", responseSchema: Payload.self)
                }
            }
        }
        #expect(VerificationURLProtocol.requests(for: host).isEmpty)

        // A loopback endpoint passes the policy gate: the failure that follows is a transport
        // error from the closed port (nothing listens on port 9), not a policy violation.
        let loopback = OllamaProvider(baseURL: URL(string: "http://127.0.0.1:9")!)
        var caught: (any Error)?
        await ArchonNetworkSecurity.withZeroCloud {
            do { _ = try await loopback.embed(text: "a") } catch { caught = error }
        }
        #expect(caught != nil && !(caught is ArchonNetworkPolicyError))
    }

    @Test("AppleFoundationModelProvider embedding contract (NaturalLanguage availability is platform-bound)")
    func appleEmbedding() async throws {
        let provider = AppleFoundationModelProvider()
        if let embedding = NLEmbedding.wordEmbedding(for: .english) {
            // The system word-embedding asset is present: assert real behavior.
            #expect(provider.vectorDimension == embedding.dimension)
            let zero = try await provider.embed(text: "   \n ")
            #expect(zero == [Float](repeating: 0, count: provider.vectorDimension))
            let vector = try await provider.embed(text: "coffee tea")
            #expect(vector.count == provider.vectorDimension)
            #expect(abs(VectorMath.cosineSimilarity(vector, vector) - 1) < 1e-4, "known words yield a unit vector")
            #expect(vector == (try await provider.embed(text: "coffee   tea")), "whitespace runs are ignored")
            let related = VectorMath.cosineSimilarity(vector, try await provider.embed(text: "espresso"))
            let unrelated = VectorMath.cosineSimilarity(vector, try await provider.embed(text: "bulldozer"))
            #expect(related > unrelated)
            let unknown = try await provider.embed(text: "zzqqxxyyzz")
            #expect(unknown == [Float](repeating: 0, count: provider.vectorDimension), "out-of-vocabulary input is the zero vector")
            #expect(try await provider.embed(batch: ["coffee tea", ""]) == [vector, zero])
        } else {
            // No asset on this runtime: the provider must fail closed with a typed error.
            #expect(provider.vectorDimension == 512)
            await #expect(throws: MemoryFoundationProviderError.embeddingUnavailable) { try await provider.embed(text: "coffee") }
            await #expect(throws: MemoryFoundationProviderError.embeddingUnavailable) { try await provider.embed(batch: ["coffee"]) }
        }
    }

    @Test("AppleFoundationModelProvider rejects blank prompts and fails closed without a system model")
    func appleStructuredOutput() async throws {
        let provider = AppleFoundationModelProvider()
        for prompt in ["", "  \n\t "] {
            await #expect(throws: MemoryFoundationProviderError.invalidStructuredResponse) {
                try await provider.generateStructuredOutput(prompt: prompt, responseSchema: Payload.self)
            }
        }
        // Platform-bound: Apple Intelligence is not available on CI simulators/VMs. The contract
        // is that the call either returns a decoded value or throws one of the typed errors.
        do {
            let value = try await provider.generateStructuredOutput(prompt: #"Return {"answer":"ok","count":1}"#, responseSchema: Payload.self)
            #expect(!value.answer.isEmpty)
        } catch let error as MemoryFoundationProviderError {
            #expect([.modelUnavailable, .invalidStructuredResponse].contains(error))
        } catch {
            // The iOS 27 simulator reports the system model as available but the session itself
            // fails; that framework error is propagated unchanged rather than swallowed.
            #expect((error as NSError).domain.contains("FoundationModels"), "unexpected error: \(error)")
        }
    }
}
