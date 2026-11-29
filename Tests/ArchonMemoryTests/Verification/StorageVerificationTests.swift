import Foundation
import Testing
@testable import ArchonMemory

private typealias F = VerificationFixtures

@Suite("Verification: LocalVectorStore")
struct LocalVectorStoreVerificationTests {
    @Test("save upserts every mutable column and keeps createdAt")
    func saveUpserts() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let id = UUID()
        let successor = UUID()
        try await store.save(item: MemoryItem(id: id, memory: "first", vector: [1, 0], userId: "u", createdAt: F.epoch))
        let replacement = MemoryItem(
            id: id, memory: "second", vector: [0, 1, 0], userId: "u2", agentId: "a", runId: "r", metadata: ["k": "v"],
            validFrom: F.epoch, validTo: F.epoch.addingTimeInterval(60), supersededById: successor, accessCount: 7,
            lastAccessedAt: F.epoch.addingTimeInterval(5), scoreWeight: 0.5, createdAt: F.epoch.addingTimeInterval(999),
            updatedAt: F.epoch.addingTimeInterval(6), isDeleted: false, version: 4
        )
        try await store.save(item: replacement)
        let stored = try #require(try await store.fetch(id: id))
        #expect(stored.memory == "second" && stored.hash == MemoryItem.computeHash(for: "second"))
        #expect(stored.vector == [0, 1, 0])
        #expect(stored.userId == "u2" && stored.agentId == "a" && stored.runId == "r")
        #expect(stored.metadata == ["k": "v"])
        #expect(stored.validFrom == F.epoch && stored.validTo == F.epoch.addingTimeInterval(60))
        #expect(stored.supersededById == successor)
        #expect(stored.accessCount == 7 && stored.scoreWeight == 0.5 && stored.version == 4)
        #expect(stored.lastAccessedAt == F.epoch.addingTimeInterval(5))
        #expect(stored.updatedAt == F.epoch.addingTimeInterval(6))
        #expect(stored.createdAt == F.epoch, "createdAt is immutable across upserts")
        #expect(try await store.fetchAll(filters: MemoryFilter(includeDeleted: true, activeAt: nil)).count == 1)
        #expect(try await store.fetch(id: UUID()) == nil)
    }

    @Test("Writes reject oversized or non-finite vectors and oversized metadata, atomically per batch")
    func saveValidation() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let tooWide = [Float](repeating: 0.1, count: 16_385)
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("memory vector must contain at most 16384 finite values")) {
            try await store.save(item: MemoryItem(memory: "wide", vector: tooWide))
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("memory vector must contain at most 16384 finite values")) {
            try await store.save(item: MemoryItem(memory: "nan", vector: [.nan]))
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("memory vector must contain at most 16384 finite values")) {
            try await store.save(item: MemoryItem(memory: "inf", vector: [1, .infinity]))
        }
        await #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 1_048_576)) {
            try await store.save(item: MemoryItem(memory: "meta", metadata: ["blob": String(repeating: "x", count: 1_048_576)]))
        }
        // A batch with one invalid item rolls back the valid ones too.
        await #expect(throws: ArchonMemoryError.self) {
            try await store.saveBatch(items: [MemoryItem(memory: "valid", vector: [1]), MemoryItem(memory: "bad", vector: [.nan])])
        }
        #expect(try await store.fetchAll(filters: nil).isEmpty)
        // Boundary: exactly the maximum dimension is accepted.
        let widest = MemoryItem(memory: "widest", vector: [Float](repeating: 0.1, count: 16_384))
        try await store.save(item: widest)
        #expect(try await store.fetch(id: widest.id)?.vector.count == 16_384)
        try await store.saveBatch(items: [])
    }

    @Test("search validates limit, query size and query vector")
    func searchValidation() async throws {
        let store = try LocalVectorStore(inMemory: true)
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.invalidSearchRequest("limit must be between 0 and 500")) {
                try await store.search(query: "q", vector: nil, limit: limit, filters: nil)
            }
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("query is too large")) {
            try await store.search(query: String(repeating: "q", count: 1_048_577), vector: nil, limit: 1, filters: nil)
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("query vector must contain at most 16384 finite values")) {
            try await store.search(query: nil, vector: [.nan], limit: 1, filters: nil)
        }
        #expect(try await store.search(query: "q", vector: [1], limit: 500, filters: nil).isEmpty)
        #expect(try await store.search(query: "q", vector: [1], limit: 0, filters: nil).isEmpty)
    }

    @Test("search supports text-only, vector-only, unranked and punctuation-heavy queries")
    func searchModes() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let tea = MemoryItem(memory: "Grace prefers green tea", vector: [1, 0])
        let rock = MemoryItem(memory: "Ada climbs granite", vector: [0, 1])
        try await store.saveBatch(items: [tea, rock])

        let textOnly = try await store.search(query: "green tea", vector: nil, limit: 5, filters: nil)
        #expect(textOnly.first?.item.id == tea.id)
        #expect(textOnly.first?.vectorSimilarity == nil)
        #expect(try #require(textOnly.first?.textRank) > 0)
        #expect(textOnly.first { $0.item.id == rock.id }?.score == 0, "without a vector, unmatched rows are listed with a zero score")

        let vectorOnly = try await store.search(query: nil, vector: [0, 1], limit: 5, filters: nil)
        #expect(vectorOnly.map(\.item.id) == [rock.id], "orthogonal rows score zero and are dropped")
        #expect(abs(try #require(vectorOnly.first?.vectorSimilarity) - 1) < 1e-5)
        #expect(vectorOnly.first?.textRank == 0)

        let unranked = try await store.search(query: nil, vector: nil, limit: 5, filters: nil)
        #expect(Set(unranked.map(\.item.id)) == [tea.id, rock.id])
        #expect(unranked.allSatisfy { $0.score == 0 })

        // FTS5 syntax characters in user text must not raise SQL errors.
        for hostile in ["\"quoted\" AND (tea", "tea* OR NOT", "'; DROP TABLE memories; --", "   ", "NEAR(a b)"] {
            _ = try await store.search(query: hostile, vector: [1, 0], limit: 5, filters: nil)
        }
        #expect(try await store.fetchAll(filters: nil).count == 2)
        // A mismatched query dimension yields no vector match rather than a trap.
        #expect(try await store.search(query: nil, vector: [1, 0, 0], limit: 5, filters: nil).isEmpty)
    }

    @Test("search honours scope, metadata, deleted and temporal filters")
    func searchFilters() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let now = Date()
        let active = MemoryItem(memory: "active", vector: [1, 0], userId: "u", agentId: "a", runId: "r", metadata: ["topic": "x"])
        let otherUser = MemoryItem(memory: "other", vector: [1, 0], userId: "v")
        let expired = MemoryItem(memory: "expired", vector: [1, 0], userId: "u", validFrom: now.addingTimeInterval(-100), validTo: now.addingTimeInterval(-50))
        let future = MemoryItem(memory: "future", vector: [1, 0], userId: "u", validFrom: now.addingTimeInterval(3_600))
        let deleted = MemoryItem(memory: "deleted", vector: [1, 0], userId: "u")
        try await store.saveBatch(items: [active, otherUser, expired, future, deleted])
        try await store.delete(id: deleted.id)

        func ids(_ filter: MemoryFilter?) async throws -> Set<UUID> {
            Set(try await store.search(query: nil, vector: [1, 0], limit: 50, filters: filter).map(\.item.id))
        }
        #expect(try await ids(nil) == [active.id, otherUser.id])
        #expect(try await ids(MemoryFilter(userId: "u")) == [active.id])
        #expect(try await ids(MemoryFilter(agentId: "a")) == [active.id])
        #expect(try await ids(MemoryFilter(runId: "r")) == [active.id])
        #expect(try await ids(MemoryFilter(userId: "u", metadata: ["topic": "x"])) == [active.id])
        #expect(try await ids(MemoryFilter(userId: "u", metadata: ["topic": "y"])).isEmpty)
        #expect(try await ids(MemoryFilter(userId: "u", activeAt: nil)) == [active.id, expired.id, future.id])
        #expect(try await ids(MemoryFilter(activeAt: nil)) == [active.id, otherUser.id, expired.id, future.id])
        #expect(try await ids(MemoryFilter(userId: "u", activeAt: now.addingTimeInterval(-75))) == [expired.id])
        #expect(try await ids(MemoryFilter(userId: "u", activeAt: now.addingTimeInterval(7_200))) == [active.id, future.id])
        #expect(try await ids(MemoryFilter(userId: "u", includeDeleted: true, activeAt: nil)) == [active.id, expired.id, future.id, deleted.id])
    }

    @Test("Ranking weights change the outcome: alpha 0 ignores vectors, beta 0 ignores text")
    func rankingWeights() async throws {
        let item = MemoryItem(memory: "Grace prefers green tea", vector: [1, 0])
        let textOnly = try LocalVectorStore(inMemory: true, alpha: 0, beta: 1, decayLambda: 0)
        try await textOnly.save(item: item)
        #expect(try await textOnly.search(query: "unrelated", vector: [1, 0], limit: 5, filters: nil).isEmpty)
        let textHit = try #require(try await textOnly.search(query: "green tea", vector: [0, 1], limit: 5, filters: nil).first)
        #expect(abs(textHit.score - (try #require(textHit.textRank))) < 1e-5)

        let vectorOnly = try LocalVectorStore(inMemory: true, alpha: 1, beta: 0, decayLambda: 0)
        try await vectorOnly.save(item: item)
        let vectorHit = try #require(try await vectorOnly.search(query: "green tea", vector: [1, 0], limit: 5, filters: nil).first)
        #expect(abs(vectorHit.score - 1) < 1e-5)
        #expect(try await vectorOnly.search(query: "green tea", vector: [0, 1], limit: 5, filters: nil).isEmpty)

        // scoreWeight scales the final score linearly.
        let heavy = MemoryItem(memory: "heavy", vector: [1, 0], scoreWeight: 2)
        try await vectorOnly.save(item: heavy)
        let ranked = try await vectorOnly.search(query: nil, vector: [1, 0], limit: 5, filters: nil)
        #expect(ranked.map(\.item.id) == [heavy.id, item.id])
        #expect(abs(ranked[0].score - 2) < 1e-5)
    }

    @Test("search increments accessCount and refreshes lastAccessedAt for returned rows only")
    func searchTouchesAccess() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let hit = MemoryItem(memory: "hit", vector: [1, 0], lastAccessedAt: F.epoch)
        let miss = MemoryItem(memory: "miss", vector: [0, 1], lastAccessedAt: F.epoch)
        try await store.saveBatch(items: [hit, miss])
        _ = try await store.search(query: nil, vector: [1, 0], limit: 5, filters: nil)
        _ = try await store.search(query: nil, vector: [1, 0], limit: 5, filters: nil)
        let touched = try #require(try await store.fetch(id: hit.id))
        #expect(touched.accessCount == 2)
        #expect(touched.lastAccessedAt > F.epoch)
        let untouched = try #require(try await store.fetch(id: miss.id))
        #expect(untouched.accessCount == 0 && untouched.lastAccessedAt == F.epoch)
    }

    @Test("fetchAll validates paging and applies metadata filters before pagination")
    func fetchAllPaging() async throws {
        let store = try LocalVectorStore(inMemory: true)
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.invalidSearchRequest("memory limit must be between 0 and 500")) {
                try await store.fetchAll(filters: nil, limit: limit, offset: nil)
            }
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("offset must be non-negative")) {
            try await store.fetchAll(filters: nil, limit: 1, offset: -1)
        }
        for index in 0..<6 {
            try await store.save(item: MemoryItem(
                memory: "m\(index)", metadata: ["parity": index.isMultiple(of: 2) ? "even" : "odd"],
                createdAt: F.epoch.addingTimeInterval(Double(index))
            ))
        }
        let even = MemoryFilter(metadata: ["parity": "even"])
        #expect(try await store.fetchAll(filters: even, limit: 2, offset: 0).map(\.memory) == ["m4", "m2"])
        #expect(try await store.fetchAll(filters: even, limit: 2, offset: 2).map(\.memory) == ["m0"])
        #expect(try await store.fetchAll(filters: even, limit: 0, offset: nil).isEmpty)
        #expect(try await store.fetchAll(filters: even).count == 3)
        #expect(try await store.fetchAll(filters: MemoryFilter(metadata: [:]), limit: 500, offset: nil).count == 6)
        #expect(try await store.fetchAll(filters: nil, limit: 500, offset: 4).map(\.memory) == ["m1", "m0"])
    }

    @Test("Sync bookkeeping: writes and deletes are pending until marked synced")
    func pendingSync() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let a = MemoryItem(memory: "a")
        let b = MemoryItem(memory: "b")
        try await store.saveBatch(items: [a, b])
        #expect(Set(try await store.fetchPendingSyncItems().map(\.id)) == [a.id, b.id])
        try await store.markSynced(ids: [a.id])
        #expect(try await store.fetchPendingSyncItems().map(\.id) == [b.id])
        try await store.markSynced(ids: [])
        try await store.markSynced(ids: [b.id, UUID()])
        #expect(try await store.fetchPendingSyncItems().isEmpty)
        try await store.delete(id: a.id)
        let pending = try await store.fetchPendingSyncItems()
        #expect(pending.map(\.id) == [a.id] && pending.first?.isDeleted == true)
        try await store.markSynced(ids: [a.id])
        try await store.deleteAll(userId: nil, agentId: nil, runId: nil)
        #expect(Set(try await store.fetchPendingSyncItems().map(\.id)) == [a.id, b.id])
    }

    @Test("deleteAll honours agent and run scopes")
    func deleteAllScopes() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let a = MemoryItem(memory: "a", userId: "u", agentId: "a1", runId: "r1")
        let b = MemoryItem(memory: "b", userId: "u", agentId: "a2", runId: "r1")
        let c = MemoryItem(memory: "c", userId: "u", agentId: "a2", runId: "r2")
        try await store.saveBatch(items: [a, b, c])
        try await store.deleteAll(userId: nil, agentId: "a2", runId: "r1")
        #expect(Set(try await store.fetchAll(filters: nil).map(\.id)) == [a.id, c.id])
        try await store.deleteAll(userId: "u", agentId: nil, runId: "r2")
        #expect(try await store.fetchAll(filters: nil).map(\.id) == [a.id])
        try await store.deleteAll(userId: "nobody", agentId: nil, runId: nil)
        #expect(try await store.fetchAll(filters: nil).map(\.id) == [a.id])
    }

    @Test("Documents upsert, filter by user, order by updatedAt and validate inputs")
    func documents() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let id = UUID()
        let old = DocumentItem(id: id, title: "Old", url: "https://a.example", content: "old body", chunkIndex: 1, totalChunks: 3, vector: [1, 0], tags: ["t1"], userId: "u", metadata: ["k": "v"], createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(10))
        try await store.saveDocument(doc: old)
        let roundTripped = try #require(try await store.fetchAllDocuments(userId: "u").first)
        #expect(roundTripped == old)

        let newer = DocumentItem(id: id, title: "New", url: nil, content: "new body", vector: [0, 1], tags: ["t2"], userId: "u", metadata: [:], createdAt: F.epoch, updatedAt: F.epoch.addingTimeInterval(20))
        try await store.saveDocument(doc: newer)
        let other = DocumentItem(title: "Other", content: "other body", userId: "v", updatedAt: F.epoch)
        let deleted = DocumentItem(title: "Gone", content: "gone", userId: "u", isDeleted: true)
        try await store.saveDocument(doc: other)
        try await store.saveDocument(doc: deleted)

        let mine = try await store.fetchAllDocuments(userId: "u")
        #expect(mine.count == 1)
        #expect(mine.first?.title == "New" && mine.first?.url == nil && mine.first?.tags == ["t2"] && mine.first?.vector == [0, 1])
        #expect(try await store.fetchAllDocuments().map(\.title) == ["Other", "New"], "ordered by updatedAt ascending, deleted rows excluded")

        await #expect(throws: ArchonMemoryError.invalidSearchRequest("document vector must contain at most 16384 finite values")) {
            try await store.saveDocument(doc: DocumentItem(title: "bad", content: "bad", vector: [.infinity]))
        }
        await #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 1_048_576)) {
            try await store.saveDocument(doc: DocumentItem(title: "big", content: "c", metadata: ["k": String(repeating: "x", count: 1_048_576)]))
        }
    }

    @Test("searchDocuments blends keyword and vector scores and validates inputs")
    func searchDocuments() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let garden = DocumentItem(title: "Gardening", content: "tomato plants need sunlight", vector: [1, 0], userId: "u", updatedAt: F.epoch)
        let finance = DocumentItem(title: "Finance", content: "index funds compound", vector: [0, 1], userId: "u", updatedAt: F.epoch.addingTimeInterval(1))
        let foreign = DocumentItem(title: "Gardening abroad", content: "tomato", vector: [1, 0], userId: "v")
        for doc in [garden, finance, foreign] { try await store.saveDocument(doc: doc) }

        #expect(try await store.searchDocuments(query: "tomato sunlight", vector: nil, limit: 1, userId: "u").map(\.id) == [garden.id])
        #expect(try await store.searchDocuments(query: nil, vector: [0, 1], limit: 1, userId: "u").map(\.id) == [finance.id])
        #expect(try await store.searchDocuments(query: "TOMATO", vector: [0, 1], limit: 2, userId: "u").map(\.id) == [finance.id, garden.id], "alpha 0.7 vector outranks beta 0.3 keyword")
        // No query at all: every score is zero, so the newest document wins the tie-break.
        #expect(try await store.searchDocuments(query: nil, vector: nil, limit: 5, userId: "u").map(\.id) == [finance.id, garden.id])
        #expect(try await store.searchDocuments(query: "tomato", vector: nil, limit: 0, userId: "u").isEmpty)
        #expect(try await store.searchDocuments(query: "tomato", vector: nil, limit: 5, userId: "nobody").isEmpty)
        #expect(Set(try await store.searchDocuments(query: "tomato", vector: nil, limit: 5, userId: nil).map(\.id)) == [garden.id, finance.id, foreign.id])
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.invalidSearchRequest("document limit must be between 0 and 500")) {
                try await store.searchDocuments(query: "q", vector: nil, limit: limit, userId: nil)
            }
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("document query is too large")) {
            try await store.searchDocuments(query: String(repeating: "q", count: 1_048_577), vector: nil, limit: 1, userId: nil)
        }
        await #expect(throws: ArchonMemoryError.invalidSearchRequest("document query vector must contain at most 16384 finite values")) {
            try await store.searchDocuments(query: nil, vector: [.nan], limit: 1, userId: nil)
        }
    }

    @Test("Feedback persists, upserts, filters, orders newest-first and bounds limits")
    func feedback() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let insight = UUID()
        let first = MemoryFeedbackEvent(insightID: insight, kind: .accepted, userId: "u", timestamp: F.epoch, metadata: ["note": "a"])
        let second = MemoryFeedbackEvent(insightID: insight, kind: .rejected, userId: "v", timestamp: F.epoch.addingTimeInterval(1))
        let third = MemoryFeedbackEvent(insightID: UUID(), kind: .recalled, userId: "u", timestamp: F.epoch.addingTimeInterval(2))
        for event in [first, second, third] { try await store.saveFeedback(event: event) }

        #expect(try await store.fetchFeedback(insightID: nil, userId: nil).map(\.id) == [third.id, second.id, first.id])
        #expect(try await store.fetchFeedback(insightID: insight, userId: nil).map(\.id) == [second.id, first.id])
        #expect(try await store.fetchFeedback(insightID: insight, userId: "u") == [first])
        #expect(try await store.fetchFeedback(insightID: nil, userId: "u", limit: 1).map(\.id) == [third.id])
        #expect(try await store.fetchFeedback(insightID: nil, userId: nil, limit: 0).isEmpty)
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.invalidSearchRequest("feedback limit must be between 0 and 500")) {
                try await store.fetchFeedback(insightID: nil, userId: nil, limit: limit)
            }
        }
        await #expect(throws: ArchonMemoryError.inputTooLarge(maxBytes: 1_048_576)) {
            try await store.saveFeedback(event: MemoryFeedbackEvent(insightID: insight, kind: .edited, metadata: ["k": String(repeating: "x", count: 1_048_576)]))
        }
        for kind in [MemoryFeedbackKind.accepted, .rejected, .edited, .forgotten, .recalled] {
            let event = MemoryFeedbackEvent(insightID: UUID(), kind: kind)
            try await store.saveFeedback(event: event)
            #expect(try await store.fetchFeedback(insightID: event.insightID, userId: nil).first?.kind == kind)
        }
    }

    @Test("Recall log is chronological, scope-filtered and limit-validated")
    func recallMessages() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let messages = [
            RecallMessage(role: .user, content: "second", userId: "u", agentId: "a", runId: "r", timestamp: F.epoch.addingTimeInterval(2)),
            RecallMessage(role: .assistant, content: "first", userId: "u", agentId: "a", runId: "r", timestamp: F.epoch.addingTimeInterval(1)),
            RecallMessage(role: .system, content: "third", userId: "u", agentId: "b", runId: "s", timestamp: F.epoch.addingTimeInterval(3)),
            RecallMessage(role: .user, content: "foreign", userId: "v", timestamp: F.epoch)
        ]
        for message in messages { try await store.logRecallMessage(message: message) }
        let mine = try await store.fetchRecallMessages(userId: "u", agentId: nil, runId: nil)
        #expect(mine.map(\.content) == ["first", "second", "third"])
        #expect(mine.map(\.role) == [.assistant, .user, .system])
        #expect(mine.first == messages[1])
        #expect(try await store.fetchRecallMessages(userId: "u", agentId: "a", runId: nil).map(\.content) == ["first", "second"])
        #expect(try await store.fetchRecallMessages(userId: "u", agentId: nil, runId: "s").map(\.content) == ["third"])
        #expect(try await store.fetchRecallMessages(userId: "u", agentId: nil, runId: nil, limit: 2).map(\.content) == ["first", "second"])
        #expect(try await store.fetchRecallMessages(userId: nil, agentId: nil, runId: nil, limit: 0).isEmpty)
        #expect(try await store.fetchRecallMessages(userId: nil, agentId: nil, runId: nil).count == 4)
        for limit in [-1, 501] {
            await #expect(throws: ArchonMemoryError.invalidSearchRequest("recall limit must be between 0 and 500")) {
                try await store.fetchRecallMessages(userId: nil, agentId: nil, runId: nil, limit: limit)
            }
        }
    }

    @Test("Summaries upsert by id and the newest matching scope wins")
    func summaries() async throws {
        let store = try LocalVectorStore(inMemory: true)
        #expect(try await store.fetchSummary(userId: "u", agentId: nil, runId: nil) == nil)
        let id = UUID()
        let first = ConversationSummary(id: id, userId: "u", agentId: "a", runId: "r", summary: "v1", messageCount: 2, lastMessageTimestamp: F.epoch, createdAt: F.epoch, updatedAt: F.epoch)
        try await store.saveSummary(summary: first)
        #expect(try await store.fetchSummary(userId: "u", agentId: "a", runId: "r") == first)
        let second = ConversationSummary(id: id, userId: "u", agentId: "a", runId: "r", summary: "v2", messageCount: 5, lastMessageTimestamp: F.epoch.addingTimeInterval(9), createdAt: F.epoch.addingTimeInterval(100), updatedAt: F.epoch.addingTimeInterval(10))
        try await store.saveSummary(summary: second)
        let stored = try #require(try await store.fetchSummary(userId: "u", agentId: nil, runId: nil))
        #expect(stored.id == id && stored.summary == "v2" && stored.messageCount == 5)
        #expect(stored.lastMessageTimestamp == F.epoch.addingTimeInterval(9) && stored.updatedAt == F.epoch.addingTimeInterval(10))
        #expect(stored.createdAt == F.epoch, "createdAt is preserved on upsert")

        let newerOtherRun = ConversationSummary(userId: "u", agentId: "a", runId: "other", summary: "other", messageCount: 1, updatedAt: F.epoch.addingTimeInterval(50))
        try await store.saveSummary(summary: newerOtherRun)
        #expect(try await store.fetchSummary(userId: "u", agentId: nil, runId: nil)?.summary == "other")
        #expect(try await store.fetchSummary(userId: "u", agentId: nil, runId: "r")?.summary == "v2")
        #expect(try await store.fetchSummary(userId: "v", agentId: nil, runId: nil) == nil)
    }

    @Test("History rows round-trip and filter by memory and user")
    func historyLog() async throws {
        let store = try LocalVectorStore(inMemory: true)
        let memory = UUID()
        let add = MemoryHistoryItem(memoryId: memory, action: .add, newMemory: "n", timestamp: F.epoch, userId: "u")
        let update = MemoryHistoryItem(memoryId: memory, action: .update, oldMemory: "n", newMemory: "n2", timestamp: F.epoch.addingTimeInterval(1), userId: "u")
        let foreign = MemoryHistoryItem(memoryId: UUID(), action: .delete, oldMemory: "x", timestamp: F.epoch.addingTimeInterval(2), userId: "v")
        for entry in [add, update, foreign] { try await store.logHistory(item: entry) }
        #expect(try await store.fetchHistory(memoryId: memory, userId: nil) == [update, add])
        #expect(try await store.fetchHistory(memoryId: nil, userId: "v") == [foreign])
        #expect(try await store.fetchHistory(memoryId: nil, userId: nil).count == 3)
        #expect(try await store.fetchHistory(memoryId: memory, userId: "v").isEmpty)
    }

    @Test("Core memory blocks upsert per key and are isolated per user scope")
    func coreBlocks() async throws {
        let store = try LocalVectorStore(inMemory: true)
        #expect(try await store.getCoreMemoryBlock().isEmpty)
        try await store.setCoreMemoryBlock(key: "persona", value: "v1")
        try await store.setCoreMemoryBlock(key: "persona", value: "v2")
        try await store.setCoreMemoryBlock(key: "human", value: "")
        try await store.setCoreMemoryBlock(key: "persona", value: "scoped", userId: "u")
        #expect(try await store.getCoreMemoryBlock() == ["persona": "v2", "human": ""])
        #expect(try await store.getCoreMemoryBlock(userId: nil) == ["persona": "v2", "human": ""])
        #expect(try await store.getCoreMemoryBlock(userId: "u") == ["persona": "scoped"])
        #expect(try await store.getCoreMemoryBlock(userId: "v").isEmpty)
        try await store.reset()
        #expect(try await store.getCoreMemoryBlock().isEmpty)
        #expect(try await store.getCoreMemoryBlock(userId: "u").isEmpty)
    }

    @Test("indexRecords pages past the 500-row batch in id order and skips deleted or vectorless rows")
    func indexRecords() async throws {
        let store = try LocalVectorStore(inMemory: true)
        #expect(try await store.indexRecords().isEmpty)
        #expect(try await store.indexRecordCount() == 0)
        let items = (0..<1_001).map { MemoryItem(memory: "m\($0)", vector: [Float($0), 1]) }
        try await store.saveBatch(items: items)
        let vectorless = MemoryItem(memory: "no vector")
        try await store.save(item: vectorless)
        try await store.delete(id: items[0].id)

        let records = try await store.indexRecords()
        #expect(records.count == 1_000)
        #expect(records.map(\.id.uuidString) == records.map(\.id.uuidString).sorted())
        #expect(Set(records.map(\.id)) == Set(items.dropFirst().map(\.id)))
        #expect(records.first { $0.id == items[7].id }?.vector == [7, 1])
        #expect(try await store.indexRecordCount() == 1_000)

        // The rebuild source feeds a real index end to end.
        let source: any VectorIndexRebuildSource = store
        let index = try InMemoryVectorIndex(dimension: 2)
        try await index.rebuild(try await source.indexRecords())
        #expect(await index.count == 1_000)
    }

    @Test("indexRecords stops with CancellationError when its task is cancelled")
    func indexRecordsCancellation() async throws {
        let store = try LocalVectorStore(inMemory: true)
        try await store.save(item: MemoryItem(memory: "m", vector: [1]))
        let task = Task { () -> [VectorIndexRecord] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await store.indexRecords()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("filteredOverfetchLimit scales by inverse selectivity and clamps", arguments: [
        (10, 100, 1_000, 500, 100),
        (10, 1, 1_000, 500, 500),
        (10, 1_000, 1_000, 500, 10),
        (10, 2_000, 1_000, 500, 10),
        (3, 2, 3, 500, 5),
        (0, 5, 10, 500, 0),
        (-4, 5, 10, 500, 0),
        (10, 0, 10, 500, 10),
        (10, 5, 0, 500, 10),
        (600, 0, 0, 500, 500),
        (10, 1, 100, 50, 50),
        (10, 1, 100, -1, 0),
        (10, 1, 100, 0, 0)
    ])
    func filteredOverfetchLimit(baseLimit: Int, allowed: Int, total: Int, cap: Int, expected: Int) {
        #expect(LocalVectorStore.filteredOverfetchLimit(baseLimit: baseLimit, allowedCount: allowed, totalCount: total, cap: cap) == expected)
        if cap == 500 {
            #expect(LocalVectorStore.filteredOverfetchLimit(baseLimit: baseLimit, allowedCount: allowed, totalCount: total) == expected)
        }
    }

    @Test("A file-backed store persists every table across reopen and rejects an unwritable path")
    func fileBackedPersistence() async throws {
        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("store.sqlite").path
        let item = MemoryItem(memory: "durable fact", vector: [1, 0], userId: "u")
        let document = DocumentItem(title: "T", content: "C", userId: "u")
        let feedback = MemoryFeedbackEvent(insightID: UUID(), kind: .edited, userId: "u")
        do {
            let store = try LocalVectorStore(databasePath: path)
            try await store.save(item: item)
            try await store.saveDocument(doc: document)
            try await store.saveFeedback(event: feedback)
            try await store.setCoreMemoryBlock(key: "k", value: "v", userId: "u")
            try await store.logRecallMessage(message: RecallMessage(role: .user, content: "hello", userId: "u"))
            try await store.saveSummary(summary: ConversationSummary(userId: "u", summary: "s", messageCount: 1))
            try await store.logHistory(item: MemoryHistoryItem(memoryId: item.id, action: .add, newMemory: item.memory, userId: "u"))
        }
        let reopened = try LocalVectorStore(databasePath: path, alpha: 1, beta: 0, decayLambda: 0)
        #expect(try await reopened.search(query: nil, vector: [1, 0], limit: 5, filters: MemoryFilter(userId: "u")).map(\.item.id) == [item.id])
        #expect(try await reopened.search(query: "durable", vector: nil, limit: 5, filters: nil).first?.item.id == item.id, "FTS index survives reopen")
        #expect(try await reopened.fetchAllDocuments(userId: "u").map(\.id) == [document.id])
        #expect(try await reopened.fetchFeedback(insightID: nil, userId: "u").map(\.id) == [feedback.id])
        #expect(try await reopened.getCoreMemoryBlock(userId: "u") == ["k": "v"])
        #expect(try await reopened.fetchRecallMessages(userId: "u", agentId: nil, runId: nil).map(\.content) == ["hello"])
        #expect(try await reopened.fetchSummary(userId: "u", agentId: nil, runId: nil)?.summary == "s")
        #expect(try await reopened.fetchHistory(memoryId: item.id, userId: nil).count == 1)

        #expect(throws: (any Error).self) {
            _ = try LocalVectorStore(databasePath: directory.appendingPathComponent("missing-dir/store.sqlite").path)
        }
        #expect(throws: (any Error).self) {
            _ = try LocalGraphStore(databasePath: directory.appendingPathComponent("missing-dir/graph.sqlite").path)
        }
    }

    @Test("reset clears search state so stale vectors never resurface")
    func resetClearsCaches() async throws {
        let store = try LocalVectorStore(inMemory: true)
        try await store.save(item: MemoryItem(memory: "stale", vector: [1, 0]))
        #expect(try await store.search(query: nil, vector: [1, 0], limit: 5, filters: nil).count == 1)
        try await store.reset()
        #expect(try await store.search(query: nil, vector: [1, 0], limit: 5, filters: nil).isEmpty)
        #expect(try await store.search(query: "stale", vector: nil, limit: 5, filters: nil).isEmpty)
        #expect(try await store.fetchPendingSyncItems().isEmpty)
        let fresh = MemoryItem(memory: "fresh", vector: [1, 0])
        try await store.save(item: fresh)
        #expect(try await store.search(query: nil, vector: [1, 0], limit: 5, filters: nil).map(\.item.id) == [fresh.id])
    }
}

