import Foundation
import Testing
@testable import ArchonMemory

/// Shared fixtures for the ArchonMemory verification suites. Nothing here
/// replaces the system under test: stores are the real GRDB-backed actors
/// (in-memory or temp-file SQLite) and the embedding provider is a
/// deterministic bag-of-words hasher so ranking assertions are reproducible.
enum VerificationFixtures {
    static let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    static func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("archon-memory-verification-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeClient(
        llm: any LLMProvider = MockLLMProvider(),
        embedding: any EmbeddingProvider = KeywordEmbeddingProvider(),
        vectorStore: (any VectorStore)? = nil,
        graphStore: (any GraphStore)? = nil,
        workspaceID: String = "verification-\(UUID().uuidString)",
        customExtractionPrompt: String? = nil,
        extractionPolicy: MemoryExtractionPolicy = .standard,
        retrievalPolicy: MemoryRetrievalPolicy = .standard
    ) async throws -> ArchonClient {
        try await ArchonClient(config: ArchonConfig(
            llmProvider: llm,
            embeddingProvider: embedding,
            customVectorStore: try vectorStore ?? LocalVectorStore(inMemory: true),
            customGraphStore: try graphStore ?? LocalGraphStore(inMemory: true),
            enableAutoSync: false,
            enableSpotlightIndexing: false,
            workspaceID: workspaceID,
            customExtractionPrompt: customExtractionPrompt,
            extractionPolicy: extractionPolicy,
            retrievalPolicy: retrievalPolicy
        ))
    }
}

/// Deterministic external-dependency stand-in: hashes lowercase words into a
/// fixed number of buckets (FNV-1a), so texts that share words have a higher
/// cosine similarity. Stable across processes, unlike `MockEmbeddingProvider`.
struct KeywordEmbeddingProvider: EmbeddingProvider {
    let vectorDimension: Int

    init(vectorDimension: Int = 64) {
        self.vectorDimension = vectorDimension
    }

    func embed(text: String) async throws -> [Float] {
        var vector = [Float](repeating: 0, count: vectorDimension)
        for word in text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted) where !word.isEmpty {
            var hash: UInt64 = 0xcbf29ce484222325
            for byte in word.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x100000001b3
            }
            vector[Int(hash % UInt64(vectorDimension))] += 1
        }
        return VectorMath.normalize(vector)
    }

    func embed(batch: [String]) async throws -> [[Float]] {
        var result: [[Float]] = []
        for text in batch { result.append(try await embed(text: text)) }
        return result
    }
}

struct VerificationProviderError: Error, Equatable {}

/// Embedding dependency that always fails, for error-propagation tests.
struct FailingEmbeddingProvider: EmbeddingProvider {
    let vectorDimension = 4
    func embed(text: String) async throws -> [Float] { throw VerificationProviderError() }
    func embed(batch: [String]) async throws -> [[Float]] { throw VerificationProviderError() }
}

/// LLM dependency that records prompts and replays a scripted JSON payload.
actor ScriptedLLMProvider: LLMProvider {
    private(set) var prompts: [String] = []
    private var json: String?

    init(json: String? = nil) {
        self.json = json
    }

    func script(_ json: String?) {
        self.json = json
    }

    func script(operations: [MemoryOperation]) throws {
        let data = try JSONEncoder().encode(StructuredExtractionResponse(memoryOperations: operations))
        self.json = String(decoding: data, as: UTF8.self)
    }

    func generateStructuredOutput<T: Decodable & Sendable>(
        prompt: String,
        responseSchema: T.Type
    ) async throws -> T {
        prompts.append(prompt)
        guard let json else { throw VerificationProviderError() }
        return try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
}

/// A `VectorStore` that is not a `LocalVectorStore`: it forwards the required
/// protocol surface to a real store and deliberately does not implement the
/// optional requirements, so the protocol-extension defaults are exercised.
struct ForwardingVectorStore: VectorStore {
    let base: LocalVectorStore

    func save(item: MemoryItem) async throws { try await base.save(item: item) }
    func saveBatch(items: [MemoryItem]) async throws { try await base.saveBatch(items: items) }
    func search(query: String?, vector: [Float]?, limit: Int, filters: MemoryFilter?) async throws -> [SearchResult] {
        try await base.search(query: query, vector: vector, limit: limit, filters: filters)
    }
    func fetch(id: UUID) async throws -> MemoryItem? { try await base.fetch(id: id) }
    func fetchAll(filters: MemoryFilter?, limit: Int?, offset: Int?) async throws -> [MemoryItem] {
        try await base.fetchAll(filters: filters, limit: limit, offset: offset)
    }
    func delete(id: UUID) async throws { try await base.delete(id: id) }
    func deleteAll(userId: String?, agentId: String?, runId: String?) async throws {
        try await base.deleteAll(userId: userId, agentId: agentId, runId: runId)
    }
    func reset() async throws { try await base.reset() }
    func logHistory(item: MemoryHistoryItem) async throws { try await base.logHistory(item: item) }
    func fetchHistory(memoryId: UUID?, userId: String?) async throws -> [MemoryHistoryItem] {
        try await base.fetchHistory(memoryId: memoryId, userId: userId)
    }
    func fetchPendingSyncItems() async throws -> [MemoryItem] { try await base.fetchPendingSyncItems() }
    func markSynced(ids: [UUID]) async throws { try await base.markSynced(ids: ids) }
    func saveDocument(doc: DocumentItem) async throws { try await base.saveDocument(doc: doc) }
    func searchDocuments(query: String?, vector: [Float]?, limit: Int, userId: String?) async throws -> [DocumentItem] {
        try await base.searchDocuments(query: query, vector: vector, limit: limit, userId: userId)
    }
    func logRecallMessage(message: RecallMessage) async throws { try await base.logRecallMessage(message: message) }
    func fetchRecallMessages(userId: String?, agentId: String?, runId: String?, limit: Int?) async throws -> [RecallMessage] {
        try await base.fetchRecallMessages(userId: userId, agentId: agentId, runId: runId, limit: limit)
    }
    func saveSummary(summary: ConversationSummary) async throws { try await base.saveSummary(summary: summary) }
    func fetchSummary(userId: String?, agentId: String?, runId: String?) async throws -> ConversationSummary? {
        try await base.fetchSummary(userId: userId, agentId: agentId, runId: runId)
    }
}

/// A `GraphStore` implementing only the required members, to exercise the
/// protocol-extension defaults for id lookups and relation deletion.
actor MinimalGraphStore: GraphStore {
    private(set) var entities: [Entity] = []
    private(set) var relations: [Relation] = []

    func saveEntity(_ entity: Entity) async throws { entities.append(entity) }
    func fetchEntity(name: String, userId: String?) async throws -> Entity? { entities.first { $0.name == name } }
    func fetchEntities(userId: String?) async throws -> [Entity] { entities }
    func saveRelation(_ relation: Relation) async throws { relations.append(relation) }
    func fetchRelations(from sourceEntityId: UUID) async throws -> [(relation: Relation, target: Entity)] { [] }
    func fetchTriples(userId: String?) async throws -> [GraphTriple] { [] }
    func deleteEntity(id: UUID) async throws { entities.removeAll { $0.id == id } }
    func deleteAll(userId: String?, agentId: String?, runId: String?) async throws {
        entities.removeAll()
        relations.removeAll()
    }
    func fetchPendingSyncGraph() async throws -> (entities: [Entity], relations: [Relation]) { ([], []) }
    func markGraphSynced(entityIds: [UUID], relationIds: [UUID]) async throws {}
}
