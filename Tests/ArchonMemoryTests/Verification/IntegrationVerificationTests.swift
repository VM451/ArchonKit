import AppIntents
import ArchonCore
import ArchonContext
import CloudKit
import Foundation
import Testing
@testable import ArchonMemory

private typealias F = VerificationFixtures

@Suite("Verification: agent tools, context contributor and system integrations")
struct IntegrationVerificationTests {
    private func call(_ client: ArchonClient, _ tool: String, _ arguments: [String: Any], as user: String = "u") async throws -> String {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
        return try await ArchonMemoryAgentTools.handleToolCall(client: client, toolName: tool, argumentsJSON: json, authenticatedUserID: user)
    }

    @Test("Tool schema is valid JSON whose names and required fields match the dispatcher")
    func toolSchema() throws {
        let data = Data(ArchonMemoryAgentTools.toolsJSONSchemaString().utf8)
        let tools = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let required = Dictionary(uniqueKeysWithValues: tools.compactMap { tool -> (String, [String])? in
            guard let name = tool["name"] as? String,
                  let parameters = tool["parameters"] as? [String: Any],
                  let required = parameters["required"] as? [String] else { return nil }
            return (name, required)
        })
        #expect(required == [
            "memory_search": ["query", "userId"],
            "memory_add": ["userMessage", "userId"],
            "memory_get_relations": ["userId"],
            "memory_get_core": ["userId"],
            "memory_set_core": ["userId", "key", "value"],
            "memory_recall": ["userId"],
            "memory_ingest": ["content", "title", "userId"]
        ])
        for tool in tools {
            let properties = try #require((tool["parameters"] as? [String: Any])?["properties"] as? [String: Any])
            #expect(properties["userId"] != nil, "every tool is user-scoped")
            #expect((tool["description"] as? String)?.isEmpty == false)
        }
    }

    @Test("Tool calls fail closed on bad JSON, missing identity, identity mismatch and unknown tools")
    func toolAuthorization() async throws {
        let client = try await F.makeClient()
        let invalid = try await ArchonMemoryAgentTools.handleToolCall(client: client, toolName: "memory_search", argumentsJSON: "[1, 2]", authenticatedUserID: "u")
        #expect(invalid == "Error: Invalid JSON arguments for tool 'memory_search'.")
        #expect(try await ArchonMemoryAgentTools.handleToolCall(client: client, toolName: "memory_search", argumentsJSON: "{not json", authenticatedUserID: "u") == invalid)
        #expect(try await call(client, "memory_search", ["query": "q", "userId": "u"], as: "  \n") == "Error: An authenticated non-empty user identity is required.")
        let mismatch = "Error: 'userId' must match the authenticated user identity."
        #expect(try await call(client, "memory_search", ["query": "q", "userId": "other"]) == mismatch)
        #expect(try await call(client, "memory_search", ["query": "q"]) == mismatch)
        #expect(try await call(client, "memory_search", ["query": "q", "userId": 7]) == mismatch)
        #expect(try await call(client, "memory_set_core", ["userId": "other", "key": "k", "value": "v"]) == mismatch)
        #expect(try await client.coreBlock(userId: "other").isEmpty, "a rejected call writes nothing")
        #expect(try await call(client, "memory_drop_everything", ["userId": "u"]) == "Error: Unsupported tool 'memory_drop_everything'.")
        // Identities are compared after trimming on both sides.
        #expect(try await call(client, "memory_get_core", ["userId": " u "], as: "u\n") == "No core memory blocks established.")
    }

    @Test("memory_add, memory_search and memory_recall operate on the authenticated user's data only")
    func toolSearchAddRecall() async throws {
        let client = try await F.makeClient(llm: MockLLMProvider(mockOperations: [MemoryOperation(event: .add, memory: "Prefers oolong tea")]))
        #expect(try await call(client, "memory_search", ["query": "oolong", "userId": "u"]) == "No relevant memories found for 'oolong'.")
        #expect(try await call(client, "memory_recall", ["userId": "u"]) == "No recall history available for user 'u'.")
        #expect(try await call(client, "memory_add", ["userId": "u"]) == "Error: Missing 'userMessage' or non-empty 'userId' parameter.")

        #expect(try await call(client, "memory_add", ["userMessage": "I drink oolong", "assistantMessage": "Noted!", "userId": "u"]) == "Successfully extracted and committed memories for user 'u'.")
        #expect(try await call(client, "memory_add", ["userMessage": "secret", "userId": "v"], as: "v") == "Successfully extracted and committed memories for user 'v'.")

        let found = try await call(client, "memory_search", ["query": "oolong tea", "userId": "u", "limit": 1])
        #expect(found.hasPrefix("[1] (Score: ") && found.hasSuffix(") Prefers oolong tea") && !found.contains("\n"))
        #expect(try await call(client, "memory_search", ["query": "oolong tea", "userId": "u", "limit": 0]) == "No relevant memories found for 'oolong tea'.")
        #expect(try await call(client, "memory_search", ["userId": "u"]) == "Error: Missing 'query' or non-empty 'userId' parameter.")
        for limit in [-1, 101] {
            #expect(try await call(client, "memory_search", ["query": "q", "userId": "u", "limit": limit]) == "Error: 'limit' must be between 0 and 100.")
            #expect(try await call(client, "memory_recall", ["userId": "u", "limit": limit]) == "Error: 'limit' must be between 0 and 100.")
        }

        let recall = try await call(client, "memory_recall", ["userId": "u"])
        #expect(Set(recall.components(separatedBy: "\n")) == ["[USER]: I drink oolong", "[ASSISTANT]: Noted!"])
        #expect(!recall.contains("secret"))
        #expect(try await call(client, "memory_recall", ["userId": "u", "limit": 1]).components(separatedBy: "\n").count == 1)
    }

    @Test("Core-block, relation and ingest tools read and write through the client")
    func toolCoreRelationsIngest() async throws {
        let graph = try LocalGraphStore(inMemory: true)
        let client = try await F.makeClient(graphStore: graph)
        #expect(try await call(client, "memory_set_core", ["userId": "u", "key": "persona"]) == "Error: Missing 'userId', 'key' or 'value' parameter.")
        #expect(try await call(client, "memory_set_core", ["userId": "u", "key": "persona", "value": "Helpful"]) == "Successfully updated core memory block 'persona'.")
        #expect(try await call(client, "memory_get_core", ["userId": "u"]) == "persona:\nHelpful")
        #expect(try await client.coreBlock(userId: "u") == ["persona": "Helpful"])

        #expect(try await call(client, "memory_get_relations", ["userId": "u"]) == "No entity relations found for user 'u'.")
        let alex = Entity(name: "Alex", type: "Person", userId: "u"), city = Entity(name: "Bangkok", type: "Location", userId: "u")
        try await graph.saveEntity(alex)
        try await graph.saveEntity(city)
        try await graph.saveRelation(Relation(sourceEntityId: alex.id, targetEntityId: city.id, relationshipType: "lives_in", userId: "u"))
        #expect(try await call(client, "memory_get_relations", ["userId": "u"]) == "Alex -[lives_in]-> Bangkok")

        #expect(try await call(client, "memory_ingest", ["content": "c", "userId": "u"]) == "Error: Missing 'content', 'title' or non-empty 'userId' parameter.")
        let content = "Swift actors isolate mutable state."
        #expect(try await call(client, "memory_ingest", ["content": content, "title": "Actors", "userId": "u", "tags": ["swift"]]) == "Successfully ingested document 'Actors' (\(content.count) chars) for user 'u'.")
        let documents = try await client.searchDocuments(query: "actors isolate", userId: "u", limit: 5)
        #expect(documents.count == 1 && documents[0].title == "Actors" && documents[0].tags.contains("swift"))
        #expect(try await client.searchDocuments(query: "actors isolate", userId: "someone-else", limit: 5).isEmpty)
    }

    @Test("MemoryBlockConsent and CoreMemoryBlockContributor emit only consented keys with provenance")
    func contributor() async throws {
        let consent = MemoryBlockConsent(userId: "u", consentedKeys: ["persona", "zeta", "absent"], grantedAt: F.epoch)
        #expect(try F.roundTrip(consent) == consent)
        #expect(MemoryBlockConsent(consentedKeys: []).userId == nil)
        #expect(consent != MemoryBlockConsent(userId: "u", consentedKeys: ["persona"], grantedAt: F.epoch))

        let blocks = CoreMemoryBlock(blocks: ["zeta": "last", "persona": "Helpful", "private": "hidden"])
        let contributor = CoreMemoryBlockContributor(blocks: blocks, consent: consent, priority: 7, trust: .trusted)
        #expect(contributor.id == "archon.memory.core-blocks" && CoreMemoryBlockContributor.contributorID == contributor.id)
        let fragment = try await contributor.makeContextFragment()
        #expect(fragment.content == "persona: Helpful\nzeta: last")
        #expect(fragment.id == contributor.id && fragment.source == contributor.id && fragment.provenance == contributor.id)
        #expect(fragment.priority == 7 && fragment.trust == .trusted)
        #expect(fragment.metadata == ["archon.memory.keys": "persona,zeta", "archon.memory.userId": "u"])

        let anonymous = try await CoreMemoryBlockContributor(blocks: blocks, consent: MemoryBlockConsent(consentedKeys: ["private"])).makeContextFragment()
        #expect(anonymous.metadata == ["archon.memory.keys": "private"] && anonymous.priority == 100 && anonymous.trust == .unknown)

        for consented in [[], ["absent"]] as [Set<String>] {
            await #expect(throws: MemoryBlockContributorError.noConsentedContent) {
                try await CoreMemoryBlockContributor(blocks: blocks, consent: MemoryBlockConsent(consentedKeys: consented)).makeContextFragment()
            }
        }

        let client = try await F.makeClient()
        try await client.updateCoreBlock(key: "persona", value: "Scoped", userId: "u")
        try await client.updateCoreBlock(key: "persona", value: "Other user", userId: "v")
        let scoped = try await client.coreBlockContributor(consent: MemoryBlockConsent(userId: "u", consentedKeys: ["persona"]), priority: 3, trust: .untrusted).makeContextFragment()
        #expect(scoped.content == "persona: Scoped" && scoped.priority == 3 && scoped.trust == .untrusted)
        await #expect(throws: MemoryBlockContributorError.noConsentedContent) {
            try await client.coreBlockContributor(consent: MemoryBlockConsent(userId: "nobody", consentedKeys: ["persona"])).makeContextFragment()
        }
    }

    @Test("App Intents resolve the workspace client, search/add through it and fail closed when none is registered")
    func appIntents() async throws {
        let empty = SearchMemoriesIntent()
        #expect(empty.query == "" && empty.userId == nil && empty.workspaceID == nil)
        let emptyAdd = AddMemoryIntent()
        #expect(emptyAdd.memoryText == "" && emptyAdd.userId == nil && emptyAdd.workspaceID == nil)
        #expect(String(localized: SearchMemoriesIntent.title) == "Search AI Memories")
        #expect(String(localized: AddMemoryIntent.title) == "Add AI Memory")

        let workspace = "intent-\(UUID().uuidString)"
        let missingSearch = SearchMemoriesIntent(query: "tea", userId: "u", workspaceID: workspace)
        #expect(missingSearch.query == "tea" && missingSearch.userId == "u" && missingSearch.workspaceID == workspace)
        await #expect(throws: ArchonMemoryError.invalidConfiguration("ArchonClient shared instance is not initialized.")) {
            _ = try await missingSearch.perform()
        }
        await #expect(throws: ArchonMemoryError.invalidConfiguration("ArchonClient shared instance is not initialized.")) {
            _ = try await AddMemoryIntent(memoryText: "x", workspaceID: workspace).perform()
        }

        let client = try await F.makeClient(
            llm: MockLLMProvider(mockOperations: [MemoryOperation(event: .add, memory: "Enjoys jasmine tea")]),
            workspaceID: workspace
        )
        let add = AddMemoryIntent(memoryText: "I enjoy jasmine tea", userId: "u", workspaceID: workspace)
        #expect(add.memoryText == "I enjoy jasmine tea" && add.userId == "u" && add.workspaceID == workspace)
        #expect(try await add.perform().value == "Added 1 memory item(s).")
        #expect(try await client.getAll(userId: "u").map(\.memory) == ["Enjoys jasmine tea"])

        let results = try #require(try await SearchMemoriesIntent(query: "jasmine tea", userId: "u", workspaceID: workspace).perform().value)
        #expect(results.count == 1)
        #expect(results[0].hasPrefix("Enjoys jasmine tea (Score: ") && results[0].hasSuffix(")"))
        #expect(try await SearchMemoriesIntent(query: "jasmine tea", userId: "stranger", workspaceID: workspace).perform().value == [])
        await ArchonClientIntentRegistry.shared.unregister(for: workspace)
        await #expect(throws: ArchonMemoryError.self) { _ = try await add.perform() }
    }

    @Test("Spotlight and background-task contracts that do not need a host app")
    func spotlightAndBackground() async throws {
        #expect(CoreSpotlightIndexer.domainIdentifier == "com.archon.memory.memories")
        #expect(ArchonBackgroundTaskHandler.taskIdentifier == "com.archon.memory.swift.consolidation")
        #expect(CoreSpotlightIndexer.shared === CoreSpotlightIndexer.shared)
        #expect(ArchonBackgroundTaskHandler.shared === ArchonBackgroundTaskHandler.shared)
        // These paths return before touching CSSearchableIndex, so they must succeed on any host:
        // an empty batch and a batch made only of tombstones are both no-ops.
        let indexer = CoreSpotlightIndexer()
        try await indexer.index(memories: [])
        try await indexer.index(memories: [MemoryItem(memory: "tombstone", isDeleted: true)])
    }
}

