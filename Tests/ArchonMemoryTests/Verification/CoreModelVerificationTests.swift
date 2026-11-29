import Foundation
import Testing
@testable import ArchonMemory

private typealias F = VerificationFixtures

@Suite("Verification: core value types")
struct CoreModelVerificationTests {
    // MARK: ArchonConfig & policies

    @Test("ArchonConfig stores every option and normalises a blank workspace")
    func configStoresOptions() throws {
        let vectorStore = try LocalVectorStore(inMemory: true)
        let graphStore = try LocalGraphStore(inMemory: true)
        let config = ArchonConfig(
            llmProvider: MockLLMProvider(),
            embeddingProvider: MockEmbeddingProvider(vectorDimension: 7),
            customVectorStore: vectorStore,
            customGraphStore: graphStore,
            cloudKitContainerId: "iCloud.example",
            enableAutoSync: true,
            enableSpotlightIndexing: true,
            cloudKitChangeTokenPath: "/tmp/token.data",
            databasePath: "/tmp/db.sqlite",
            workspaceID: "team-a",
            customExtractionPrompt: "prompt {{conversation}}",
            extractionPolicy: MemoryExtractionPolicy(maxCandidates: 3),
            retrievalPolicy: MemoryRetrievalPolicy(maximumResults: 9, includeDeleted: true)
        )
        #expect(config.llmProvider is MockLLMProvider)
        #expect(config.embeddingProvider.vectorDimension == 7)
        #expect(config.customVectorStore as? LocalVectorStore === vectorStore)
        #expect(config.customGraphStore as? LocalGraphStore === graphStore)
        #expect(config.cloudKitContainerId == "iCloud.example")
        #expect(config.cloudKitChangeTokenPath == "/tmp/token.data")
        #expect(config.enableAutoSync)
        #expect(config.enableSpotlightIndexing)
        #expect(config.databasePath == "/tmp/db.sqlite")
        #expect(config.workspaceID == "team-a")
        #expect(config.customExtractionPrompt == "prompt {{conversation}}")
        #expect(config.extractionPolicy.maxCandidates == 3)
        #expect(config.retrievalPolicy == MemoryRetrievalPolicy(maximumResults: 9, includeDeleted: true))

        #expect(ArchonConfig(llmProvider: MockLLMProvider(), embeddingProvider: MockEmbeddingProvider(), workspaceID: "  \n ").workspaceID == "default")
        #expect(ArchonConfig(llmProvider: MockLLMProvider(), embeddingProvider: MockEmbeddingProvider(), workspaceID: "").workspaceID == "default")
    }

    @Test("ArchonConfig defaults are local-first and its properties are mutable")
    func configDefaultsAndMutation() {
        var config = ArchonConfig(llmProvider: MockLLMProvider(), embeddingProvider: MockEmbeddingProvider())
        #expect(config.customVectorStore == nil)
        #expect(config.customGraphStore == nil)
        #expect(config.cloudKitContainerId == nil)
        #expect(config.cloudKitChangeTokenPath == nil)
        #expect(config.enableAutoSync == false)
        #expect(config.enableSpotlightIndexing == false)
        #expect(config.databasePath == nil)
        #expect(config.workspaceID == "default")
        #expect(config.customExtractionPrompt == nil)
        #expect(config.extractionPolicy == .standard)
        #expect(config.retrievalPolicy == .standard)

        config.workspaceID = "changed"
        config.enableAutoSync = true
        config.databasePath = "/x"
        #expect(config.workspaceID == "changed")
        #expect(config.enableAutoSync)
        #expect(config.databasePath == "/x")
    }

    @Test("Extraction and retrieval policies clamp, default and round-trip")
    func policies() throws {
        let standardExtraction = MemoryExtractionPolicy.standard
        #expect(standardExtraction.maxCandidates == 10)
        #expect(standardExtraction.enableGraphExtraction)
        #expect(standardExtraction.allowAutomaticDeletion == false)
        #expect(MemoryExtractionPolicy(maxCandidates: -5).maxCandidates == 0)
        #expect(MemoryExtractionPolicy(maxCandidates: Int.min).maxCandidates == 0)
        let custom = MemoryExtractionPolicy(maxCandidates: 4, enableGraphExtraction: false, allowAutomaticDeletion: true)
        #expect(try F.roundTrip(custom) == custom)
        #expect(custom != standardExtraction)

        let standardRetrieval = MemoryRetrievalPolicy.standard
        #expect(standardRetrieval.maximumResults == 100)
        #expect(standardRetrieval.includeDeleted == false)
        #expect(MemoryRetrievalPolicy(maximumResults: -1).maximumResults == 0)
        let retrieval = MemoryRetrievalPolicy(maximumResults: 12, includeDeleted: true)
        #expect(try F.roundTrip(retrieval) == retrieval)
    }

