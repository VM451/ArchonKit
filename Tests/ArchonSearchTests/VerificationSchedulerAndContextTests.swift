import ArchonCore
import Foundation
import GRDB
import SwiftData
import Testing
@testable import ArchonSearch

private func roundTrip<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

@Suite("Verification: crawl scheduling")
struct VerificationSchedulingTests {
    @Test("CrawlScheduleOptions defaults and clamped accessors")
    func scheduleOptions() throws {
        let defaults = CrawlScheduleOptions()
        #expect(defaults.maxQueuedPerHost == 100 && defaults.maxHostsInFlight == 4 && defaults.maxRetries == 3)
        #expect(defaults.baseDelay == 1 && defaults.maxDelay == 30 && defaults.backoffCap == 300)
        #expect(defaults.depthPenalty == 0.5 && defaults.failurePenalty == 1)
        #expect(try roundTrip(defaults) == defaults)
        let hostile = CrawlScheduleOptions(maxQueuedPerHost: -1, maxHostsInFlight: 0, maxRetries: -9, baseDelay: -2,
                                           maxDelay: -1, backoffCap: 0, depthPenalty: -3, failurePenalty: -4)
        #expect(hostile.clampedMaxQueuedPerHost == 1 && hostile.clampedMaxHostsInFlight == 1 && hostile.clampedMaxRetries == 1)
        #expect(hostile.clampedBaseDelay == 0 && hostile.clampedMaxDelay == 0 && hostile.clampedBackoffCap == 1)
        #expect(hostile.clampedDepthPenalty == 0 && hostile.clampedFailurePenalty == 0)
        #expect(hostile.exponentialDelay(failures: 5) == 0)
        #expect(defaults.clampedDelay(.infinity) == 300 && defaults.clampedDelay(.nan) == 300)
        #expect(defaults.clampedDelay(-1) == 0 && defaults.clampedDelay(12) == 12 && defaults.clampedDelay(9_999) == 300)
        #expect(defaults.clampedMaxQueuedPerHost == 100 && defaults.clampedBackoffCap == 300 && defaults.clampedBaseDelay == 1)
    }

    @Test("exponentialDelay doubles per failure and saturates at maxDelay and backoffCap")
    func exponentialDelay() {
        let options = CrawlScheduleOptions(baseDelay: 1, maxDelay: 30, backoffCap: 300)
        #expect(options.exponentialDelay(failures: 0) == 1 && options.exponentialDelay(failures: -3) == 1)
        #expect((1...5).map { options.exponentialDelay(failures: $0) } == [1, 2, 4, 8, 16])
        #expect(options.exponentialDelay(failures: 6) == 30 && options.exponentialDelay(failures: 1_000_000) == 30)
        let capped = CrawlScheduleOptions(baseDelay: 1, maxDelay: 10_000, backoffCap: 20)
        #expect(capped.exponentialDelay(failures: 10) == 20)
    }

    @Test("CrawlHostOutcome and CrawlStatus values")
    func outcomes() throws {
        #expect(CrawlHostOutcome.success == .success && CrawlHostOutcome.serverError != .success)
        #expect(CrawlHostOutcome.rateLimited(retryAfter: 3) == .rateLimited(retryAfter: 3))
        #expect(CrawlHostOutcome.rateLimited(retryAfter: 3) != .rateLimited(retryAfter: nil))
        #expect([CrawlStatus.pending, .crawling, .completed, .failed].map(\.rawValue) == ["pending", "crawling", "completed", "failed"])
        #expect(CrawlStatus(rawValue: "queued") == nil)
        #expect(try roundTrip([CrawlStatus.crawling, .completed]) == [.crawling, .completed])
    }