@Suite("Verification: CloudKit sync engine and record mapping")
struct CloudKitVerificationTests {
    private let zoneID = CKRecordZone.ID(zoneName: CloudKitSyncEngine.defaultZoneName, ownerName: CKCurrentUserDefaultName)

    @Test("MemoryItem survives a full CKRecord round trip and decoding applies documented defaults")
    func memoryRecord() throws {
        let successor = UUID()
        let item = MemoryItem(
            memory: "Round trip", hash: "h", vector: [0.25, -1.5, 3],
            userId: "u", agentId: "a", runId: "r", metadata: ["k": "v"],
            validFrom: F.epoch, validTo: F.epoch.addingTimeInterval(60), supersededById: successor,
            accessCount: 9, lastAccessedAt: F.epoch.addingTimeInterval(5), scoreWeight: 1.5,
            createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(10), isDeleted: true, version: 6
        )
        let record = item.toCKRecord(zoneID: zoneID)
        #expect(record.recordType == "ArchonMemory" && record.recordID.recordName == item.id.uuidString && record.recordID.zoneID == zoneID)
        #expect(record["isDeleted"] as? Int64 == 1 && record["version"] as? Int64 == 6 && record["accessCount"] as? Int64 == 9)
        let decoded = try #require(MemoryItem.fromCKRecord(record))
        #expect(decoded.id == item.id && decoded.memory == item.memory && decoded.hash == "h" && decoded.vector == item.vector)
        #expect(decoded.userId == "u" && decoded.agentId == "a" && decoded.runId == "r" && decoded.metadata == ["k": "v"])
        #expect(decoded.validFrom == item.validFrom && decoded.validTo == item.validTo && decoded.supersededById == successor)
        #expect(decoded.accessCount == 9 && decoded.lastAccessedAt == item.lastAccessedAt && decoded.scoreWeight == 1.5)
        #expect(decoded.createdAt == item.createdAt && decoded.updatedAt == item.updatedAt && decoded.isDeleted && decoded.version == 6)

        let plain = MemoryItem(memory: "plain").toCKRecord(zoneID: zoneID)
        #expect(plain["userId"] == nil && plain["validTo"] == nil && plain["supersededById"] == nil && plain["isDeleted"] as? Int64 == 0)

        let sparse = CKRecord(recordType: "ArchonMemory", recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: zoneID))
        #expect(MemoryItem.fromCKRecord(sparse) == nil, "a record without memory text is rejected")
        sparse["memory"] = "only text" as CKRecordValue
        sparse["metadataJson"] = "{broken" as CKRecordValue
        sparse["supersededById"] = "not-a-uuid" as CKRecordValue
        let defaults = try #require(MemoryItem.fromCKRecord(sparse))
        #expect(defaults.hash == MemoryItem.computeHash(for: "only text") && defaults.vector.isEmpty && defaults.metadata.isEmpty)
        #expect(defaults.supersededById == nil && defaults.accessCount == 0 && defaults.scoreWeight == 1 && !defaults.isDeleted && defaults.version == 1)