@Suite("Verification: LocalGraphStore and GraphStore defaults")
struct GraphStoreVerificationTests {
    @Test("Entities upsert, look up case-insensitively and respect user scope")
    func entities() async throws {
        let store = try LocalGraphStore(inMemory: true)
        let id = UUID()
        try await store.saveEntity(Entity(id: id, name: "Ada", type: "Person", userId: "u", agentId: "a", runId: "r", metadata: ["k": "v"], createdAt: F.epoch, updatedAt: F.epoch, version: 1))
        let global = Entity(name: "Earth", type: "Planet")
        try await store.saveEntity(global)

        let stored = try #require(try await store.fetchEntity(id: id))
        #expect(stored.name == "Ada" && stored.type == "Person" && stored.userId == "u" && stored.agentId == "a" && stored.runId == "r")
        #expect(stored.metadata == ["k": "v"] && stored.createdAt == F.epoch && stored.version == 1 && !stored.isDeleted)
        #expect(try await store.fetchEntity(name: "ADA", userId: "u")?.id == id)
        #expect(try await store.fetchEntity(name: "ada", userId: nil)?.id == id)
        #expect(try await store.fetchEntity(name: "Ada", userId: "someone-else") == nil)
        #expect(try await store.fetchEntity(name: "earth", userId: "anyone")?.id == global.id, "unscoped entities are visible to every user")
        #expect(try await store.fetchEntity(name: "Nobody", userId: nil) == nil)
        #expect(try await store.fetchEntity(id: UUID()) == nil)

        try await store.saveEntity(Entity(id: id, name: "Ada Lovelace", type: "Mathematician", userId: "u", updatedAt: F.epoch.addingTimeInterval(5), version: 2))
        let updated = try #require(try await store.fetchEntity(id: id))
        #expect(updated.name == "Ada Lovelace" && updated.type == "Mathematician" && updated.version == 2 && updated.metadata.isEmpty)
        #expect(try await store.fetchEntities(userId: "u").map(\.id) == [id])
        #expect(Set(try await store.fetchEntities(userId: nil).map(\.id)) == [id, global.id])
        #expect(try await store.fetchEntities(userId: "v").isEmpty)
    }