    @Test("CrawlNode and ScrapedPage store their fields; unknown status degrades to pending")
    func crawlModels() {
        let attempted = Date(timeIntervalSince1970: 10), added = Date(timeIntervalSince1970: 5), backoff = Date(timeIntervalSince1970: 20)
        let node = CrawlNode(urlString: "https://example.com/a", status: .crawling, priority: 7, retryCount: 2, lastAttemptedAt: attempted,
                             domain: "example.com", addedAt: added, robotsChecked: true, parentURLString: "https://example.com",
                             backoffUntil: backoff, depth: 3, failureCount: 4)
        #expect(node.statusValue == "crawling" && node.status == .crawling && node.priority == 7 && node.retryCount == 2)
        #expect(node.lastAttemptedAt == attempted && node.addedAt == added && node.robotsChecked && node.backoffUntil == backoff)
        #expect(node.parentURLString == "https://example.com" && node.depth == 3 && node.failureCount == 4 && node.domain == "example.com")
        node.status = .completed
        #expect(node.statusValue == "completed")
        node.statusValue = "garbage"
        #expect(node.status == .pending)
        let fresh = CrawlNode(urlString: "u", domain: "d")
        #expect(fresh.status == .pending && fresh.priority == 0 && fresh.retryCount == 0 && fresh.lastAttemptedAt == nil)
        #expect(!fresh.robotsChecked && fresh.parentURLString == nil && fresh.backoffUntil == nil && fresh.depth == 0 && fresh.failureCount == 0)

        let scrapedAt = Date(timeIntervalSince1970: 99)
        let page = ScrapedPage(urlString: "u", rawHTML: "<p>x</p>", scrapedText: "x", title: "T", minHashSignature: [1, 2], scrapedAt: scrapedAt)
        #expect(page.urlString == "u" && page.rawHTML == "<p>x</p>" && page.scrapedText == "x" && page.title == "T")
        #expect(page.minHashSignature == [1, 2] && page.scrapedAt == scrapedAt)
    }

    @Test("QueueNodeInfo and RobotsRules defaults and Codable")
    func queueNodeInfo() throws {
        let backoff = Date(timeIntervalSince1970: 50)
        let info = try roundTrip(QueueNodeInfo(urlString: "u", status: "failed", priority: 2, parentURLString: "p", backoffUntil: backoff,
                                               depth: 1, failureCount: 2, retryCount: 3))
        #expect(info.urlString == "u" && info.status == "failed" && info.priority == 2 && info.parentURLString == "p")
        #expect(info.backoffUntil == backoff && info.depth == 1 && info.failureCount == 2 && info.retryCount == 3)
        let bare = QueueNodeInfo(urlString: "u", status: "pending", priority: 0)
        #expect(bare.parentURLString == nil && bare.backoffUntil == nil && bare.depth == 0 && bare.failureCount == 0 && bare.retryCount == 0)
        #expect(RobotsRules().disallowPaths.isEmpty && RobotsRules().crawlDelay == nil)
        let rules = RobotsRules(disallowPaths: ["/private"], crawlDelay: 2)
        #expect(rules.disallowPaths == ["/private"] && rules.crawlDelay == 2)
    }