    // MARK: Memory items

    @Test("MemoryItem defaults, explicit fields, hashing and Codable")
    func memoryItem() throws {
        let before = Date()
        let defaults = MemoryItem(memory: "Likes tea")
        #expect(defaults.memory == "Likes tea")
        #expect(defaults.hash == MemoryItem.computeHash(for: "Likes tea"))
        #expect(defaults.vector.isEmpty)
        #expect(defaults.userId == nil && defaults.agentId == nil && defaults.runId == nil)
        #expect(defaults.metadata.isEmpty)
        #expect(defaults.validFrom >= before)
        #expect(defaults.validTo == nil)
        #expect(defaults.supersededById == nil)
        #expect(defaults.accessCount == 0)
        #expect(defaults.lastAccessedAt >= before)
        #expect(defaults.scoreWeight == 1.0)
        #expect(defaults.createdAt >= before && defaults.updatedAt >= before)
        #expect(defaults.isDeleted == false)
        #expect(defaults.version == 1)

        let id = UUID()
        let successor = UUID()
        let item = MemoryItem(
            id: id, memory: "m", hash: "custom-hash", vector: [1, 2], userId: "u", agentId: "a", runId: "r",
            metadata: ["k": "v"], validFrom: F.epoch, validTo: F.epoch.addingTimeInterval(10),
            supersededById: successor, accessCount: 3, lastAccessedAt: F.epoch.addingTimeInterval(1),
            scoreWeight: 2.5, createdAt: F.epoch.addingTimeInterval(2), updatedAt: F.epoch.addingTimeInterval(3),
            isDeleted: true, version: 9
        )
        #expect(item.id == id)
        #expect(item.hash == "custom-hash")
        #expect(item.vector == [1, 2])
        #expect(item.userId == "u" && item.agentId == "a" && item.runId == "r")
        #expect(item.metadata == ["k": "v"])
        #expect(item.validFrom == F.epoch)
        #expect(item.validTo == F.epoch.addingTimeInterval(10))
        #expect(item.supersededById == successor)
        #expect(item.accessCount == 3)
        #expect(item.lastAccessedAt == F.epoch.addingTimeInterval(1))
        #expect(item.scoreWeight == 2.5)
        #expect(item.createdAt == F.epoch.addingTimeInterval(2))
        #expect(item.updatedAt == F.epoch.addingTimeInterval(3))
        #expect(item.isDeleted)
        #expect(item.version == 9)
        #expect(try F.roundTrip(item) == item)
        #expect(Set([item, item]).count == 1)
    }

    @Test("computeHash is SHA-256 of the trimmed, lowercased text")
    func computeHash() {
        // Known SHA-256 test vectors.
        #expect(MemoryItem.computeHash(for: "abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(MemoryItem.computeHash(for: "") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(MemoryItem.computeHash(for: "  ABC \n") == MemoryItem.computeHash(for: "abc"))
        #expect(MemoryItem.computeHash(for: "abd") != MemoryItem.computeHash(for: "abc"))
        #expect(MemoryItem.computeHash(for: "héllo 🌍").count == 64)
    }

    @Test("MemoryFilter stores scope, metadata and temporal options")
    func memoryFilter() throws {
        let filter = MemoryFilter(userId: "u", agentId: "a", runId: "r", metadata: ["k": "v"], includeDeleted: true, activeAt: nil)
        #expect(filter.userId == "u" && filter.agentId == "a" && filter.runId == "r")
        #expect(filter.metadata == ["k": "v"])
        #expect(filter.includeDeleted)
        #expect(filter.activeAt == nil)
        let before = Date()
        let defaults = MemoryFilter()
        #expect(defaults.userId == nil && defaults.agentId == nil && defaults.runId == nil && defaults.metadata == nil)
        #expect(defaults.includeDeleted == false)
        #expect(try #require(defaults.activeAt) >= before)
        #expect(try F.roundTrip(filter) == filter)
    }