    @Test("Relations traverse, upsert weight and soft delete individually")
    func relations() async throws {
        let store = try LocalGraphStore(inMemory: true)
        let ada = Entity(name: "Ada", type: "Person", userId: "u")
        let london = Entity(name: "London", type: "Location", userId: "u")
        let maths = Entity(name: "Maths", userId: "u")
        for entity in [ada, london, maths] { try await store.saveEntity(entity) }
        let lives = Relation(sourceEntityId: ada.id, targetEntityId: london.id, relationshipType: "lives_in", userId: "u", metadata: ["since": "1835"], weight: 0.5)
        let studies = Relation(sourceEntityId: ada.id, targetEntityId: maths.id, relationshipType: "studies", userId: "u")
        try await store.saveRelation(lives)
        try await store.saveRelation(studies)

        let stored = try #require(try await store.fetchRelation(id: lives.id))
        #expect(stored.sourceEntityId == ada.id && stored.targetEntityId == london.id && stored.relationshipType == "lives_in")
        #expect(stored.userId == "u" && stored.metadata == ["since": "1835"] && stored.weight == 0.5 && !stored.isDeleted)
        #expect(try await store.fetchRelation(id: UUID()) == nil)

        let outgoing = try await store.fetchRelations(from: ada.id)
        #expect(Set(outgoing.map(\.target.name)) == ["London", "Maths"])
        #expect(outgoing.first { $0.relation.id == lives.id }?.target.id == london.id)
        #expect(try await store.fetchRelations(from: london.id).isEmpty)
        #expect(Set(try await store.fetchTriples(userId: "u")) == [
            GraphTriple(sourceEntityName: "Ada", sourceEntityType: "Person", relationshipType: "lives_in", targetEntityName: "London", targetEntityType: "Location"),
            GraphTriple(sourceEntityName: "Ada", sourceEntityType: "Person", relationshipType: "studies", targetEntityName: "Maths", targetEntityType: "Concept")
        ])
        #expect(try await store.fetchTriples(userId: "v").isEmpty)
        #expect(try await store.fetchTriples(userId: nil).count == 2)

        var reweighted = lives
        reweighted.weight = 0.9
        reweighted.relationshipType = "resides_in"
        reweighted.version = 2
        try await store.saveRelation(reweighted)
        let updated = try #require(try await store.fetchRelation(id: lives.id))
        #expect(updated.weight == 0.9 && updated.relationshipType == "resides_in" && updated.version == 2)

        try await store.deleteRelation(id: studies.id)
        #expect(try await store.fetchRelation(id: studies.id)?.isDeleted == true)
        #expect(try await store.fetchRelations(from: ada.id).map(\.relation.id) == [lives.id])
        #expect(try await store.fetchTriples(userId: "u").map(\.relationshipType) == ["resides_in"])
        try await store.deleteRelation(id: UUID())
    }

    @Test("Deleting an entity cascades to its edges in both directions")
    func deleteEntityCascade() async throws {
        let store = try LocalGraphStore(inMemory: true)
        let a = Entity(name: "A")
        let b = Entity(name: "B")
        let c = Entity(name: "C")
        for entity in [a, b, c] { try await store.saveEntity(entity) }
        let ab = Relation(sourceEntityId: a.id, targetEntityId: b.id, relationshipType: "ab")
        let ca = Relation(sourceEntityId: c.id, targetEntityId: a.id, relationshipType: "ca")
        let cb = Relation(sourceEntityId: c.id, targetEntityId: b.id, relationshipType: "cb")
        for relation in [ab, ca, cb] { try await store.saveRelation(relation) }

        try await store.deleteEntity(id: a.id)
        #expect(try await store.fetchEntity(id: a.id)?.isDeleted == true)
        #expect(try await store.fetchEntity(name: "A", userId: nil) == nil)
        #expect(try await store.fetchRelation(id: ab.id)?.isDeleted == true)
        #expect(try await store.fetchRelation(id: ca.id)?.isDeleted == true)
        #expect(try await store.fetchRelation(id: cb.id)?.isDeleted == false)
        #expect(try await store.fetchTriples(userId: nil).map(\.relationshipType) == ["cb"])
        #expect(Set(try await store.fetchEntities(userId: nil).map(\.name)) == ["B", "C"])
    }

    @Test("deleteAll scopes by user, agent and run without touching unrelated graph data")
    func deleteAllScopes() async throws {
        let store = try LocalGraphStore(inMemory: true)
        let mine = Entity(name: "Mine", userId: "u", agentId: "a1", runId: "r1")
        let mineOtherAgent = Entity(name: "MineOther", userId: "u", agentId: "a2", runId: "r1")
        let theirs = Entity(name: "Theirs", userId: "v", agentId: "a1", runId: "r1")
        for entity in [mine, mineOtherAgent, theirs] { try await store.saveEntity(entity) }
        let mineEdge = Relation(sourceEntityId: mine.id, targetEntityId: mineOtherAgent.id, relationshipType: "m", userId: "u")
        let otherEdge = Relation(sourceEntityId: mineOtherAgent.id, targetEntityId: mineOtherAgent.id, relationshipType: "self", userId: "u")
        let theirEdge = Relation(sourceEntityId: theirs.id, targetEntityId: theirs.id, relationshipType: "t", userId: "v")
        for relation in [mineEdge, otherEdge, theirEdge] { try await store.saveRelation(relation) }

        try await store.deleteAll(userId: "u", agentId: "a1", runId: nil)
        #expect(Set(try await store.fetchEntities(userId: nil).map(\.name)) == ["MineOther", "Theirs"])
        #expect(try await store.fetchRelation(id: mineEdge.id)?.isDeleted == true)
        #expect(try await store.fetchRelation(id: otherEdge.id)?.isDeleted == false)
        #expect(try await store.fetchRelation(id: theirEdge.id)?.isDeleted == false)

        try await store.deleteAll(userId: "u", agentId: nil, runId: nil)
        #expect(try await store.fetchEntities(userId: nil).map(\.name) == ["Theirs"])
        #expect(try await store.fetchRelation(id: otherEdge.id)?.isDeleted == true)
        #expect(try await store.fetchRelation(id: theirEdge.id)?.isDeleted == false)

        try await store.deleteAll(userId: nil, agentId: nil, runId: nil)
        #expect(try await store.fetchEntities(userId: nil).isEmpty)
        #expect(try await store.fetchRelation(id: theirEdge.id)?.isDeleted == true)
    }

    @Test("Graph sync bookkeeping tracks pending entities and relations")
    func graphPendingSync() async throws {
        let store = try LocalGraphStore(inMemory: true)
        let a = Entity(name: "A")
        let b = Entity(name: "B")
        try await store.saveEntity(a)
        try await store.saveEntity(b)
        let edge = Relation(sourceEntityId: a.id, targetEntityId: b.id, relationshipType: "e")
        try await store.saveRelation(edge)
        var pending = try await store.fetchPendingSyncGraph()
        #expect(Set(pending.entities.map(\.id)) == [a.id, b.id] && pending.relations.map(\.id) == [edge.id])
        try await store.markGraphSynced(entityIds: [a.id], relationIds: [])
        pending = try await store.fetchPendingSyncGraph()
        #expect(pending.entities.map(\.id) == [b.id] && pending.relations.map(\.id) == [edge.id])
        try await store.markGraphSynced(entityIds: [b.id, UUID()], relationIds: [edge.id])
        pending = try await store.fetchPendingSyncGraph()
        #expect(pending.entities.isEmpty && pending.relations.isEmpty)
        try await store.deleteEntity(id: a.id)
        pending = try await store.fetchPendingSyncGraph()
        #expect(pending.entities.map(\.id) == [a.id] && pending.entities.first?.isDeleted == true)
        #expect(pending.relations.map(\.id) == [edge.id] && pending.relations.first?.isDeleted == true)
    }

    @Test("A file-backed graph store persists across reopen")
    func graphPersistence() async throws {
        let directory = try F.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("graph.sqlite").path
        let a = Entity(name: "A", userId: "u")
        let b = Entity(name: "B", userId: "u")
        do {
            let store = try LocalGraphStore(databasePath: path)
            try await store.saveEntity(a)
            try await store.saveEntity(b)
            try await store.saveRelation(Relation(sourceEntityId: a.id, targetEntityId: b.id, relationshipType: "links", userId: "u"))
        }
        let reopened = try LocalGraphStore(databasePath: path)
        #expect(try await reopened.fetchTriples(userId: "u") == [GraphTriple(sourceEntityName: "A", relationshipType: "links", targetEntityName: "B")])
        #expect(try await reopened.fetchEntity(id: a.id)?.name == "A")
    }

    @Test("GraphStore protocol defaults return nil or no-op for stores without id lookups")
    func protocolDefaults() async throws {
        let minimal = MinimalGraphStore()
        let entity = Entity(name: "E")
        let relation = Relation(sourceEntityId: entity.id, targetEntityId: entity.id, relationshipType: "self")
        try await minimal.saveEntity(entity)
        try await minimal.saveRelation(relation)
        let store: any GraphStore = minimal
        #expect(try await store.fetchEntity(id: entity.id) == nil)
        #expect(try await store.fetchRelation(id: relation.id) == nil)
        try await store.deleteRelation(id: relation.id)
        #expect(await minimal.relations.map(\.id) == [relation.id])
        #expect(try await store.fetchEntity(name: "E", userId: nil)?.id == entity.id)

        // The client accepts a minimal custom graph store end to end.
        let llm = ScriptedLLMProvider()
        try await llm.script(operations: [MemoryOperation(event: .add, memory: "Ada lives in London")])
        let client = try await F.makeClient(llm: llm, graphStore: minimal)
        _ = try await client.add(messages: [Message(role: .user, content: "Ada lives in London")])
        #expect(try await client.getEntities().map(\.name) == ["E", "Ada", "London"])
        try await client.deleteAll()
        #expect(try await client.getEntities().isEmpty)
    }
}