    private func makeQueue() throws -> FrontierQueueActor {
        let container = try ModelContainer(for: Schema([CrawlNode.self, ScrapedPage.self]),
                                           configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        return FrontierQueueActor(modelContainer: container)
    }

    @Test("Legacy dequeue drains every pending node even when the queue exceeds one fetch batch")
    func legacyDequeueDrainsLargeQueue() async throws {
        let directory = try verificationTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try (0..<60).map { index -> URL in
            let url = directory.appendingPathComponent("page-\(index).md")
            try "page \(index)".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let queue = try makeQueue()
        try await queue.enqueue(urls: urls, priority: 1, localWorkspaceRoots: [directory])
        #expect(try await queue.fetchAllNodes().count == 60)
        var drained = Set<String>()
        while let next = try await queue.dequeueNext(localWorkspaceRoots: [directory]) {
            #expect(drained.insert(next.lastPathComponent).inserted)
            try await queue.markCompleted(urlString: next.absoluteString)
            if drained.count > 60 { break }
        }
        #expect(drained.count == 60)
        #expect(try await queue.fetchAllNodes().allSatisfy { $0.status == "completed" })
    }

    @Test("Legacy dequeue serves the highest priority first and fetchAllNodes mirrors node state")
    func legacyPriorityAndState() async throws {
        let directory = try verificationTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let low = directory.appendingPathComponent("low.md"), high = directory.appendingPathComponent("high.md")
        try "low".write(to: low, atomically: true, encoding: .utf8)
        try "high".write(to: high, atomically: true, encoding: .utf8)
        let queue = try makeQueue()
        try await queue.enqueue(urls: [low, high, URL(fileURLWithPath: "/etc/hosts"), URL(string: "https://localhost/x")!],
                                priorities: [1, 9], parentURLString: "parent", depth: -2, localWorkspaceRoots: [directory])
        let nodes = try await queue.fetchAllNodes()
        #expect(nodes.count == 2, "unauthorised file and private-network URLs must be rejected")
        #expect(nodes.allSatisfy { $0.status == "pending" && $0.parentURLString == "parent" && $0.depth == 0 && $0.retryCount == 0 })
        #expect(try await queue.dequeueNext(localWorkspaceRoots: [directory])?.lastPathComponent == "high.md")
        try await queue.markFailed(urlString: high.absoluteString, retryAfter: 120)
        let failedOnce = try #require(try await queue.fetchAllNodes().first { $0.urlString == high.absoluteString })
        #expect(failedOnce.status == "pending" && failedOnce.retryCount == 1)
        #expect((failedOnce.backoffUntil?.timeIntervalSinceNow ?? 0) > 100)
        #expect(try await queue.dequeueNext(localWorkspaceRoots: [directory])?.lastPathComponent == "low.md")
        #expect(try await queue.dequeueNext(localWorkspaceRoots: [directory]) == nil)
        try await queue.markFailed(urlString: high.absoluteString)
        try await queue.markFailed(urlString: high.absoluteString)
        #expect(try await queue.fetchAllNodes().first { $0.urlString == high.absoluteString }?.status == "failed")
        await ArchonNetworkSecurity.withZeroCloud {
            try? await queue.enqueue(urls: [URL(string: "https://example.com/blocked")!])
        }
        #expect(try await queue.fetchAllNodes().count == 2)
    }
}

@Suite("Verification: StealthScraper contracts")
@MainActor
struct VerificationStealthScraperTests {
    @Test("ScrapeConfiguration defaults, action cap and Codable for every action")
    func configuration() throws {
        let defaults = ScrapeConfiguration()
        #expect(defaults.actions.isEmpty && defaults.convertToMarkdown && defaults.includeSelectors.isEmpty && defaults.excludeSelectors.isEmpty)
        let actions: [ScrapeAction] = [.scroll(times: 2), .click(selector: "#go"), .waitForSelector(selector: ".done", timeout: 1.5), .fill(selector: "input", text: "q")]
        let config = ScrapeConfiguration(actions: actions, convertToMarkdown: false, includeSelectors: ["main"], excludeSelectors: [".ad"])
        #expect(try roundTrip(config) == config)
        #expect(config.actions == actions && !config.convertToMarkdown && config.includeSelectors == ["main"] && config.excludeSelectors == [".ad"])
        #expect(ScrapeAction.scroll(times: 1) != .scroll(times: 2) && ScrapeAction.click(selector: "a") != .fill(selector: "a", text: ""))
        #expect(ScrapeConfiguration(actions: Array(repeating: .scroll(times: 1), count: 40)).actions.count == 32)
        #expect(try roundTrip(LivecrawlPolicy.full(scrapeConfig: config)) == .full(scrapeConfig: config))
        #expect(try roundTrip(LivecrawlPolicy.fast) == .fast)
        #expect(LivecrawlPolicy.fast != .full(scrapeConfig: defaults))
    }

    @Test("ScrapeOutputLimits publish the documented bounds")
    func outputLimits() {
        #expect(ScrapeOutputLimits.maximumBytes == 8_388_608)
        #expect(ScrapeOutputLimits.maximumCharacters == 2_097_152)
        #expect(ScrapeOutputLimits.maximumTitleBytes == 4_096)
        #expect(ScrapeOutputLimits.maximumSnapshotWidth == 2048 && ScrapeOutputLimits.maximumSnapshotHeight == 4096)
        let result = StealthScraper.ScrapeResult(urlString: "u", html: "<p>h</p>", text: "h", title: "t")
        #expect(result.urlString == "u" && result.html == "<p>h</p>" && result.text == "h" && result.title == "t")
    }

    @Test("scrape rejects non-public URLs, unauthorised files and Zero Cloud Mode before creating a web view")
    func scrapePolicy() async {
        let rejected = SearchError.extractionFailed(reason: "Only public HTTP(S) URLs or bounded local files are supported.")
        let scraper = StealthScraper()
        for bad in ["http://example.com/x", "https://127.0.0.1/x", "https://printer.local/x", "file:///etc/hosts", "data:text/html,hi"] {
            await #expect(throws: rejected) { _ = try await scraper.scrape(url: URL(string: bad)!) }
        }
        let scoped = StealthScraper(localWorkspaceRoots: [URL(fileURLWithPath: "/nonexistent-root"), URL(string: "https://example.com")!])
        await #expect(throws: rejected) { _ = try await scoped.scrape(url: URL(fileURLWithPath: "/etc/hosts"), configuration: ScrapeConfiguration()) }
        await ArchonNetworkSecurity.withZeroCloud {
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "WebKit scrape")) {
                _ = try await scraper.scrape(url: URL(string: "https://example.com/x")!)
            }
        }
    }
}