    @Test("SearchResult exposes the item identity and optional score components")
    func searchResult() throws {
        let item = MemoryItem(memory: "x")
        let result = SearchResult(item: item, score: 0.5, vectorSimilarity: 0.4, textRank: 0.3)
        #expect(result.id == item.id)
        #expect(result.item == item)
        #expect(result.score == 0.5)
        #expect(result.vectorSimilarity == 0.4)
        #expect(result.textRank == 0.3)
        let bare = SearchResult(item: item, score: 1)
        #expect(bare.vectorSimilarity == nil && bare.textRank == nil)
        #expect(try F.roundTrip(result) == result)
    }

    @Test("MemoryHistoryItem and MemoryAction carry audit fields and stable raw values")
    func history() throws {
        #expect(MemoryAction.add.rawValue == "ADD")
        #expect(MemoryAction.update.rawValue == "UPDATE")
        #expect(MemoryAction.delete.rawValue == "DELETE")
        #expect(MemoryAction(rawValue: "ADD") == .add)
        #expect(MemoryAction(rawValue: "add") == nil)

        let id = UUID()
        let memoryId = UUID()
        let entry = MemoryHistoryItem(id: id, memoryId: memoryId, action: .update, oldMemory: "old", newMemory: "new", timestamp: F.epoch, userId: "u")
        #expect(entry.id == id && entry.memoryId == memoryId)
        #expect(entry.action == .update)
        #expect(entry.oldMemory == "old" && entry.newMemory == "new")
        #expect(entry.timestamp == F.epoch)
        #expect(entry.userId == "u")
        let defaults = MemoryHistoryItem(memoryId: memoryId, action: .add)
        #expect(defaults.oldMemory == nil && defaults.newMemory == nil && defaults.userId == nil)
        #expect(try F.roundTrip(entry) == entry)
    }

    // MARK: Conversation types

    @Test("Message, Message.Role, MemoryTier and RecallMessage")
    func messages() throws {
        #expect(Message.Role.user.rawValue == "user")
        #expect(Message.Role.assistant.rawValue == "assistant")
        #expect(Message.Role.system.rawValue == "system")
        #expect(Message.Role(rawValue: "system") == .system)
        #expect(Message.Role(rawValue: "tool") == nil)

        let id = UUID()
        let message = Message(id: id, role: .assistant, content: "hi", timestamp: F.epoch, metadata: ["k": "v"])
        #expect(message.id == id && message.role == .assistant && message.content == "hi")
        #expect(message.timestamp == F.epoch && message.metadata == ["k": "v"])
        #expect(Message(role: .user, content: "x").metadata.isEmpty)
        #expect(try F.roundTrip(message) == message)

        #expect(MemoryTier.working.rawValue == "working")
        #expect(MemoryTier.recall.rawValue == "recall")
        #expect(MemoryTier.archival.rawValue == "archival")
        #expect(MemoryTier(rawValue: "archival") == .archival)
        #expect(MemoryTier(rawValue: "cold") == nil)

        var recall = RecallMessage(id: id, role: .system, content: "c", userId: "u", agentId: "a", runId: "r", timestamp: F.epoch)
        #expect(recall.id == id && recall.role == .system && recall.content == "c")
        #expect(recall.userId == "u" && recall.agentId == "a" && recall.runId == "r" && recall.timestamp == F.epoch)
        #expect(try F.roundTrip(recall) == recall)
        recall.content = "edited"
        #expect(recall.content == "edited")
        let defaults = RecallMessage(role: .user, content: "d")
        #expect(defaults.userId == nil && defaults.agentId == nil && defaults.runId == nil)
    }