@Suite("Verification: vector math, ranking and the in-memory index")
struct VectorMathVerificationTests {
    @Test("cosineSimilarity is bounded, symmetric and zero for invalid input")
    func cosine() {
        #expect(abs(VectorMath.cosineSimilarity([1, 2, 3], [2, 4, 6]) - 1) < 1e-6)
        #expect(abs(VectorMath.cosineSimilarity([1, 0], [1, 1]) - 0.70710677) < 1e-6)
        #expect(VectorMath.cosineSimilarity([1, 2], [3, -1]) == VectorMath.cosineSimilarity([3, -1], [1, 2]))
        #expect(VectorMath.cosineSimilarity([], []) == 0)
        #expect(VectorMath.cosineSimilarity([1], [1, 2]) == 0)
        #expect(VectorMath.cosineSimilarity([.nan, 1], [1, 1]) == 0)
        #expect(VectorMath.cosineSimilarity([1, 1], [.infinity, 1]) == 0)
        #expect(VectorMath.cosineSimilarity([0, 0], [1, 1]) == 0)
        let huge = [Float](repeating: .greatestFiniteMagnitude, count: 2)
        let overflowed = VectorMath.cosineSimilarity(huge, huge)
        #expect(overflowed.isFinite && (-1...1).contains(overflowed))
        #expect(VectorMath.cosineSimilarity([1e-30, 0], [1e-30, 0]) == 0, "an underflowing norm fails closed instead of dividing by zero")
    }