@Suite("Verification: persistence")
struct VerificationPersistenceTests {
    @Test("Record types use stable table names and default identifiers")
    func records() {
        #expect(ConversationRecord.databaseTableName == "conversations" && MessageRecord.databaseTableName == "messages")
        #expect(SearchSessionRecord.databaseTableName == "search_sessions" && SourceRecord.databaseTableName == "sources")
        #expect(CitationRecord.databaseTableName == "citations" && CacheEntryRecord.databaseTableName == "cache_entries")
        let created = Date(timeIntervalSince1970: 1), updated = Date(timeIntervalSince1970: 2)
        let conversation = ConversationRecord(id: "c", title: "T", createdAt: created, updatedAt: updated)
        #expect(conversation.id == "c" && conversation.title == "T" && conversation.createdAt == created && conversation.updatedAt == updated)
        #expect(UUID(uuidString: ConversationRecord(title: "T").id) != nil)
        let message = MessageRecord(id: "m", conversationId: "c", role: "user", content: "hi", createdAt: created)
        #expect(message.id == "m" && message.conversationId == "c" && message.role == "user" && message.content == "hi" && message.createdAt == created)
        let session = SearchSessionRecord(query: "q")
        #expect(session.conversationId == nil && session.searchDiagnosticsJson == nil && session.query == "q" && UUID(uuidString: session.id) != nil)
        let source = SourceRecord(url: "https://a.example", title: "T")
        #expect(source.sessionId == nil && source.passagesJson == "[]" && source.url == "https://a.example" && source.title == "T")
        let citation = CitationRecord(sourceId: "s", label: "[1]", url: "u")
        #expect(citation.passageId == nil && citation.title == nil && citation.snippet == nil && citation.sourceId == "s" && citation.label == "[1]" && citation.url == "u")
        let cache = CacheEntryRecord(url: "u", title: "T", text: "x", expiresAt: updated)
        #expect(cache.markdown.isEmpty && cache.metadataJson == "{}" && cache.expiresAt == updated && cache.url == "u" && cache.title == "T" && cache.text == "x")
    }

