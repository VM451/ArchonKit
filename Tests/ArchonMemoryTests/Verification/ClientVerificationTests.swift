import Foundation
import Testing
@testable import ArchonMemory

private typealias F = VerificationFixtures

@Suite("Verification: ArchonClient lifecycle and memory CRUD")
struct ClientLifecycleVerificationTests {
    @Test("Client wires its collaborators and registers under its workspace")
    func initWiresCollaborators() async throws {
        let vectorStore = try LocalVectorStore(inMemory: true)
        let graphStore = try LocalGraphStore(inMemory: true)
        let workspace = "wiring-\(UUID().uuidString)"
        let client = try await F.makeClient(vectorStore: vectorStore, graphStore: graphStore, workspaceID: workspace)

        let config = await client.config
        let chunker = await client.chunker
        let knowledgeBaseIndex = await client.knowledgeBaseIndex
        #expect(config.workspaceID == workspace)
        #expect(await client.vectorStore as? LocalVectorStore === vectorStore)
        #expect(await client.graphStore as? LocalGraphStore === graphStore)
        #expect(await client.syncEngine == nil)
        #expect(await client.spotlightIndexer === CoreSpotlightIndexer.shared)
        #expect(await client.ragRetriever.index === knowledgeBaseIndex)
        #expect(chunker.chunkSize == 500)
        #expect(chunker.chunkOverlap == 100)
        // The public extractor and summarizer are live collaborators.
        #expect(try await client.extractor.extractAndApply(messages: []).changes.isEmpty)
        #expect(try await client.summarizer.summarize(messages: [], priorSummary: "kept") == "kept")

        #expect(await ArchonClientIntentRegistry.shared.current(for: workspace) === client)
        await ArchonClientIntentRegistry.shared.unregister(for: workspace)
        #expect(await ArchonClientIntentRegistry.shared.current(for: workspace) == nil)
    }

    @Test("Intent registry isolates workspaces and supports replace and unregister")
    func registry() async throws {
        let registry = ArchonClientIntentRegistry()
        #expect(await registry.current() == nil)
        let first = try await F.makeClient()
        let second = try await F.makeClient()
        await registry.register(first)
        await registry.register(second, for: "other")
        #expect(await registry.current() === first)
        #expect(await registry.current(for: "default") === first)
        #expect(await registry.current(for: "other") === second)
        #expect(await registry.current(for: "missing") == nil)
        await registry.register(second)
        #expect(await registry.current() === second)
        await registry.unregister()
        #expect(await registry.current() == nil)
        #expect(await registry.current(for: "other") === second)
        await registry.unregister(for: "never-registered")
        #expect(await registry.current(for: "other") === second)
    }