    @Test("batchCosineSimilarities zero-fills empty, mismatched and zero rows")
    func batchCosine() {
        #expect(VectorMath.batchCosineSimilarities(query: [], rows: [[1]]) == [0])
        #expect(VectorMath.batchCosineSimilarities(query: [1, 0], rows: []).isEmpty)
        let result = VectorMath.batchCosineSimilarities(query: [1, 0], rows: [[2, 0], [1, 2, 3], [0, 0], [0, 5], [-3, 0], []])
        #expect(result.count == 6)
        #expect(abs(result[0] - 1) < 1e-6)
        #expect(result[1] == 0 && result[2] == 0 && result[5] == 0)
        #expect(abs(result[3]) < 1e-6)
        #expect(abs(result[4] + 1) < 1e-6)
        #expect(VectorMath.batchCosineSimilarities(query: [0, 0], rows: [[1, 1]]) == [0])
    }

    @Test("euclideanDistance and normalize")
    func distanceAndNormalize() {
        #expect(VectorMath.euclideanDistance([0, 0], [3, 4]) == 5)
        #expect(VectorMath.euclideanDistance([1, 2], [1, 2]) == 0)
        #expect(VectorMath.euclideanDistance([1], [1, 2]) == .greatestFiniteMagnitude)
        #expect(VectorMath.euclideanDistance([], []) == .greatestFiniteMagnitude)
        #expect(VectorMath.normalize([3, 4]) == [0.6, 0.8])
        #expect(VectorMath.normalize([]).isEmpty)
        #expect(VectorMath.normalize([0, 0]) == [0, 0])
        let unit = VectorMath.normalize([-2, 0, 0])
        #expect(unit == [-1, 0, 0])
    }