        let badName = CKRecord(recordType: "ArchonMemory", recordID: CKRecord.ID(recordName: "not-a-uuid", zoneID: zoneID))
        badName["memory"] = "text" as CKRecordValue
        #expect(MemoryItem.fromCKRecord(badName) == nil)
    }

    @Test("Entity and Relation survive CKRecord round trips and reject malformed records")
    func graphRecords() throws {
        let entity = Entity(name: "Alex", type: "Person", userId: "u", agentId: "a", runId: "r", metadata: ["m": "1"], createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(1), isDeleted: true, version: 4)
        let entityRecord = entity.toCKRecord(zoneID: zoneID)
        #expect(entityRecord.recordType == "ArchonEntity" && entityRecord.recordID.recordName == entity.id.uuidString)
        let decodedEntity = try #require(Entity.fromCKRecord(entityRecord))
        #expect(decodedEntity.id == entity.id && decodedEntity.name == "Alex" && decodedEntity.type == "Person")
        #expect(decodedEntity.userId == "u" && decodedEntity.agentId == "a" && decodedEntity.runId == "r" && decodedEntity.metadata == ["m": "1"])
        #expect(decodedEntity.createdAt == entity.createdAt && decodedEntity.updatedAt == entity.updatedAt && decodedEntity.isDeleted && decodedEntity.version == 4)

        let sparseEntity = CKRecord(recordType: "ArchonEntity", recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: zoneID))
        sparseEntity["name"] = "NoType" as CKRecordValue
        #expect(Entity.fromCKRecord(sparseEntity) == nil)
        sparseEntity["type"] = "Concept" as CKRecordValue
        let entityDefaults = try #require(Entity.fromCKRecord(sparseEntity))
        #expect(entityDefaults.metadata.isEmpty && !entityDefaults.isDeleted && entityDefaults.version == 1 && entityDefaults.userId == nil)

        let relation = Relation(sourceEntityId: UUID(), targetEntityId: UUID(), relationshipType: "knows", userId: "u", metadata: ["m": "2"], weight: 0.5, createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(2), isDeleted: true, version: 8)
        let relationRecord = relation.toCKRecord(zoneID: zoneID)
        #expect(relationRecord.recordType == "ArchonRelation" && relationRecord.recordID.recordName == relation.id.uuidString)
        let decodedRelation = try #require(Relation.fromCKRecord(relationRecord))
        #expect(decodedRelation.id == relation.id && decodedRelation.sourceEntityId == relation.sourceEntityId && decodedRelation.targetEntityId == relation.targetEntityId)
        #expect(decodedRelation.relationshipType == "knows" && decodedRelation.userId == "u" && decodedRelation.metadata == ["m": "2"] && decodedRelation.weight == 0.5)
        #expect(decodedRelation.createdAt == relation.createdAt && decodedRelation.updatedAt == relation.updatedAt && decodedRelation.isDeleted && decodedRelation.version == 8)

        relationRecord["targetEntityId"] = "not-a-uuid" as CKRecordValue
        #expect(Relation.fromCKRecord(relationRecord) == nil)
        let sparseRelation = CKRecord(recordType: "ArchonRelation", recordID: CKRecord.ID(recordName: UUID().uuidString, zoneID: zoneID))
        sparseRelation["sourceEntityId"] = UUID().uuidString as CKRecordValue
        sparseRelation["targetEntityId"] = UUID().uuidString as CKRecordValue
        #expect(Relation.fromCKRecord(sparseRelation) == nil, "relationshipType is required")
        sparseRelation["relationshipType"] = "r" as CKRecordValue
        let relationDefaults = try #require(Relation.fromCKRecord(sparseRelation))
        #expect(relationDefaults.weight == 1 && relationDefaults.version == 1 && !relationDefaults.isDeleted && relationDefaults.metadata.isEmpty)
    }

    @Test("Conflict resolution is last-write-wins by version, then timestamp, with remote winning ties")
    func conflictResolution() {
        let engine = CloudKitSyncEngine(containerId: nil)
        let early = F.epoch, late = F.epoch.addingTimeInterval(10)
        func memory(_ text: String, _ date: Date, _ version: Int64) -> MemoryItem { MemoryItem(memory: text, updatedAt: date, version: version) }
        #expect(engine.resolveConflicts(local: memory("L", late, 1), remote: memory("R", early, 2)).memory == "R")
        #expect(engine.resolveConflicts(local: memory("L", early, 3), remote: memory("R", late, 2)).memory == "L")
        #expect(engine.resolveConflicts(local: memory("L", early, 2), remote: memory("R", late, 2)).memory == "R")
        #expect(engine.resolveConflicts(local: memory("L", late, 2), remote: memory("R", early, 2)).memory == "L")
        #expect(engine.resolveConflicts(local: memory("L", late, 2), remote: memory("R", late, 2)).memory == "R")

        func entity(_ name: String, _ date: Date, _ version: Int64) -> Entity { Entity(name: name, updatedAt: date, version: version) }
        #expect(engine.resolveEntityConflicts(local: entity("L", late, 1), remote: entity("R", early, 2)).name == "R")
        #expect(engine.resolveEntityConflicts(local: entity("L", early, 3), remote: entity("R", late, 2)).name == "L")
        #expect(engine.resolveEntityConflicts(local: entity("L", late, 2), remote: entity("R", early, 2)).name == "L")
        #expect(engine.resolveEntityConflicts(local: entity("L", late, 2), remote: entity("R", late, 2)).name == "R")

        let a = UUID(), b = UUID()
        func relation(_ type: String, _ date: Date, _ version: Int64) -> Relation { Relation(sourceEntityId: a, targetEntityId: b, relationshipType: type, updatedAt: date, version: version) }
        #expect(engine.resolveRelationConflicts(local: relation("L", late, 1), remote: relation("R", early, 2)).relationshipType == "R")
        #expect(engine.resolveRelationConflicts(local: relation("L", early, 3), remote: relation("R", late, 2)).relationshipType == "L")
        #expect(engine.resolveRelationConflicts(local: relation("L", late, 2), remote: relation("R", early, 2)).relationshipType == "L")
        #expect(engine.resolveRelationConflicts(local: relation("L", late, 2), remote: relation("R", late, 2)).relationshipType == "R")
    }

    @Test("An engine without a container identifier fails closed before touching CloudKit")
    func engineWithoutContainer() async throws {
        #expect(CloudKitSyncEngine.defaultZoneName == "ArchonPrivateZone" && CloudKitSyncEngine.subscriptionID == "archon-db-changes")
        #expect(await CloudKitSyncEngine(containerId: "  iCloud.com.example.app \n").containerId == "iCloud.com.example.app")
        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tokenURL = directory.appendingPathComponent("token.data")
        // A corrupt persisted token is ignored rather than crashing initialization.
        try Data("not an archive".utf8).write(to: tokenURL)
        let engine = CloudKitSyncEngine(containerId: "   ", changeTokenURL: tokenURL)
        #expect(await engine.containerId == "")

        await #expect(throws: ArchonCloudKitError.containerIdentifierRequired) { try await engine.accountStatus() }
        await #expect(throws: ArchonCloudKitError.containerIdentifierRequired) { try await engine.setupZoneAndSubscriptions() }
        await #expect(throws: ArchonCloudKitError.containerIdentifierRequired) { try await engine.upload(memories: [MemoryItem(memory: "m")]) }
        await #expect(throws: ArchonCloudKitError.containerIdentifierRequired) { try await engine.uploadGraph(entities: [Entity(name: "e")], relations: []) }
        await #expect(throws: ArchonCloudKitError.containerIdentifierRequired) { try await engine.fetchChanges(currentToken: nil) }
        // The in-progress flag is released after a failed fetch: a retry reports the same
        // configuration error, not syncInProgress.
        for _ in 0..<2 {
            await #expect(throws: ArchonCloudKitError.containerIdentifierRequired) { try await engine.fetchChanges() }
        }
        // Empty uploads are no-ops and never need an account.
        try await engine.upload(memories: [])
        try await engine.uploadGraph(entities: [], relations: [])

        // Committing a nil token clears the persisted token file.
        #expect(FileManager.default.fileExists(atPath: tokenURL.path))
        try await engine.commitChangeToken(nil)
        #expect(!FileManager.default.fileExists(atPath: tokenURL.path))
    }

    @Test("Sync result value types expose deleted record identifiers")
    func syncValueTypes() {
        let first = UUID(), second = UUID()
        let deleted = [CloudKitSyncEngine.DeletedRecord(id: first, recordType: "ArchonMemory"), CloudKitSyncEngine.DeletedRecord(id: second, recordType: "ArchonEntity")]
        #expect(deleted[0] == CloudKitSyncEngine.DeletedRecord(id: first, recordType: "ArchonMemory"))
        #expect(deleted[0] != CloudKitSyncEngine.DeletedRecord(id: first, recordType: "ArchonRelation"))
        let memory = MemoryItem(memory: "m")
        let result = CloudKitSyncEngine.SyncFetchResult(updatedMemories: [memory], updatedEntities: [Entity(name: "e")], updatedRelations: [], deletedRecords: deleted, newChangeToken: nil)
        #expect(result.deletedRecordIDs == [first, second])
        #expect(result.updatedMemories.map(\.id) == [memory.id] && result.updatedEntities.map(\.name) == ["e"] && result.updatedRelations.isEmpty && result.newChangeToken == nil)
        #expect(result.deletedRecords.map(\.recordType) == ["ArchonMemory", "ArchonEntity"])
    }
}