    @Test("SearchDatabase persists records on disk across instances and exposes read/write")
    func databaseOnDisk() async throws {
        let directory = try verificationTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("search.sqlite").path
        let created = Date(timeIntervalSince1970: 1_000)
        do {
            let database = try SearchDatabase(databasePath: path)
            try await database.write { db in
                try SearchSessionRecord(id: "s1", conversationId: "c1", query: "swift", createdAt: created, searchDiagnosticsJson: "{}").insert(db)
                try MessageRecord(id: "m1", conversationId: "c1", role: "user", content: "hi", createdAt: created).insert(db)
            }
        }
        let reopened = try SearchDatabase(databasePath: path)
        let session = try await reopened.read { db in try SearchSessionRecord.fetchOne(db, key: "s1") }
        #expect(session?.query == "swift" && session?.conversationId == "c1" && session?.searchDiagnosticsJson == "{}")
        #expect(abs((session?.createdAt.timeIntervalSince1970 ?? 0) - 1_000) < 0.001)
        #expect(try await reopened.read { db in try MessageRecord.fetchCount(db) } == 1)
        await #expect(throws: (any Error).self) {
            try await reopened.write { db in try MessageRecord(id: "m1", conversationId: "c1", role: "user", content: "dup").insert(db) }
        }
        try SearchDatabase.setupSchema(await reopened.dbWriter)
        let tables = try await reopened.dbWriter.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'grdb_%' AND name NOT LIKE 'sqlite_%' ORDER BY name")
        }
        #expect(tables == ["cache_entries", "citations", "conversations", "messages", "search_sessions", "sources"])
        let shared = try SearchDatabase(dbWriter: try DatabaseQueue())
        #expect(try await shared.read { db in try ConversationRecord.fetchCount(db) } == 0)
        #expect(throws: (any Error).self) { _ = try SearchDatabase(databasePath: "/nonexistent-directory/x/search.sqlite") }
    }

    @Test("Conversation repository upserts conversations and returns messages chronologically")
    func conversationRepository() async throws {
        let repository: any ConversationRepository = GRDBConversationRepository(database: try SearchDatabase(inMemory: true))
        #expect(try await repository.fetchConversation(id: "missing") == nil)
        try await repository.saveConversation(id: "c", title: "First")
        try await repository.saveConversation(id: "c", title: "Renamed")
        #expect(try await repository.fetchConversation(id: "c")?.title == "Renamed")
        try await repository.saveMessage(id: "m1", conversationId: "c", role: "user", content: "question")
        try await Task.sleep(nanoseconds: 20_000_000)
        try await repository.saveMessage(id: "m2", conversationId: "c", role: "assistant", content: "answer")
        try await repository.saveMessage(id: "other", conversationId: "d", role: "user", content: "elsewhere")
        let messages = try await repository.fetchMessages(conversationId: "c")
        #expect(messages.map(\.id) == ["m1", "m2"] && messages.map(\.role) == ["user", "assistant"] && messages.map(\.content) == ["question", "answer"])
        #expect(try await repository.fetchMessages(conversationId: "none").isEmpty)
    }

    @Test("Source repository round-trips sources, passages and citations by session and source")
    func sourceRepository() async throws {
        let repository: any SourceRepository = GRDBSourceRepository(database: try SearchDatabase(inMemory: true))
        let sourceID = UUID()
        let passage = SourcePassage(sourceID: sourceID, text: "passage", score: 0.5)
        let source = Source(id: sourceID, url: URL(string: "https://example.com/a")!, title: "T", passages: [passage], retrievedAt: Date(timeIntervalSince1970: 3_000))
        try await repository.saveSource(source, sessionId: "s1")
        try await repository.saveSource(Source(url: URL(string: "https://example.com/b")!, title: "Other"), sessionId: nil)
        let fetched = try await repository.fetchSources(sessionId: "s1")
        #expect(fetched.count == 1 && fetched[0].id == sourceID && fetched[0].title == "T" && fetched[0].passages == [passage])
        #expect(abs(fetched[0].retrievedAt.timeIntervalSince1970 - 3_000) < 0.001)
        #expect(try await repository.fetchSources(sessionId: "s2").isEmpty)

        let citation = Citation(label: "[S1]", sourceID: sourceID, passageID: passage.passageID, url: source.url, title: "T", snippet: "passage")
        let bare = Citation(label: "[S2]", sourceID: sourceID, url: source.url)
        try await repository.saveCitation(citation)
        try await repository.saveCitation(bare)
        let citations = try await repository.fetchCitations(sourceId: sourceID).sorted { $0.label < $1.label }
        #expect(citations.map(\.id) == [citation.id, bare.id])
        #expect(citations[0].passageID == passage.passageID && citations[0].title == "T" && citations[0].snippet == "passage" && citations[0].url == source.url)
        #expect(citations[1].passageID == nil && citations[1].title == nil && citations[1].snippet == nil)
        #expect(try await repository.fetchCitations(sourceId: UUID()).isEmpty)
    }

    @Test("Cache repository honours TTL, overwrites entries and evicts expired rows")
    func cacheRepository() async throws {
        let database = try SearchDatabase(inMemory: true)
        let repository: any WebPageCacheRepository = GRDBCacheRepository(database: database)
        let url = URL(string: "https://example.com/cached")!, stale = URL(string: "https://example.com/stale")!
        #expect(try await repository.getCachedDocument(url: url) == nil)
        try await repository.setCachedDocument(WebDocument(url: url, title: "v1", text: "one", markdown: "# one", metadata: ["k": "v"]), ttl: 60)
        try await repository.setCachedDocument(WebDocument(url: url, title: "v2", text: "two"), ttl: 60)
        try await repository.setCachedDocument(WebDocument(url: stale, title: "old", text: "old"), ttl: -1)
        let hit = try #require(try await repository.getCachedDocument(url: url))
        #expect(hit.title == "v2" && hit.text == "two" && hit.markdown.isEmpty && hit.metadata.isEmpty && hit.url == url)
        #expect(try await repository.getCachedDocument(url: stale) == nil)
        #expect(try await database.read { db in try CacheEntryRecord.fetchCount(db) } == 2)
        try await repository.evictExpired()
        #expect(try await database.read { db in try CacheEntryRecord.fetchAll(db).map(\.url) } == [url.absoluteString])
    }
}