    @Test("enableAutoSync without a CloudKit container fails closed", arguments: [nil, "", "   \n"] as [String?])
    func autoSyncRequiresContainer(containerId: String?) async throws {
        let config = ArchonConfig(
            llmProvider: MockLLMProvider(),
            embeddingProvider: KeywordEmbeddingProvider(),
            customVectorStore: try LocalVectorStore(inMemory: true),
            customGraphStore: try LocalGraphStore(inMemory: true),
            cloudKitContainerId: containerId,
            enableAutoSync: true,
            workspaceID: "autosync-\(UUID().uuidString)"
        )
        await #expect(throws: ArchonMemoryError.invalidConfiguration("enableAutoSync requires cloudKitContainerId.")) {
            _ = try await ArchonClient(config: config)
        }
        #expect(await ArchonClientIntentRegistry.shared.current(for: config.workspaceID) == nil)
    }

    @Test("databasePath creates sibling memory and graph databases that survive reopen")
    func databasePathPersistence() async throws {
        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("memory.sqlite").path
        let llm = ScriptedLLMProvider()
        try await llm.script(operations: [MemoryOperation(event: .add, memory: "Ada lives in London")])
        func open() async throws -> ArchonClient {
            try await ArchonClient(config: ArchonConfig(
                llmProvider: llm, embeddingProvider: KeywordEmbeddingProvider(),
                databasePath: path, workspaceID: "persist-\(UUID().uuidString)"
            ))
        }

        let first = try await open()
        let changes = try await first.add(messages: [Message(role: .user, content: "Ada lives in London")], userId: "u")
        let id = try #require(changes.affectedItems.first?.id)
        try await first.updateCoreBlock(key: "persona", value: "helper", userId: "u")
        #expect(FileManager.default.fileExists(atPath: path))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("memory-graph.sqlite").path))

        let second = try await open()
        #expect(try await second.get(id: id)?.memory == "Ada lives in London")
        #expect(try await second.getRelations(userId: "u") == [
            GraphTriple(sourceEntityName: "Ada", sourceEntityType: "Person", relationshipType: "lives_in", targetEntityName: "London", targetEntityType: "Location")
        ])
        #expect(try await second.coreBlock(userId: "u") == ["persona": "helper"])
        #expect(try await second.history(memoryId: id).map(\.action) == [.add])
        #expect(try await second.recall(userId: "u").map(\.content) == ["Ada lives in London"])
    }

    @Test("add(memory:) persists scope, metadata, vector, hash and an ADD history row")
    func addMemory() async throws {
        let client = try await F.makeClient()
        let item = try await client.add(memory: "Prefers green tea", userId: "u", agentId: "a", runId: "r", metadata: ["source": "chat"])
        #expect(item.memory == "Prefers green tea")
        #expect(item.userId == "u" && item.agentId == "a" && item.runId == "r")
        #expect(item.metadata == ["source": "chat"])
        #expect(item.vector == (try await KeywordEmbeddingProvider().embed(text: "Prefers green tea")))
        #expect(item.hash == MemoryItem.computeHash(for: "Prefers green tea"))

        let stored = try #require(try await client.get(id: item.id))
        #expect(stored.memory == item.memory && stored.vector == item.vector && stored.metadata == item.metadata)
        #expect(stored.userId == "u" && stored.agentId == "a" && stored.runId == "r" && stored.version == 1)
        let history = try await client.history(memoryId: item.id)
        #expect(history.count == 1)
        #expect(history.first?.action == .add && history.first?.newMemory == "Prefers green tea" && history.first?.oldMemory == nil && history.first?.userId == "u")
        #expect(try await client.get(id: UUID()) == nil)
    }

    @Test("A failing embedding dependency propagates and stores nothing")
    func embeddingFailureIsAtomic() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let client = try await F.makeClient(embedding: FailingEmbeddingProvider(), vectorStore: store)
        await #expect(throws: VerificationProviderError.self) { try await client.add(memory: "x") }
        await #expect(throws: VerificationProviderError.self) { try await client.batchAdd(memories: ["a", "b"]) }
        await #expect(throws: VerificationProviderError.self) { try await client.search(query: "x") }
        await #expect(throws: VerificationProviderError.self) { try await client.ingest(content: "body", title: "t") }
        #expect(try await store.fetchAll(filters: MemoryFilter(includeDeleted: true, activeAt: nil)).isEmpty)
        #expect(try await client.history().isEmpty)
        #expect(try await store.fetchAllDocuments(userId: nil).isEmpty)
    }

    @Test("batchAdd keeps input order, scope and one history row per item; empty input is a no-op")
    func batchAdd() async throws {
        let client = try await F.makeClient()
        let items = try await client.batchAdd(memories: ["one fact", "two fact", "three fact"], userId: "u", metadata: ["batch": "1"])
        #expect(items.map(\.memory) == ["one fact", "two fact", "three fact"])
        #expect(items.allSatisfy { $0.userId == "u" && $0.metadata == ["batch": "1"] })
        #expect(Set(items.map(\.id)).count == 3)
        #expect(try await client.history(userId: "u").count == 3)
        #expect(try await client.getAll(userId: "u").count == 3)
        #expect(try await client.batchAdd(memories: []).isEmpty)
        #expect(try await client.history().count == 3)
    }

    @Test("search ranks the lexically and semantically matching memory first and is scope-isolated")
    func searchRanking() async throws {
        let client = try await F.makeClient(embedding: KeywordEmbeddingProvider(vectorDimension: 256))
        let tea = try await client.add(memory: "Grace prefers green tea every morning", userId: "u1")
        _ = try await client.add(memory: "Ada climbs granite walls in summer", userId: "u1")
        let other = try await client.add(memory: "Linus prefers green tea as well", userId: "u2")

        let results = try await client.search(query: "green tea", userId: "u1")
        #expect(results.first?.item.id == tea.id)
        #expect(results.allSatisfy { $0.item.userId == "u1" })
        let top = try #require(results.first)
        #expect(top.score > 0)
        #expect(try #require(top.vectorSimilarity) > 0)
        #expect(try #require(top.textRank) > 0)
        #expect(results.map(\.score) == results.map(\.score).sorted(by: >))

        #expect(try await client.search(query: "green tea", userId: "u2").map(\.item.id) == [other.id])
        #expect(try await client.search(query: "green tea", userId: "nobody").isEmpty)
        #expect(try await client.search(query: "green tea", userId: "u1", limit: 0).isEmpty)
        #expect(try await client.search(query: "green tea", limit: 1).count == 1)
        // A successful search bumps the access counter of what it returned.
        #expect(try #require(try await client.get(id: other.id)).accessCount >= 1)
    }

    @Test("search agentId and runId scopes filter results")
    func searchAgentRunScope() async throws {
        let client = try await F.makeClient()
        let a = try await client.add(memory: "shared topic alpha", userId: "u", agentId: "agent-1", runId: "run-1")
        let b = try await client.add(memory: "shared topic beta", userId: "u", agentId: "agent-2", runId: "run-2")
        #expect(try await client.search(query: "shared topic", agentId: "agent-1").map(\.item.id) == [a.id])
        #expect(try await client.search(query: "shared topic", runId: "run-2").map(\.item.id) == [b.id])
        #expect(try await client.search(query: "shared topic", userId: "u", agentId: "agent-1", runId: "run-2").isEmpty)
        #expect(try await client.getAll(agentId: "agent-2").map(\.id) == [b.id])
        #expect(try await client.getAll(runId: "run-1").map(\.id) == [a.id])
    }

    @Test("Result limits are validated against the retrieval policy")
    func limitValidation() async throws {
        let client = try await F.makeClient(retrievalPolicy: MemoryRetrievalPolicy(maximumResults: 2))
        _ = try await client.batchAdd(memories: ["alpha one", "alpha two", "alpha three"])
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("limit must be non-negative")) {
            try await client.search(query: "alpha", limit: -1)
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("limit must be at most 2")) {
            try await client.search(query: "alpha", limit: 3)
        }
        #expect(try await client.search(query: "alpha", limit: 2).count == 2)
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("limit must be at most 2")) {
            try await client.getAll(limit: 3)
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("limit must be non-negative")) {
            try await client.getAll(limit: -1)
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("offset must be non-negative")) {
            try await client.getAll(limit: 1, offset: -1)
        }
        // With no explicit limit the policy maximum bounds the page.
        #expect(try await client.getAll().count == 2)
        #expect(try await client.getAll(limit: 0).isEmpty)
        // searchMemory uses a fixed limit of 5, which this policy rejects.
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("limit must be at most 2")) {
            try await client.searchMemory(query: "alpha")
        }
    }

    @Test("A zero-result retrieval policy disables reads without failing")
    func zeroResultPolicy() async throws {
        let client = try await F.makeClient(retrievalPolicy: MemoryRetrievalPolicy(maximumResults: 0))
        _ = try await client.add(memory: "alpha")
        #expect(try await client.getAll().isEmpty)
        #expect(try await client.search(query: "alpha", limit: 0).isEmpty)
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("limit must be at most 0")) {
            try await client.search(query: "alpha", limit: 1)
        }
    }

    @Test("getAll without a limit works when the retrieval policy exceeds the storage page cap")
    func getAllWithLargePolicy() async throws {
        // Regression: maximumResults above the store's 500-row page cap made the
        // parameterless getAll() throw invalidSearchRequest for a limit the caller never passed.
        let client = try await F.makeClient(retrievalPolicy: MemoryRetrievalPolicy(maximumResults: 1_000))
        _ = try await client.batchAdd(memories: ["one", "two", "three"])
        #expect(try await client.getAll().count == 3)
        #expect(try await client.getAll(limit: 500).count == 3)
    }

    @Test("includeDeleted retrieval policy surfaces tombstones in getAll")
    func includeDeletedPolicy() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let strict = try await F.makeClient(vectorStore: store)
        let lenient = try await F.makeClient(vectorStore: store, retrievalPolicy: MemoryRetrievalPolicy(includeDeleted: true))
        let item = try await strict.add(memory: "temporary fact")
        try await strict.delete(id: item.id)
        #expect(try await strict.getAll().isEmpty)
        let tombstones = try await lenient.getAll()
        #expect(tombstones.map(\.id) == [item.id])
        #expect(tombstones.first?.isDeleted == true)
    }

    @Test("getAll paginates newest-first without overlap")
    func getAllPagination() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let client = try await F.makeClient(vectorStore: store)
        for index in 0..<5 {
            try await store.save(item: MemoryItem(memory: "fact \(index)", userId: "u", createdAt: F.epoch.addingTimeInterval(Double(index))))
        }
        #expect(try await client.getAll(userId: "u", limit: 2, offset: 0).map(\.memory) == ["fact 4", "fact 3"])
        #expect(try await client.getAll(userId: "u", limit: 2, offset: 2).map(\.memory) == ["fact 2", "fact 1"])
        #expect(try await client.getAll(userId: "u", limit: 2, offset: 4).map(\.memory) == ["fact 0"])
        #expect(try await client.getAll(userId: "u", limit: 2, offset: 5).isEmpty)
        #expect(try await client.getAll(userId: "u").count == 5)
    }

    @Test("update rewrites text, hash, vector and version and records old and new text")
    func update() async throws {
        let client = try await F.makeClient(embedding: KeywordEmbeddingProvider(vectorDimension: 256))
        let original = try await client.add(memory: "Lives in Paris", userId: "u")
        let updated = try await client.update(id: original.id, memory: "Lives in Berlin")
        #expect(updated.id == original.id)
        #expect(updated.memory == "Lives in Berlin")
        #expect(updated.hash == MemoryItem.computeHash(for: "Lives in Berlin"))
        #expect(updated.vector != original.vector)
        #expect(updated.version == original.version + 1)
        #expect(updated.updatedAt >= original.updatedAt)
        #expect(updated.userId == "u")

        #expect(try await client.get(id: original.id)?.memory == "Lives in Berlin")
        #expect(try await client.search(query: "Berlin", userId: "u").map(\.item.id) == [original.id])
        #expect(try await client.search(query: "Paris", userId: "u").isEmpty)
        let history = try await client.history(memoryId: original.id)
        #expect(Set(history.map(\.action)) == [.add, .update])
        let entry = try #require(history.first { $0.action == .update })
        #expect(entry.oldMemory == "Lives in Paris" && entry.newMemory == "Lives in Berlin" && entry.userId == "u")

        let missing = UUID()
        await #expect(throws: ArchonMemoryError.memoryNotFound(missing)) {
            try await client.update(id: missing, memory: "x")
        }
        #expect(try await client.history().count == 2)
    }

    @Test("delete and forget tombstone the record, drop it from reads and log once", arguments: [true, false])
    func deleteAndForget(useForget: Bool) async throws {
        let client = try await F.makeClient()
        let item = try await client.add(memory: "Disposable secret fact", userId: "u")
        if useForget { try await client.forget(id: item.id) } else { try await client.delete(id: item.id) }

        #expect(try await client.get(id: item.id)?.isDeleted == true)
        #expect(try await client.getAll(userId: "u").isEmpty)
        #expect(try await client.search(query: "Disposable secret fact", userId: "u").isEmpty)
        let history = try await client.history(memoryId: item.id)
        let entry = try #require(history.first { $0.action == .delete })
        #expect(entry.oldMemory == "Disposable secret fact" && entry.newMemory == nil && entry.userId == "u")

        // Deleting an unknown id is a silent no-op with no audit noise.
        let before = try await client.history().count
        if useForget { try await client.forget(id: UUID()) } else { try await client.delete(id: UUID()) }
        #expect(try await client.history().count == before)
    }

    @Test("deleteAll removes only the requested scope from memories and graph and audits each item")
    func deleteAllScoped() async throws {
        let graph = try LocalGraphStore(inMemory: true)
        let client = try await F.makeClient(graphStore: graph)
        let mine = try await client.batchAdd(memories: ["mine one", "mine two"], userId: "u1")
        let theirs = try await client.add(memory: "theirs one", userId: "u2")
        try await graph.saveEntity(Entity(name: "Mine", userId: "u1"))
        try await graph.saveEntity(Entity(name: "Theirs", userId: "u2"))

        try await client.deleteAll(userId: "u1")
        #expect(try await client.getAll(userId: "u1").isEmpty)
        #expect(try await client.getAll(userId: "u2").map(\.id) == [theirs.id])
        #expect(try await client.getEntities(userId: "u1").isEmpty)
        #expect(try await client.getEntities(userId: "u2").map(\.name) == ["Theirs"])
        let deletes = try await client.history(userId: "u1").filter { $0.action == .delete }
        #expect(Set(deletes.map(\.memoryId)) == Set(mine.map(\.id)))
        #expect(try await client.history(userId: "u2").allSatisfy { $0.action == .add })

        try await client.deleteAll()
        #expect(try await client.getAll().isEmpty)
        #expect(try await client.getEntities().isEmpty)
    }

    @Test("deleteAll audits superseded versions that it tombstones")
    func deleteAllAuditsSupersededVersions() async throws {
        // Regression: the pre-delete snapshot used the default "active now" filter, so
        // superseded versions were tombstoned without a DELETE history row.
        let llm = ScriptedLLMProvider()
        let client = try await F.makeClient(llm: llm)
        let original = try await client.add(memory: "Lives in Paris", userId: "u")
        try await llm.script(operations: [MemoryOperation(event: .update, memory: "Lives in Berlin", id: original.id.uuidString)])
        let head = try #require(try await client.add(messages: [Message(role: .user, content: "I moved to Berlin")], userId: "u").affectedItems.first)

        try await client.deleteAll(userId: "u")
        #expect(try await client.get(id: original.id)?.isDeleted == true)
        #expect(try await client.get(id: head.id)?.isDeleted == true)
        let deleted = try await client.history(userId: "u").filter { $0.action == .delete }
        #expect(Set(deleted.map(\.memoryId)) == [original.id, head.id])
    }

    @Test("reset wipes memories, history, documents, working blocks, recall, summaries, feedback and derived indexes")
    func reset() async throws {
        let llm = ScriptedLLMProvider()
        try await llm.script(operations: [MemoryOperation(event: .add, memory: "Ada lives in London")])
        let client = try await F.makeClient(llm: llm)
        _ = try await client.add(messages: [Message(role: .user, content: "Ada lives in London")], userId: "u")
        _ = try await client.ingest(content: "Document body about gardening", title: "Garden", userId: "u")
        try await client.updateCoreBlock(key: "persona", value: "helper", userId: "u")
        _ = try await client.summarize(messages: [Message(role: .user, content: "hello")], userId: "u")
        let snapshot = try #require(CompetitiveResearchSeed.initialSnapshots().first)
        _ = try await client.ingestCompetitiveResearch(snapshot)
        try await client.recordFeedback(MemoryFeedbackEvent(insightID: snapshot.insights[0].id, kind: .accepted))
        let knowledgeBaseIndex = await client.knowledgeBaseIndex
        #expect(await knowledgeBaseIndex.count() > 0)

        try await client.reset()
        #expect(try await client.getAll().isEmpty)
        #expect(try await client.history().isEmpty)
        #expect(try await client.searchDocuments(query: "gardening").isEmpty)
        #expect(try await client.coreBlock(userId: "u").isEmpty)
        #expect(try await client.recall(userId: "u").isEmpty)
        #expect(try await client.getConversationSummary(userId: "u") == nil)
        #expect(try await client.feedback().isEmpty)
        #expect(try await client.getEntities().isEmpty)
        #expect(try await client.getRelations().isEmpty)
        #expect(await knowledgeBaseIndex.count() == 0)
        #expect(await client.competitiveResearchSnapshots().isEmpty)
        #expect(await client.providerProfile(for: snapshot.providerID) == nil)
        #expect(try await client.searchCompetitiveInsights(query: snapshot.insights[0].claim).isEmpty)
        // The client stays usable after a reset.
        let again = try await client.add(memory: "fresh start")
        #expect(try await client.getAll().map(\.id) == [again.id])
    }

    @Test("history filters by memory and user and returns newest first")
    func historyFilters() async throws {
        let client = try await F.makeClient()
        let a = try await client.add(memory: "a", userId: "u1")
        let b = try await client.add(memory: "b", userId: "u2")
        _ = try await client.update(id: a.id, memory: "a2")
        #expect(try await client.history(memoryId: a.id).count == 2)
        #expect(try await client.history(memoryId: b.id).map(\.action) == [.add])
        #expect(try await client.history(userId: "u2").map(\.memoryId) == [b.id])
        #expect(try await client.history(memoryId: a.id, userId: "u2").isEmpty)
        let all = try await client.history()
        #expect(all.count == 3)
        #expect(all.map(\.timestamp) == all.map(\.timestamp).sorted(by: >))
    }

    @Test("export is decodable JSON scoped to the user and includes tombstones")
    func exportScoping() async throws {
        let llm = ScriptedLLMProvider()
        try await llm.script(operations: [MemoryOperation(event: .add, memory: "Ada lives in London")])
        let client = try await F.makeClient(llm: llm)
        let kept = try #require(try await client.add(messages: [Message(role: .user, content: "Ada lives in London")], userId: "u1").affectedItems.first)
        let removed = try await client.add(memory: "to be removed", userId: "u1")
        try await client.delete(id: removed.id)
        _ = try await client.add(memory: "someone else", userId: "u2")
        let documents = try await client.ingest(content: "Export me", title: "Doc", userId: "u1")

        let export = try JSONDecoder().decode(ArchonMemoryExport.self, from: try await client.export(userId: "u1"))
        #expect(Set(export.memories.map(\.id)) == [kept.id, removed.id])
        #expect(export.memories.first { $0.id == removed.id }?.isDeleted == true)
        #expect(export.history.allSatisfy { $0.userId == "u1" })
        #expect(export.history.count == 3)
        #expect(export.entities.map(\.name).sorted() == ["Ada", "London"])
        #expect(export.relations.map(\.relationshipType) == ["lives_in"])
        #expect(export.documents.map(\.id) == documents.map(\.id))

        let everything = try JSONDecoder().decode(ArchonMemoryExport.self, from: try await client.export())
        #expect(everything.memories.count == 3)
        let nobody = try JSONDecoder().decode(ArchonMemoryExport.self, from: try await client.export(userId: "nobody"))
        #expect(nobody.memories.isEmpty && nobody.history.isEmpty && nobody.entities.isEmpty && nobody.documents.isEmpty)
        let scoped = try JSONDecoder().decode(ArchonMemoryExport.self, from: try await client.export(agentId: "no-agent", runId: "no-run"))
        #expect(scoped.memories.isEmpty)
    }

    @Test("export keeps superseded versions of a fact so a backup preserves the chain")
    func exportIncludesSupersededVersions() async throws {
        // Regression: export filtered with the default "active now" predicate and silently
        // dropped every superseded (validTo-in-the-past) version from the backup.
        let llm = ScriptedLLMProvider()
        let client = try await F.makeClient(llm: llm)
        let original = try await client.add(memory: "Lives in Paris", userId: "u")
        try await llm.script(operations: [MemoryOperation(event: .update, memory: "Lives in Berlin", id: original.id.uuidString)])
        let head = try #require(try await client.add(messages: [Message(role: .user, content: "I moved to Berlin")], userId: "u").affectedItems.first)

        let export = try JSONDecoder().decode(ArchonMemoryExport.self, from: try await client.export(userId: "u"))
        #expect(Set(export.memories.map(\.id)) == [original.id, head.id])
        let superseded = try #require(export.memories.first { $0.id == original.id })
        #expect(superseded.supersededById == head.id)
        #expect(superseded.validTo != nil)
        // Live reads still only see the head.
        #expect(try await client.getAll(userId: "u").map(\.id) == [head.id])
    }

    @Test("Core blocks are scoped per user and exposed through both protocol existentials")
    func coreBlocks() async throws {
        let client = try await F.makeClient()
        #expect(try await client.coreBlock.isEmpty)
        try await client.updateCoreBlock(key: "persona", value: "global")
        try await client.updateCoreBlock(key: "persona", value: "ada", userId: "ada")
        try await client.updateCoreBlock(key: "persona", value: "ada-v2", userId: "ada")
        #expect(try await client.coreBlock == ["persona": "global"])
        #expect(try await client.coreBlock(userId: nil) == ["persona": "global"])
        #expect(try await client.coreBlock(userId: "ada") == ["persona": "ada-v2"])
        #expect(try await client.coreBlock(userId: "grace").isEmpty)

        let manager: any CoreMemoryManager = client
        try await manager.updateCoreBlock(key: "human", value: "via manager")
        #expect(try await manager.coreBlock == ["persona": "global", "human": "via manager"])
        let tool: any MemoryAgentTool = client
        try await tool.updateCoreBlock(key: "human", value: "via tool")
        #expect(try await client.coreBlock["human"] == "via tool")
    }

    @Test("searchMemory renders one bullet per hit and an empty string for no hits")
    func searchMemory() async throws {
        let client = try await F.makeClient(embedding: KeywordEmbeddingProvider(vectorDimension: 256))
        #expect(try await client.searchMemory(query: "anything") == "")
        _ = try await client.add(memory: "Grace prefers green tea")
        let tool: any MemoryAgentTool = client
        #expect(try await tool.searchMemory(query: "green tea") == "- Grace prefers green tea")
    }

    @Test("A non-local vector store degrades core blocks to empty and relies on protocol defaults")
    func customVectorStoreDefaults() async throws {
        let base = try LocalVectorStore(inMemory: true)
        let forwarding = ForwardingVectorStore(base: base)
        let client = try await F.makeClient(vectorStore: forwarding)
        try await client.updateCoreBlock(key: "persona", value: "ignored", userId: "u")
        #expect(try await client.coreBlock(userId: "u").isEmpty)
        #expect(try await client.coreBlock.isEmpty)
        #expect(try await base.getCoreMemoryBlock(userId: "u").isEmpty)

        // Protocol-extension defaults.
        try await base.saveDocument(doc: DocumentItem(title: "T", content: "C"))
        #expect(try await forwarding.fetchAllDocuments(userId: nil).isEmpty)
        try await forwarding.saveFeedback(event: MemoryFeedbackEvent(insightID: UUID(), kind: .accepted))
        #expect(try await forwarding.fetchFeedback(insightID: nil, userId: nil, limit: nil).isEmpty)
        #expect(try await base.fetchFeedback(insightID: nil, userId: nil, limit: nil).isEmpty)
        let item = try await client.add(memory: "through the forwarder")
        #expect(try await forwarding.fetchAll(filters: nil).map(\.id) == [item.id])
    }

    @Test("sync without a CloudKit engine is a no-op that leaves pending uploads untouched")
    func syncWithoutEngine() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let client = try await F.makeClient(vectorStore: store)
        let item = try await client.add(memory: "pending")
        try await client.sync()
        #expect(try await store.fetchPendingSyncItems().map(\.id) == [item.id])
    }

    @Test("Concurrent writers and readers on one client lose no writes")
    func concurrentWritesAndReads() async throws {
        let client = try await F.makeClient()
        let ids = try await withThrowingTaskGroup(of: UUID?.self) { group in
            for index in 0..<40 {
                group.addTask { try await client.add(memory: "concurrent fact number \(index)", userId: "u").id }
                group.addTask { _ = try await client.search(query: "concurrent fact", userId: "u", limit: 5); return nil }
                group.addTask { try await client.updateCoreBlock(key: "k\(index)", value: "\(index)", userId: "u"); return nil }
            }
            var ids: Set<UUID> = []
            for try await id in group { if let id { ids.insert(id) } }
            return ids
        }
        #expect(ids.count == 40)
        #expect(Set(try await client.getAll(userId: "u").map(\.id)) == ids)
        #expect(try await client.history(userId: "u").count == 40)
        #expect(try await client.coreBlock(userId: "u").count == 40)
    }
}