@Suite("Verification: competitive research memory")
struct CompetitiveResearchVerificationTests {
    private func source(_ id: String) -> CompetitiveSource {
        CompetitiveSource(id: id, title: "Title \(id)", url: "https://example.com/\(id)", publisher: "Pub", retrievedAt: F.epoch)
    }

    private func insight(
        _ claim: String, source: String = "s1", kind: CompetitiveInsightKind = .capability,
        confidence: CompetitiveInsightConfidence = .supported, id: UUID = UUID(),
        validFrom: Date = F.epoch, validTo: Date? = nil, provider: String = "acme"
    ) -> CompetitiveInsight {
        CompetitiveInsight(id: id, providerID: provider, providerName: provider.capitalized, kind: kind, claim: claim, sourceIDs: [source], sourceURLs: ["https://example.com/\(source)"], confidence: confidence, validFrom: validFrom, validTo: validTo)
    }

    private func snapshot(
        id: UUID = UUID(), insights: [CompetitiveInsight], provider: String = "acme", userId: String? = nil,
        retrievedAt: Date = F.epoch, profile: ProviderProfile? = nil, sources: [CompetitiveSource]? = nil, schemaVersion: Int = 1
    ) -> CompetitiveResearchSnapshot {
        CompetitiveResearchSnapshot(id: id, schemaVersion: schemaVersion, providerID: provider, providerName: provider.capitalized, userId: userId, retrievedAt: retrievedAt, sources: sources ?? [source("s1"), source("s2")], profile: profile, insights: insights)
    }