@Suite("Verification: context quality, chunking and extraction models")
struct VerificationContextTests {
    @Test("ContextQualityOptions defaults, clamps and Codable; stats defaults")
    func qualityOptions() throws {
        let defaults = ContextQualityOptions()
        #expect(defaults.maxCharacters == 12_000 && defaults.charsPerToken == 4 && defaults.maxCharsPerSource == 4_000)
        #expect(defaults.relevanceThreshold == 0.7 && defaults.maxPassagesPerSource == 3 && !defaults.useSemanticRerank && defaults.includeDirectAnswer)
        let clamped = ContextQualityOptions(relevanceThreshold: 7, maxPassagesPerSource: -2)
        #expect(clamped.relevanceThreshold == 1 && clamped.maxPassagesPerSource == 1)
        #expect(ContextQualityOptions(relevanceThreshold: -1).relevanceThreshold == 0)
        let custom = ContextQualityOptions(maxCharacters: 10, charsPerToken: 2, maxCharsPerSource: 5, relevanceThreshold: 0.1,
                                           maxPassagesPerSource: 2, useSemanticRerank: true, includeDirectAnswer: false)
        #expect(try roundTrip(custom) == custom && custom != defaults)
        #expect(ContextQualityStats() == ContextQualityStats(sourcesUsed: 0, passagesKept: 0, passagesDropped: 0, rawCharacters: 0,
                                                             packedCharacters: 0, estimatedTokens: 0, signalToTokenRatio: 0, usedSemanticRerank: false))
        var stats = ContextQualityStats(sourcesUsed: 1, estimatedTokens: 9)
        stats.passagesKept = 4
        #expect(try roundTrip(stats) == stats && stats.passagesKept == 4 && stats.estimatedTokens == 9)
    }

    @Test("AIContextPacker reports exact statistics for kept, truncated and dropped passages")
    func packerStats() {
        func source(_ name: String, _ passages: [(String, Double)]) -> Source {
            let id = UUID()
            return Source(id: id, url: URL(string: "https://example.com/\(name)")!, title: name,
                          passages: passages.map { SourcePassage(sourceID: id, text: $0.0, score: $0.1) })
        }
        let a = source("a", [(String(repeating: "a", count: 30), 0.9), (String(repeating: "b", count: 30), 0.8), ("low", 0.1)])
        let b = source("b", [(String(repeating: "c", count: 10), 0.95)])
        let c = source("c", [("irrelevant", 0.2)])
        let packer = AIContextPacker(options: ContextQualityOptions(maxCharacters: 1_000, charsPerToken: 3, maxCharsPerSource: 40,
                                                                    relevanceThreshold: 0.5, maxPassagesPerSource: 5, useSemanticRerank: true))
        #expect(packer.options.maxCharsPerSource == 40)
        let (packed, stats) = packer.pack(sources: [a, b, c])
        #expect(packed.map(\.title) == ["b", "a"])
        #expect(packed[1].passages.map(\.text.count) == [30, 10])
        #expect(stats == ContextQualityStats(sourcesUsed: 2, passagesKept: 3, passagesDropped: 2, rawCharacters: 83, packedCharacters: 50,
                                             estimatedTokens: 17, signalToTokenRatio: 50.0 / 83.0, usedSemanticRerank: true))
        let tight = AIContextPacker(options: ContextQualityOptions(maxCharacters: 5, relevanceThreshold: 0.5)).pack(sources: [a, b])
        #expect(tight.sources.map(\.title) == ["b"] && tight.stats.sourcesUsed == 1)
        let none = AIContextPacker().pack(sources: [])
        #expect(none.sources.isEmpty && none.stats == ContextQualityStats())
        #expect(AIContextPacker().directAnswer(from: []) == nil)
        #expect(packer.directAnswer(from: [source("d", [("First sentence. Second sentence.", 0.9)])], maxSentences: 0) == "First sentence. [S1]")
    }

    @Test("CitationGraph.resolveCitations separates verified citations from hallucinated references")
    func resolveCitations() {
        let id = UUID()
        let source = Source(id: id, url: URL(string: "https://example.com/a")!, title: "A",
                            passages: [SourcePassage(sourceID: id, text: "first"), SourcePassage(sourceID: id, text: "second")],
                            publishedAt: Date(timeIntervalSince1970: 7), authority: 0.4)
        let graph = CitationGraph(sources: [source])
        let outcome = graph.resolveCitations(in: "Claim [S1/P2], repeat [SOURCE:S1/P2], legacy [1], bogus [S9] and [S1/P7].")
        #expect(outcome.citations.map(\.label) == ["[S1/P2]", "[S1]"])
        #expect(outcome.citations[0].snippet == "second" && outcome.citations[1].snippet == "first")
        #expect(outcome.citations.allSatisfy { $0.sourceID == id && $0.authority == 0.4 && $0.publishedAt == Date(timeIntervalSince1970: 7) })
        #expect(outcome.unverified.map(\.rawToken) == ["[S9]", "[S1/P7]"])
        #expect(outcome.unverified == [CitationGraph.CitationReference(rawToken: "[S9]", sourceIndex: 9),
                                       CitationGraph.CitationReference(rawToken: "[S1/P7]", sourceIndex: 1, passageIndex: 7)])
        let nothing = CitationGraph().resolveCitations(in: "no citations here")
        #expect(nothing.citations.isEmpty && nothing.unverified.isEmpty)
    }

    @Test("PassageChunker clamps configuration, tracks headings and splits long passages")
    func passageChunker() {
        let clamped = PassageChunker(maxCharsPerPassage: 5, minCharsPerPassage: -4, relevanceThreshold: 9)
        #expect(clamped.maxCharsPerPassage == 200 && clamped.minCharsPerPassage == 0 && clamped.relevanceThreshold == 1)
        let defaults = PassageChunker()
        #expect(defaults.maxCharsPerPassage == 1200 && defaults.minCharsPerPassage == 120 && defaults.relevanceThreshold == 0.7)
        #expect(ScoredPassage(text: "t") == ScoredPassage(text: "t", heading: nil, score: 0))

        let chunker = PassageChunker(maxCharsPerPassage: 200, minCharsPerPassage: 0, relevanceThreshold: 0.5)
        let text = "# Actors\nSwift actors isolate mutable state.\n\n## Cooking\nPasta needs salted water.\n"
        let chunks = chunker.chunk(text, query: "swift actors")
        #expect(chunks == [ScoredPassage(text: "Swift actors isolate mutable state.", heading: "Actors", score: 1)])
        #expect(chunker.chunk(text, query: "zebra").count == 1, "falls back to the single best passage")
        #expect(chunker.chunk("   \n\n ", query: "q").isEmpty)
        #expect(chunker.score("anything", query: "the of") == 0.5)
        let long = Array(repeating: "Sentence about swift actors.", count: 30).joined(separator: " ")
        let pieces = chunker.chunk(long, query: "swift actors")
        #expect(pieces.count > 1 && pieces.allSatisfy { $0.text.count <= 200 && $0.text.hasSuffix(".") })
        #expect(pieces.map(\.text).joined(separator: " ") == long)
    }

    @Test("PassageChunker terminates when maxCharsPerPassage is forced non-positive after construction")
    func passageChunkerDegenerateLimit() {
        var chunker = PassageChunker(relevanceThreshold: 0)
        let text = String(repeating: "word ", count: 40)
        for limit in [0, -10] {
            chunker.maxCharsPerPassage = limit
            let chunks = chunker.chunk(text, query: "word")
            #expect(!chunks.isEmpty && chunks.allSatisfy { !$0.text.isEmpty })
            #expect(chunks.map(\.text).joined().filter { $0 == "w" }.count == 40)
        }
    }

    @Test("SearchRankingOptions defaults and Codable")
    func rankingOptions() throws {
        let defaults = SearchRankingOptions()
        #expect(defaults.preferRecent && defaults.maxAge == nil && defaults.freshnessHalfLife == 2_592_000)
        #expect(defaults.allowHosts.isEmpty && defaults.blockHosts.isEmpty && defaults.maxResults == 10 && defaults.embedding == nil)
        let custom = SearchRankingOptions(preferRecent: false, maxAge: 60, freshnessHalfLife: 10, allowHosts: ["a.example"], blockHosts: ["b.example"], maxResults: 2)
        #expect(try roundTrip(custom) == custom && custom != defaults)
        let ranked = ResultReranker().rank(
            [verificationResult("1", host: "a.example"), verificationResult("2", host: "b.example"), verificationResult("3", host: "a.example"), verificationResult("4", host: "a.example")],
            for: "title", options: custom)
        #expect(ranked.count == 2 && ranked.allSatisfy { $0.url.host == "a.example" })
    }

    @Test("Article models cap headings and expose extraction metadata")
    func articleModels() throws {
        let headings = (0..<40).map { "H\($0)" }
        let url = URL(string: "https://example.com/a")!
        let clean = CleanArticle(url: url, title: "T", author: "A", publishedAt: Date(timeIntervalSince1970: 1), text: "body", headings: headings, method: .escalatedRender)
        #expect(clean.headings.count == 32 && clean.headings.last == "H31" && clean.method == .escalatedRender && clean.author == "A")
        #expect(try roundTrip(clean) == clean)
        #expect(CleanArticle.minimumBodyCharacters == 400)
        #expect(ArticleExtractionMethod.staticFetch.rawValue == "staticFetch" && ArticleExtractionMethod.escalatedRender.rawValue == "escalatedRender")
        #expect(CleanArticle(url: url, title: "T", text: "b", method: .staticFetch).headings.isEmpty)

        let extracted = ExtractedArticle(title: "T", author: "A", publishedAt: Date(timeIntervalSince1970: 2), headings: headings, text: "body", markdown: "# body", metadata: ["k": "v"])
        #expect(extracted.headings.count == 32 && extracted.title == "T" && extracted.author == "A" && extracted.text == "body")
        #expect(extracted.markdown == "# body" && extracted.metadata == ["k": "v"] && extracted.publishedAt == Date(timeIntervalSince1970: 2))
        #expect(try roundTrip(extracted) == extracted)
        let bare = ExtractedArticle(title: "T", text: "b", markdown: "b")
        #expect(bare.author == nil && bare.publishedAt == nil && bare.headings.isEmpty && bare.metadata.isEmpty)

        let extractor: any ArticleExtractor = HeuristicArticleExtractor()
        #expect(extractor.extractArticle(from: "", url: url) == nil)
        #expect(extractor.extractArticle(from: "<html><head><title>Only head</title></head><body><script>x()</script></body></html>", url: url) == nil)
        let html = """
        <html><head><title>Heuristic</title><meta name="author" content="Ada"><meta property="article:published_time" content="2026-01-02T03:04:05Z"></head>
        <body><h1>Main heading</h1><p>Short but real content &amp; entities.</p></body></html>
        """
        let article = try #require(extractor.extractArticle(from: html, url: url))
        #expect(article.title == "Heuristic" && article.author == "Ada" && article.method == .staticFetch && article.url == url)
        #expect(article.text == "Main heading Short but real content & entities." && article.headings == ["Main heading"])
        #expect(article.publishedAt == ISO8601DateFormatter().date(from: "2026-01-02T03:04:05Z"))
        let swiftSoup = try #require(SwiftSoupArticleExtractor().extract(html: html, url: url))
        #expect(swiftSoup.title == "Heuristic" && swiftSoup.text.contains("Short but real content"))
        #expect(swiftSoup.markdown.contains("# Main heading"))
    }

    @Test("DiscoverySource cases are distinct, Codable, and allSocialMedia covers every platform")
    func discoverySource() throws {
        let sources: [DiscoverySource] = [.duckDuckGo, .wikipedia, .localWorkspace(directoryPath: "/a"), .socialMedia(platforms: [.reddit])]
        #expect(Set(sources).count == 4)
        #expect(try roundTrip(sources) == sources)
        #expect(DiscoverySource.allSocialMedia == .socialMedia(platforms: SocialPlatform.allCases))
        #expect(DiscoverySource.localWorkspace(directoryPath: "/a") != .localWorkspace(directoryPath: "/b"))
        #expect(SocialPlatform.allCases.count == 10)
    }

    @Test("Search snippets never exceed maxSnippetCharacters")
    func snippetBound() async throws {
        let directory = try verificationTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let body = String(repeating: "Capybaras are large semiaquatic rodents native to South America. ", count: 12)
        try body.write(to: directory.appendingPathComponent("capybara.md"), atomically: true, encoding: .utf8)
        let engine = ArchonSearch(localWorkspaceRoots: [directory])
        let source = DiscoverySource.localWorkspace(directoryPath: directory.path)
        let bounded = try await engine.search(query: "capybaras", source: source, maxSnippetCharacters: 40, maxHighlights: 1)
        #expect(bounded.count == 1)
        #expect(bounded[0].snippet.count <= 40 && bounded[0].snippet.hasPrefix("Capybaras are large"))
        let unbounded = try await engine.search(query: "capybaras", source: source)
        #expect(unbounded.first?.snippet.count ?? 0 <= 300)
        #expect(try await engine.search(query: "capybaras", source: source, maxSnippetCharacters: 0).first?.snippet.isEmpty == true)
        await #expect(throws: SearchError.extractionFailed(reason: "The local workspace path is not within a host-authorized workspace root.")) {
            _ = try await ArchonSearch().search(query: "capybaras", source: source)
        }
        let social = try await ArchonNetworkSecurity.withZeroCloud {
            try await engine.searchSocialMedia(query: "capybaras", platforms: [.reddit, .github], maxResults: 3)
        }
        #expect(social.isEmpty, "blocked platform lookups degrade to no results instead of leaking a request")
    }
}