    @Test("ConversationSummary stores scope, counters and timestamps")
    func conversationSummary() throws {
        let id = UUID()
        let summary = ConversationSummary(
            id: id, userId: "u", agentId: "a", runId: "r", summary: "s", messageCount: 4,
            lastMessageTimestamp: F.epoch, createdAt: F.epoch.addingTimeInterval(1), updatedAt: F.epoch.addingTimeInterval(2)
        )
        #expect(summary.id == id)
        #expect(summary.userId == "u" && summary.agentId == "a" && summary.runId == "r")
        #expect(summary.summary == "s" && summary.messageCount == 4)
        #expect(summary.lastMessageTimestamp == F.epoch)
        #expect(summary.createdAt == F.epoch.addingTimeInterval(1))
        #expect(summary.updatedAt == F.epoch.addingTimeInterval(2))
        #expect(try F.roundTrip(summary) == summary)
        let defaults = ConversationSummary(summary: "d", messageCount: 0)
        #expect(defaults.userId == nil && defaults.agentId == nil && defaults.runId == nil)
    }

    @Test("CoreMemoryBlock update and remove mutate blocks and bump updatedAt")
    func coreMemoryBlock() throws {
        var block = CoreMemoryBlock(blocks: ["persona": "helper"], updatedAt: F.epoch)
        #expect(block.blocks == ["persona": "helper"])
        #expect(block.updatedAt == F.epoch)
        block.update(key: "human", value: "Ada")
        #expect(block.blocks == ["persona": "helper", "human": "Ada"])
        #expect(block.updatedAt > F.epoch)
        block.update(key: "human", value: "Grace")
        #expect(block.blocks["human"] == "Grace")
        block.remove(key: "persona")
        #expect(block.blocks == ["human": "Grace"])
        block.remove(key: "missing")
        #expect(block.blocks == ["human": "Grace"])
        #expect(CoreMemoryBlock().blocks.isEmpty)
        #expect(try F.roundTrip(block) == block)
    }

    // MARK: Graph & documents

    @Test("Entity, Relation and GraphTriple defaults and explicit fields")
    func graphModels() throws {
        let id = UUID()
        let entity = Entity(
            id: id, name: "Ada", type: "Person", userId: "u", agentId: "a", runId: "r", metadata: ["k": "v"],
            createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(1), isDeleted: true, version: 3
        )
        #expect(entity.id == id && entity.name == "Ada" && entity.type == "Person")
        #expect(entity.userId == "u" && entity.agentId == "a" && entity.runId == "r")
        #expect(entity.metadata == ["k": "v"])
        #expect(entity.createdAt == F.epoch && entity.updatedAt == F.epoch.addingTimeInterval(1))
        #expect(entity.isDeleted && entity.version == 3)
        let entityDefaults = Entity(name: "X")
        #expect(entityDefaults.type == "Concept" && entityDefaults.version == 1 && !entityDefaults.isDeleted)
        #expect(entityDefaults.userId == nil && entityDefaults.metadata.isEmpty)
        #expect(try F.roundTrip(entity) == entity)

        let source = UUID()
        let target = UUID()
        let relation = Relation(
            id: id, sourceEntityId: source, targetEntityId: target, relationshipType: "knows", userId: "u",
            metadata: ["since": "2020"], weight: 0.25, createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(1),
            isDeleted: true, version: 4
        )
        #expect(relation.id == id && relation.sourceEntityId == source && relation.targetEntityId == target)
        #expect(relation.relationshipType == "knows" && relation.userId == "u")
        #expect(relation.metadata == ["since": "2020"] && relation.weight == 0.25)
        #expect(relation.createdAt == F.epoch && relation.updatedAt == F.epoch.addingTimeInterval(1))
        #expect(relation.isDeleted && relation.version == 4)
        let relationDefaults = Relation(sourceEntityId: source, targetEntityId: target, relationshipType: "r")
        #expect(relationDefaults.weight == 1.0 && relationDefaults.version == 1 && !relationDefaults.isDeleted)
        #expect(try F.roundTrip(relation) == relation)

        let triple = GraphTriple(sourceEntityName: "Ada", sourceEntityType: "Person", relationshipType: "lives_in", targetEntityName: "London", targetEntityType: "Location")
        #expect(triple.sourceEntityName == "Ada" && triple.sourceEntityType == "Person")
        #expect(triple.relationshipType == "lives_in")
        #expect(triple.targetEntityName == "London" && triple.targetEntityType == "Location")
        let tripleDefaults = GraphTriple(sourceEntityName: "A", relationshipType: "r", targetEntityName: "B")
        #expect(tripleDefaults.sourceEntityType == "Concept" && tripleDefaults.targetEntityType == "Concept")
        #expect(try F.roundTrip(triple) == triple)
    }