    @Test("Research value types: defaults, derived text, ordering and Codable round trips")
    func valueTypes() throws {
        let plain = CompetitiveSource(title: "T", url: "https://example.com/x")
        #expect(plain.id == "https://example.com/x" && plain.publisher == nil && plain.publishedAt == nil && plain.license == nil)
        let full = CompetitiveSource(id: "sid", title: "T", url: "https://e.com", publisher: "P", retrievedAt: F.epoch, publishedAt: F.epoch, license: "MIT")
        #expect(try F.roundTrip(full) == full && full.id == "sid")

        #expect(CompetitiveInsightConfidence.unverified < .directional && CompetitiveInsightConfidence.directional < .supported && CompetitiveInsightConfidence.supported < .high)
        #expect([CompetitiveInsightConfidence.high, .unverified, .supported, .directional].sorted().map(\.rawValue) == [0, 1, 2, 3])
        #expect([CompetitiveInsightKind.switchTrigger, .stayReason, .capability, .risk].map(\.rawValue) == ["switchTrigger", "stayReason", "capability", "risk"])
        #expect([MemoryFeedbackKind.accepted, .rejected, .edited, .forgotten, .recalled].map(\.rawValue) == ["accepted", "rejected", "edited", "forgotten", "recalled"])

        let defaulted = CompetitiveInsight(providerID: "p", providerName: "Prov", kind: .risk, claim: "Claim", sourceIDs: ["s"])
        #expect(defaulted.confidence == .directional && defaulted.sourceURLs.isEmpty && defaulted.validTo == nil && defaulted.supersedesID == nil && defaulted.tags.isEmpty)
        #expect(defaulted.searchableText == "Prov risk Claim")
        let supersedes = UUID()
        let rich = CompetitiveInsight(id: UUID(), providerID: "p", providerName: "Prov", kind: .stayReason, claim: "C", sourceIDs: ["s"], sourceURLs: ["https://e.com"], confidence: .high, validFrom: F.epoch, validTo: F.epoch.addingTimeInterval(1), supersedesID: supersedes, tags: ["t"])
        #expect(try F.roundTrip(rich) == rich && rich.supersedesID == supersedes && rich.tags == ["t"])

        let profile = ProviderProfile(providerID: "p", providerName: "Prov", deploymentModel: "Hosted", license: "MIT", switchTriggers: ["a"], stayReasons: ["b"], knownLimitations: ["c"], updatedAt: F.epoch)
        #expect(profile.id == "p" && profile.searchableText == "Prov\nHosted\na\nb\nc")
        #expect(try F.roundTrip(profile) == profile)
        let bare = ProviderProfile(providerID: "p", providerName: "Prov", deploymentModel: "Local")
        #expect(bare.license == nil && bare.switchTriggers.isEmpty && bare.stayReasons.isEmpty && bare.knownLimitations.isEmpty)

        let snap = CompetitiveResearchSnapshot(providerID: "p", providerName: "Prov", sources: [full], profile: profile, insights: [defaulted])
        #expect(snap.schemaVersion == CompetitiveResearchSnapshot.currentSchemaVersion && CompetitiveResearchSnapshot.currentSchemaVersion == 1 && snap.userId == nil)
        #expect(snap.searchableText == "Prov\nT P https://e.com\nProv\nHosted\na\nb\nc\nProv risk Claim")
        #expect(try F.roundTrip(snap) == snap)

        let filter = CompetitiveInsightFilter()
        #expect(filter.providerID == nil && filter.sourceID == nil && filter.kinds.isEmpty && filter.minimumConfidence == nil && filter.asOf == nil && filter.userId == nil)
        let fullFilter = CompetitiveInsightFilter(providerID: "p", sourceID: "s", kinds: [.risk], minimumConfidence: .high, asOf: F.epoch, userId: "u")
        #expect(try F.roundTrip(fullFilter) == fullFilter && fullFilter.sourceID == "s" && fullFilter.kinds == [.risk])

        let match = CompetitiveInsightMatch(insight: rich, score: 0.75)
        #expect(match.id == rich.id && match.score == 0.75)
        #expect(try F.roundTrip(match) == match)
        let event = MemoryFeedbackEvent(insightID: rich.id, kind: .accepted)
        #expect(event.userId == nil && event.metadata.isEmpty && event.insightID == rich.id)
        let fullEvent = MemoryFeedbackEvent(id: UUID(), insightID: rich.id, kind: .edited, userId: "u", timestamp: F.epoch, metadata: ["k": "v"])
        #expect(try F.roundTrip(fullEvent) == fullEvent)
        let report = CompetitiveResearchIngestionReport(snapshotID: snap.id, providerID: "p", insightCount: 2, profileStored: true)
        #expect(try F.roundTrip(report) == report && report.insightCount == 2 && report.profileStored)
    }