    @Test("HybridRankingOptions stores weights, exposes the standard preset and round-trips")
    func rankingOptions() throws {
        let standard = HybridRankingOptions.standard
        #expect(standard.alpha == 0.7 && standard.beta == 0.3 && standard.decayLambda == 0.01)
        #expect(standard == HybridRankingOptions())
        var options = HybridRankingOptions(alpha: -1, beta: -2, decayLambda: -3)
        #expect(options.alpha == 0 && options.beta == 0 && options.decayLambda == 0)
        options.alpha = 0.25
        options.beta = 0.5
        options.decayLambda = 0.1
        #expect(try F.roundTrip(options) == options)
        #expect(abs(options.decay(ageDays: 10) - exp(-1)) < 1e-6)
        #expect(options.decay(ageDays: -5) == 1)
        #expect(options.decay(ageDays: .infinity) == 0)
        #expect(abs(options.score(dense: 0.8, sparse: 0.4, ageDays: 10, weight: 2) - (0.25 * 0.8 + 0.5 * 0.4 * exp(-1)) * 2) < 1e-6)
        #expect(options.score(dense: .nan, sparse: 1, ageDays: 0, weight: 1) == 0)
        #expect(options.score(dense: -1, sparse: 0, ageDays: 0, weight: 1) == 0, "a negative blend is clamped to zero")
        #expect(options.score(dense: 1, sparse: 1, ageDays: 0, weight: -1) == 0)
    }