    @Test("DocumentItem defaults, explicit fields and Codable")
    func documentItem() throws {
        let id = UUID()
        let document = DocumentItem(
            id: id, title: "T", url: "https://example.com", content: "C", chunkIndex: 2, totalChunks: 5, vector: [0.5],
            tags: ["a"], userId: "u", metadata: ["k": "v"], createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(1), isDeleted: true
        )
        #expect(document.id == id && document.title == "T" && document.url == "https://example.com" && document.content == "C")
        #expect(document.chunkIndex == 2 && document.totalChunks == 5 && document.vector == [0.5])
        #expect(document.tags == ["a"] && document.userId == "u" && document.metadata == ["k": "v"])
        #expect(document.createdAt == F.epoch && document.updatedAt == F.epoch.addingTimeInterval(1) && document.isDeleted)
        let defaults = DocumentItem(title: "T", content: "C")
        #expect(defaults.url == nil && defaults.chunkIndex == 0 && defaults.totalChunks == 1)
        #expect(defaults.vector.isEmpty && defaults.tags.isEmpty && defaults.userId == nil && !defaults.isDeleted)
        #expect(try F.roundTrip(document) == document)
    }

    // MARK: Extraction payloads

    @Test("MemoryOperation and its Event raw values decode the LLM wire format")
    func memoryOperation() throws {
        #expect(MemoryOperation.Event.add.rawValue == "ADD")
        #expect(MemoryOperation.Event.update.rawValue == "UPDATE")
        #expect(MemoryOperation.Event.delete.rawValue == "DELETE")
        #expect(MemoryOperation.Event.noChange.rawValue == "NO_CHANGE")
        #expect(MemoryOperation.Event(rawValue: "NO_CHANGE") == .noChange)
        #expect(MemoryOperation.Event(rawValue: "noop") == nil)

        let operation = MemoryOperation(event: .update, memory: "new", oldMemory: "old", id: "abc", metadata: ["k": "v"])
        #expect(operation.event == .update && operation.memory == "new" && operation.oldMemory == "old")
        #expect(operation.id == "abc" && operation.metadata == ["k": "v"])
        let defaults = MemoryOperation(event: .add, memory: "m")
        #expect(defaults.oldMemory == nil && defaults.id == nil && defaults.metadata == nil)
        #expect(try F.roundTrip(operation) == operation)

        let wire = #"{"memory_operations":[{"event":"ADD","memory":"Likes tea"},{"event":"DELETE","memory":"","id":"x"}]}"#
        let response = try JSONDecoder().decode(StructuredExtractionResponse.self, from: Data(wire.utf8))
        #expect(response.memoryOperations == [
            MemoryOperation(event: .add, memory: "Likes tea"),
            MemoryOperation(event: .delete, memory: "", id: "x")
        ])
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(StructuredExtractionResponse(memoryOperations: [defaults]))) as? [String: Any]
        #expect(encoded?.keys.sorted() == ["memory_operations"])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(StructuredExtractionResponse.self, from: Data(#"{"memoryOperations":[]}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MemoryOperation.self, from: Data(#"{"event":"MERGE","memory":"m"}"#.utf8))
        }
    }

    @Test("MemoryChangeset decodes legacy payloads without a skipped key")
    func memoryChangeset() throws {
        let operation = MemoryOperation(event: .add, memory: "m")
        let item = MemoryItem(memory: "m")
        let skip = MemoryExtractionSkip(operation: operation, reason: .invalidTargetID(nil))
        #expect(skip.operation == operation && skip.reason == .invalidTargetID(nil))
        let changeset = MemoryChangeset(changes: [operation], affectedItems: [item], skipped: [skip])
        #expect(changeset.changes == [operation] && changeset.affectedItems == [item] && changeset.skipped == [skip])
        #expect(MemoryChangeset(changes: [], affectedItems: []).skipped.isEmpty)
        #expect(try F.roundTrip(changeset) == changeset)

        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(changeset)) as? [String: Any])
        legacy.removeValue(forKey: "skipped")
        let decoded = try JSONDecoder().decode(MemoryChangeset.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(decoded.skipped.isEmpty)
        #expect(decoded.changes == [operation])
    }

    @Test("MemorySkipReason maps to typed errors and has a stable coded wire format")
    func skipReason() throws {
        let id = UUID()
        #expect(MemorySkipReason.invalidTargetID("zzz").error == .invalidConfiguration("Extraction target id is not a UUID: zzz."))
        #expect(MemorySkipReason.invalidTargetID(nil).error == .invalidConfiguration("Extraction target id is not a UUID: nil."))
        #expect(MemorySkipReason.targetMissing(id).error == .memoryNotFound(id))
        #expect(MemorySkipReason.targetDeleted(id).error == .supersessionTargetInvalid(id))
        #expect(MemorySkipReason.targetExpired(id).error == .supersessionTargetInvalid(id))
        #expect(MemorySkipReason.supersessionTargetInvalid(id).error == .supersessionTargetInvalid(id))
        #expect(MemorySkipReason.supersessionChainBroken(id).error == .supersessionChainBroken(id))

        let all: [(MemorySkipReason, String)] = [
            (.invalidTargetID("raw"), "invalidTargetID"), (.invalidTargetID(nil), "invalidTargetID"),
            (.targetMissing(id), "targetMissing"), (.targetDeleted(id), "targetDeleted"), (.targetExpired(id), "targetExpired"),
            (.supersessionTargetInvalid(id), "supersessionTargetInvalid"), (.supersessionChainBroken(id), "supersessionChainBroken")
        ]
        for (reason, code) in all {
            let data = try JSONEncoder().encode(reason)
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["code"] as? String == code)
            #expect(try JSONDecoder().decode(MemorySkipReason.self, from: data) == reason)
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MemorySkipReason.self, from: Data(#"{"code":"mystery"}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MemorySkipReason.self, from: Data(#"{"code":"targetMissing"}"#.utf8))
        }
        #expect(MemorySkipReason(error: .memoryNotFound(id), fallbackID: UUID()) == .targetMissing(id))
        let fallback = UUID()
        #expect(MemorySkipReason(error: .invalidSearchRequest("x"), fallbackID: fallback) == .targetMissing(fallback))
    }

    // MARK: Errors

    @Test("Every ArchonMemoryError case has an exact, distinct description")
    func memoryErrorDescriptions() {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let expected: [(ArchonMemoryError, String)] = [
            (.memoryNotFound(id), "Memory 00000000-0000-0000-0000-000000000001 was not found."),
            (.inputTooLarge(maxBytes: 12), "Input exceeds the maximum supported size of 12 bytes."),
            (.documentLoadFailed("bad"), "Document loading failed: bad"),
            (.unsupportedDocumentFormat("x"), "Unsupported document format: x"),
            (.invalidConfiguration("c"), "Invalid ArchonMemory configuration: c"),
            (.invalidSearchRequest("s"), "Invalid memory search request: s"),
            (.invalidCompetitiveResearch("r"), "Invalid competitive research: r"),
            (.supersessionTargetInvalid(id), "Memory 00000000-0000-0000-0000-000000000001 cannot be superseded because it is missing, deleted, or expired."),
            (.supersessionChainBroken(id), "Supersession chain is broken at memory 00000000-0000-0000-0000-000000000001: the successor is missing or the chain cycles.")
        ]
        for (error, description) in expected {
            #expect(error.errorDescription == description)
            #expect(error.localizedDescription == description)
        }
        #expect(Set(expected.map(\.1)).count == expected.count)
        #expect(ArchonMemoryError.inputTooLarge(maxBytes: 1) != .inputTooLarge(maxBytes: 2))
        #expect(ArchonMemoryError.documentLoadFailed("a") != .unsupportedDocumentFormat("a"))
    }

    @Test("Provider, contributor and CloudKit error descriptions are exact")
    func auxiliaryErrorDescriptions() {
        #expect(MemoryFoundationProviderError.embeddingUnavailable.errorDescription == "A native Natural Language embedding model is unavailable.")
        #expect(MemoryFoundationProviderError.modelUnavailable.errorDescription == "Apple Foundation Model is unavailable for memory extraction.")
        #expect(MemoryFoundationProviderError.invalidStructuredResponse.errorDescription == "Apple Foundation Model returned invalid structured memory JSON.")
        #expect(MemoryBlockContributorError.noConsentedContent.errorDescription == "No consented core-memory keys are available for context assembly.")
        #expect(ArchonCloudKitError.containerIdentifierRequired.errorDescription == "A CloudKit container identifier is required.")
        #expect(ArchonCloudKitError.noAccount.errorDescription == "No iCloud account is available for CloudKit sync.")
        #expect(ArchonCloudKitError.restricted.errorDescription == "CloudKit access is restricted for this account or device.")
        #expect(ArchonCloudKitError.temporarilyUnavailable.errorDescription == "The iCloud account is temporarily unavailable.")
        #expect(ArchonCloudKitError.accountStatusUnknown.errorDescription == "CloudKit account status could not be determined.")
        #expect(ArchonCloudKitError.syncInProgress.errorDescription == "A CloudKit sync fetch is already in progress.")
        #expect(ArchonCloudKitError.noAccount != .restricted)
    }

    @Test("VectorIndexError descriptions and vector index value types")
    func vectorIndexTypes() throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        #expect(VectorIndexError.emptyVector.errorDescription == "A vector index cannot store or query an empty vector.")
        #expect(VectorIndexError.invalidDimension(expected: 3, actual: 2).errorDescription == "Vector dimension 2 does not match the index dimension 3.")
        #expect(VectorIndexError.invalidLimit(501).errorDescription == "Vector index result limit 501 is outside the supported range 0...500.")
        #expect(VectorIndexError.nonFiniteComponent.errorDescription == "A vector index requires finite vector components.")
        #expect(VectorIndexError.duplicateID(id).errorDescription == "A vector index rebuild contains duplicate ID 00000000-0000-0000-0000-000000000002.")

        let record = VectorIndexRecord(id: id, vector: [1, 0])
        #expect(record.id == id && record.vector == [1, 0])
        #expect(try F.roundTrip(record) == record)
        let query = VectorIndexQuery(vector: [1, 0], limit: 3, allowedIDs: [id])
        #expect(query.vector == [1, 0] && query.limit == 3 && query.allowedIDs == [id])
        #expect(VectorIndexQuery(vector: [1], limit: 1).allowedIDs == nil)
        let match = VectorIndexMatch(id: id, similarity: 0.75)
        #expect(match.id == id && match.similarity == 0.75)
        #expect(try F.roundTrip(match) == match)
    }

    // MARK: Export container

    @Test("ArchonMemoryExport defaults optional collections and decodes legacy JSON")
    func exportContainer() throws {
        let item = MemoryItem(memory: "m")
        let entry = MemoryHistoryItem(memoryId: item.id, action: .add, newMemory: "m")
        let entity = Entity(name: "E")
        let triple = GraphTriple(sourceEntityName: "A", relationshipType: "r", targetEntityName: "B")
        let minimal = ArchonMemoryExport(memories: [item], history: [entry], entities: [entity], relations: [triple])
        #expect(minimal.memories == [item] && minimal.history == [entry] && minimal.entities == [entity] && minimal.relations == [triple])
        #expect(minimal.documents.isEmpty && minimal.feedback.isEmpty && minimal.competitiveResearchSnapshots.isEmpty)

        let document = DocumentItem(title: "T", content: "C")
        let feedback = MemoryFeedbackEvent(insightID: UUID(), kind: .accepted)
        let snapshot = try #require(CompetitiveResearchSeed.initialSnapshots().first)
        let full = ArchonMemoryExport(memories: [item], history: [entry], entities: [entity], relations: [triple], documents: [document], feedback: [feedback], competitiveResearchSnapshots: [snapshot])
        #expect(full.documents == [document] && full.feedback == [feedback] && full.competitiveResearchSnapshots == [snapshot])
        #expect(try F.roundTrip(full) == full)

        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(full)) as? [String: Any])
        for key in ["documents", "feedback", "competitiveResearchSnapshots"] { legacy.removeValue(forKey: key) }
        let decoded = try JSONDecoder().decode(ArchonMemoryExport.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(decoded == minimal)
        legacy.removeValue(forKey: "memories")
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ArchonMemoryExport.self, from: JSONSerialization.data(withJSONObject: legacy))
        }
    }
}