    @Test("Snapshot validation rejects every malformed shape with a specific reason")
    func validation() throws {
        func reason(_ snapshot: CompetitiveResearchSnapshot) -> String? {
            do { try snapshot.validate(); return nil } catch ArchonMemoryError.invalidCompetitiveResearch(let reason) { return reason } catch { return "unexpected \(error)" }
        }
        #expect(reason(snapshot(insights: [insight("ok")])) == nil)
        #expect(reason(snapshot(insights: [])) == nil, "a source-only snapshot is valid")
        #expect(reason(snapshot(insights: [], schemaVersion: 2)) == "Unsupported research schema version 2.")
        #expect(reason(CompetitiveResearchSnapshot(providerID: " ", providerName: "X", sources: [source("s1")], insights: [])) == "Provider identity is required.")
        #expect(reason(CompetitiveResearchSnapshot(providerID: "x", providerName: "\n", sources: [source("s1")], insights: [])) == "Provider identity is required.")
        #expect(reason(snapshot(insights: [], sources: [])) == "At least one source is required.")
        for url in ["ftp://example.com/x", "example.com/x", "file:///etc/passwd", ""] {
            #expect(reason(snapshot(insights: [], sources: [CompetitiveSource(id: "s1", title: "T", url: url)])) == "Source URLs must be absolute HTTP(S) URLs.")
        }
        #expect(reason(snapshot(insights: [], sources: [CompetitiveSource(id: "s1", title: "T", url: "HTTP://example.com")])) == nil)
        let providerMismatch = "Every insight must match the snapshot provider and contain a claim."
        #expect(reason(snapshot(insights: [insight("ok", provider: "other")])) == providerMismatch)
        #expect(reason(snapshot(insights: [insight("  ")])) == providerMismatch)
        #expect(reason(snapshot(insights: [insight("ok", source: "unknown")])) == "Every insight must reference a source in the snapshot.")
        let noIDs = CompetitiveInsight(providerID: "acme", providerName: "Acme", kind: .risk, claim: "c", sourceIDs: [], sourceURLs: ["https://example.com/s1"])
        #expect(reason(snapshot(insights: [noIDs])) == "Every insight must reference a source in the snapshot.")
        let noURLs = CompetitiveInsight(providerID: "acme", providerName: "Acme", kind: .risk, claim: "c", sourceIDs: ["s1"])
        #expect(reason(snapshot(insights: [noURLs])) == "Every insight must retain at least one source URL from the snapshot.")
        let foreignURL = CompetitiveInsight(providerID: "acme", providerName: "Acme", kind: .risk, claim: "c", sourceIDs: ["s1"], sourceURLs: ["https://elsewhere.com"])
        #expect(reason(snapshot(insights: [foreignURL])) == "Every insight must retain at least one source URL from the snapshot.")
        #expect(reason(snapshot(insights: [insight("ok", validTo: F.epoch)])) == "Insight validity must have a positive time range.")
        #expect(reason(snapshot(insights: [insight("ok", validTo: F.epoch.addingTimeInterval(-1))])) == "Insight validity must have a positive time range.")
        #expect(reason(snapshot(insights: [], profile: ProviderProfile(providerID: "other", providerName: "Acme", deploymentModel: "d"))) == "The profile must match the snapshot provider.")
    }