    @Test("Ranking candidates carry their inputs through to ranked output")
    func rankingCandidates() {
        let high = UUID()
        let low = UUID()
        let zero = UUID()
        let candidate = HybridRankingCandidate(id: high, dense: 0.9, sparse: 0.2, ageDays: 3, weight: 1.5)
        #expect(candidate.id == high && candidate.dense == 0.9 && candidate.sparse == 0.2 && candidate.ageDays == 3 && candidate.weight == 1.5)
        let ranked = HybridRankingOptions(alpha: 1, beta: 0, decayLambda: 0).rank([
            HybridRankingCandidate(id: low, dense: 0.1, sparse: 0, ageDays: 0, weight: 1),
            HybridRankingCandidate(id: zero, dense: nil, sparse: 9, ageDays: 0, weight: 1),
            candidate
        ])
        #expect(ranked.map(\.id) == [high, low])
        #expect(abs(ranked[0].score - 1.35) < 1e-6)
        #expect(ranked[0].dense == 0.9 && ranked[0].sparse == 0.2)
        let manual = HybridRankedCandidate(id: high, score: 1, dense: nil, sparse: 0.5)
        #expect(manual.id == high && manual.score == 1 && manual.dense == nil && manual.sparse == 0.5)
        #expect(HybridRankingOptions().rank([]).isEmpty)
    }

    @Test("InMemoryVectorIndex validates dimension, limits and vectors at every entry point")
    func inMemoryIndexValidation() async throws {
        #expect(throws: VectorIndexError.invalidDimension(expected: 1, actual: 0)) { _ = try InMemoryVectorIndex(dimension: 0) }
        #expect(throws: VectorIndexError.invalidDimension(expected: 1, actual: -3)) { _ = try InMemoryVectorIndex(dimension: -3) }
        let index = try InMemoryVectorIndex(dimension: 2)
        #expect(index.dimension == 2)
        #expect(await index.count == 0)
        await #expect(throws: VectorIndexError.emptyVector) { try await index.upsert(id: UUID(), vector: []) }
        await #expect(throws: VectorIndexError.invalidDimension(expected: 2, actual: 3)) { try await index.upsert(id: UUID(), vector: [1, 2, 3]) }
        await #expect(throws: VectorIndexError.nonFiniteComponent) { try await index.upsert(id: UUID(), vector: [1, .nan]) }
        await #expect(throws: VectorIndexError.invalidLimit(-1)) { try await index.search(VectorIndexQuery(vector: [1, 0], limit: -1)) }
        await #expect(throws: VectorIndexError.invalidLimit(501)) { try await index.search(VectorIndexQuery(vector: [1, 0], limit: 501)) }
        await #expect(throws: VectorIndexError.emptyVector) { try await index.search(VectorIndexQuery(vector: [], limit: 1)) }
        await #expect(throws: VectorIndexError.invalidDimension(expected: 2, actual: 1)) { try await index.search(VectorIndexQuery(vector: [1], limit: 0)) }
        let duplicate = UUID()
        await #expect(throws: VectorIndexError.duplicateID(duplicate)) {
            try await index.rebuild([VectorIndexRecord(id: duplicate, vector: [1, 0]), VectorIndexRecord(id: duplicate, vector: [0, 1])])
        }
        #expect(await index.count == 0)
        #expect(try await index.search(VectorIndexQuery(vector: [1, 0], limit: 500)).isEmpty)
        #expect(try await index.remove(id: UUID()) == false)
    }

    @Test("InMemoryVectorIndex works through the VectorIndex existential under concurrent upserts")
    func inMemoryIndexConcurrency() async throws {
        let index: any VectorIndex = try InMemoryVectorIndex(dimension: 3)
        let ids = (0..<200).map { _ in UUID() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (offset, id) in ids.enumerated() {
                group.addTask { try await index.upsert(id: id, vector: [1, Float(offset), 0]) }
            }
            try await group.waitForAll()
        }
        #expect(await index.count == 200)
        let best = try await index.search(VectorIndexQuery(vector: [1, 0, 0], limit: 1))
        #expect(best.map(\.id) == [ids[0]])
        #expect(abs(try #require(best.first?.similarity) - 1) < 1e-6)
        let allowed = try await index.search(VectorIndexQuery(vector: [1, 0, 0], limit: 10, allowedIDs: [ids[5], ids[9]]))
        #expect(allowed.map(\.id) == [ids[5], ids[9]])
        #expect(try await index.search(VectorIndexQuery(vector: [1, 0, 0], limit: 10, allowedIDs: [])).isEmpty)
        #expect(try await index.remove(id: ids[0]))
        #expect(await index.count == 199)
        try await index.rebuild([])
        #expect(await index.count == 0)
    }
}