    @Test("Invalid snapshots are rejected by ingestion without persisting anything")
    func ingestionRejectsInvalid() async throws {
        let client = try await F.makeClient()
        await #expect(throws: ArchonMemoryError.invalidCompetitiveResearch("At least one source is required.")) {
            try await client.ingestCompetitiveResearch(snapshot(insights: [], sources: []))
        }
        #expect(await client.competitiveResearchSnapshots().isEmpty)
        #expect(try await client.searchCompetitiveInsights(query: "anything").isEmpty)
    }

    @Test("Insight search honors every filter dimension, including sourceID")
    func searchFilters() async throws {
        let client = try await F.makeClient()
        let fromFirst = insight("offline sync engine works without network", source: "s1", kind: .capability, confidence: .high)
        let fromSecond = insight("offline sync engine has merge conflicts", source: "s2", kind: .risk, confidence: .directional)
        let expiring = insight("offline sync engine beta pricing", source: "s1", kind: .switchTrigger, confidence: .supported, validFrom: F.epoch, validTo: F.epoch.addingTimeInterval(100))
        let rival = insight("offline sync engine from a rival", source: "s1", kind: .capability, confidence: .supported, provider: "rival")
        let profile = ProviderProfile(providerID: "acme", providerName: "Acme", deploymentModel: "Embedded offline sync engine")
        let report = try await client.ingestCompetitiveResearch(snapshot(insights: [fromFirst, fromSecond, expiring], profile: profile))
        #expect(report.providerID == "acme" && report.insightCount == 3 && report.profileStored)
        #expect(try await client.ingestCompetitiveResearch(snapshot(insights: [rival], provider: "rival")).profileStored == false)

        func ids(_ filter: CompetitiveInsightFilter, limit: Int = 20) async throws -> Set<UUID> {
            Set(try await client.searchCompetitiveInsights(query: "offline sync engine", limit: limit, filter: filter).map(\.id))
        }
        #expect(try await ids(CompetitiveInsightFilter()) == [fromFirst.id, fromSecond.id, expiring.id, rival.id], "profile and snapshot documents are never returned as insights")
        #expect(try await ids(CompetitiveInsightFilter(providerID: "acme")) == [fromFirst.id, fromSecond.id, expiring.id])
        // Regression: sourceID was accepted by the filter but ignored by the search.
        #expect(try await ids(CompetitiveInsightFilter(sourceID: "s2")) == [fromSecond.id])
        #expect(try await ids(CompetitiveInsightFilter(providerID: "acme", sourceID: "s1")) == [fromFirst.id, expiring.id])
        #expect(try await ids(CompetitiveInsightFilter(sourceID: "no-such-source")).isEmpty)
        #expect(try await ids(CompetitiveInsightFilter(kinds: [.risk, .switchTrigger])) == [fromSecond.id, expiring.id])
        #expect(try await ids(CompetitiveInsightFilter(minimumConfidence: .supported)) == [fromFirst.id, expiring.id, rival.id])
        #expect(try await ids(CompetitiveInsightFilter(minimumConfidence: .high)) == [fromFirst.id])
        // asOf is half-open: [validFrom, validTo).
        #expect(try await ids(CompetitiveInsightFilter(providerID: "acme", asOf: F.epoch.addingTimeInterval(-1))).isEmpty)
        #expect(try await ids(CompetitiveInsightFilter(providerID: "acme", asOf: F.epoch)) == [fromFirst.id, fromSecond.id, expiring.id])
        #expect(try await ids(CompetitiveInsightFilter(providerID: "acme", asOf: F.epoch.addingTimeInterval(100))) == [fromFirst.id, fromSecond.id])
        #expect(try await ids(CompetitiveInsightFilter(userId: "nobody")).isEmpty)

        let limited = try await client.searchCompetitiveInsights(query: "offline sync engine", limit: 2)
        #expect(limited.count == 2 && limited[0].score >= limited[1].score)
        #expect(try await client.searchCompetitiveInsights(query: "offline sync engine", limit: 0).isEmpty)
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.self) { try await client.searchCompetitiveInsights(query: "q", limit: limit) }
        }
        #expect(await client.providerProfile(for: "acme") == profile)
        #expect(await client.providerProfile(for: "rival") == nil)
        #expect(await client.providerProfile(for: "missing") == nil)
    }

    @Test("Re-ingestion replaces newer data, ignores stale data, and snapshots list newest first per user")
    func reingestionAndListing() async throws {
        let client = try await F.makeClient()
        let insightID = UUID(), snapshotID = UUID()
        let current = snapshot(id: snapshotID, insights: [insight("pricing is ten dollars", id: insightID)], retrievedAt: F.epoch.addingTimeInterval(100),
                               profile: ProviderProfile(providerID: "acme", providerName: "Acme", deploymentModel: "current"))
        #expect(try await client.ingestCompetitiveResearch(current).insightCount == 1)

        let stale = snapshot(id: snapshotID, insights: [insight("pricing is five dollars", id: insightID)], retrievedAt: F.epoch,
                             profile: ProviderProfile(providerID: "acme", providerName: "Acme", deploymentModel: "stale"))
        let staleReport = try await client.ingestCompetitiveResearch(stale)
        #expect(staleReport.insightCount == 0 && !staleReport.profileStored, "older retrievals never overwrite newer ones")
        #expect(try await client.searchCompetitiveInsights(query: "pricing dollars").map(\.insight.claim) == ["pricing is ten dollars"])
        #expect(await client.providerProfile(for: "acme")?.deploymentModel == "current")
        #expect(await client.competitiveResearchSnapshots().map(\.retrievedAt) == [F.epoch.addingTimeInterval(100)])

        let newer = snapshot(id: snapshotID, insights: [insight("pricing is twenty dollars", id: insightID)], retrievedAt: F.epoch.addingTimeInterval(200))
        #expect(try await client.ingestCompetitiveResearch(newer).insightCount == 1)
        #expect(try await client.searchCompetitiveInsights(query: "pricing dollars").map(\.insight.claim) == ["pricing is twenty dollars"])

        let userOld = snapshot(insights: [], provider: "beta", userId: "u", retrievedAt: F.epoch.addingTimeInterval(50))
        let userNew = snapshot(insights: [], provider: "gamma", userId: "u", retrievedAt: F.epoch.addingTimeInterval(300))
        try await client.ingestCompetitiveResearch(userOld)
        try await client.ingestCompetitiveResearch(userNew)
        #expect(await client.competitiveResearchSnapshots().map(\.id) == [userNew.id, snapshotID, userOld.id])
        #expect(await client.competitiveResearchSnapshots(userId: "u").map(\.id) == [userNew.id, userOld.id])
        #expect(await client.competitiveResearchSnapshots(userId: "nobody").isEmpty)
    }

    @Test("Feedback requires a known insight, filters by insight and user, and validates limits")
    func feedback() async throws {
        let client = try await F.makeClient()
        let known = insight("feedback target")
        try await client.ingestCompetitiveResearch(snapshot(insights: [known]))
        await #expect(throws: ArchonMemoryError.invalidCompetitiveResearch("Feedback references an unknown competitive insight.")) {
            try await client.recordFeedback(MemoryFeedbackEvent(insightID: UUID(), kind: .accepted))
        }
        let accepted = MemoryFeedbackEvent(insightID: known.id, kind: .accepted, userId: "u", timestamp: F.epoch, metadata: ["why": "useful"])
        let rejected = MemoryFeedbackEvent(insightID: known.id, kind: .rejected, userId: "v", timestamp: F.epoch.addingTimeInterval(1))
        try await client.recordFeedback(accepted)
        try await client.recordFeedback(rejected)
        #expect(Set(try await client.feedback()) == [accepted, rejected])
        #expect(try await client.feedback(insightID: known.id, userId: "u") == [accepted])
        #expect(try await client.feedback(insightID: UUID()).isEmpty)
        #expect(try await client.feedback(limit: 1).count == 1)
        #expect(try await client.feedback(limit: nil).count == 2)
        #expect(try await client.feedback(limit: 0).isEmpty)
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.self) { try await client.feedback(limit: limit) }
        }
    }

    @Test("The bundled seed is valid, deterministic and ingests without any network access")
    func seed() async throws {
        let snapshots = CompetitiveResearchSeed.initialSnapshots()
        #expect(snapshots.count == 14 && Set(snapshots.map(\.providerID)).count == 14)
        #expect(snapshots.map(\.id) == CompetitiveResearchSeed.initialSnapshots().map(\.id), "identities are stable across calls")
        for snapshot in snapshots {
            try snapshot.validate()
            #expect(snapshot.insights.map(\.kind) == [.switchTrigger, .stayReason] && snapshot.profile?.providerID == snapshot.providerID)
        }
        let client = try await F.makeClient()
        let reports = try await ArchonNetworkSecurity.withZeroCloud { try await client.ingestInitialCompetitiveResearch() }
        #expect(reports.count == 14 && reports.allSatisfy { $0.insightCount == 2 && $0.profileStored })
        #expect(await client.competitiveResearchSnapshots().count == 14)
        #expect(await client.providerProfile(for: "mem0")?.providerName == "Mem0")
        let hits = try await client.searchCompetitiveInsights(query: "temporal facts relationships graph", limit: 3, filter: CompetitiveInsightFilter(providerID: "graphiti-zep"))
        #expect(!hits.isEmpty && hits.allSatisfy { $0.insight.providerID == "graphiti-zep" })
    }
}
