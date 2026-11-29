import ArchonCore
import Foundation
import SwiftData
import Testing
@testable import ArchonSearch

// Closes the gaps found by mapping the symbol-graph inventory against the suite.
// HTTP is served by `VerificationURLProtocol` (external I/O stand-in).

private func roundTrip<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

@Suite("Verification: inventory gap coverage")
struct VerificationGapCoverageTests {
    @Test("Nested settings structs expose documented defaults, store overrides and round-trip")
    func settingsStructs() throws {
        typealias Config = ArchonSearchConfiguration
        let engine = Config.SearchEngineSettings()
        #expect(engine.searxngURL == nil && engine.enabledEngines.isEmpty && engine.categories == ["general"])
        #expect(engine.language == "auto" && engine.safeSearch == 1)
        let customEngine = Config.SearchEngineSettings(searxngURL: URL(string: "http://localhost:8888"), enabledEngines: ["brave"],
                                                       categories: ["it"], language: "th", safeSearch: 2)
        #expect(customEngine.searxngURL?.port == 8888 && customEngine.enabledEngines == ["brave"] && customEngine.categories == ["it"])
        #expect(customEngine.language == "th" && customEngine.safeSearch == 2)
        #expect(try roundTrip(customEngine) == customEngine && customEngine != engine)

        let crawler = Config.CrawlerSettings()
        #expect(crawler.crawl4aiURL == nil && crawler.maxDepth == 1 && crawler.maxConcurrentFetches == 5)
        #expect(crawler.userAgent == nil && crawler.respectRobotsTxt && !crawler.renderJavaScript)
        let customCrawler = Config.CrawlerSettings(crawl4aiURL: URL(string: "http://localhost:11235"), maxDepth: 3, maxConcurrentFetches: 2,
                                                   userAgent: "Bot/1", respectRobotsTxt: false, renderJavaScript: true)
        #expect(customCrawler.crawl4aiURL?.port == 11235 && customCrawler.maxDepth == 3 && customCrawler.maxConcurrentFetches == 2)
        #expect(customCrawler.userAgent == "Bot/1" && !customCrawler.respectRobotsTxt && customCrawler.renderJavaScript)
        #expect(try roundTrip(customCrawler) == customCrawler && customCrawler != crawler)

        let timeouts = Config.TimeoutSettings()
        #expect(timeouts.searchTimeout == 10 && timeouts.fetchTimeout == 15 && timeouts.totalLatencyBudget == nil)
        let customTimeouts = Config.TimeoutSettings(searchTimeout: 1, fetchTimeout: 2, totalLatencyBudget: 3)
        #expect(customTimeouts.searchTimeout == 1 && customTimeouts.fetchTimeout == 2 && customTimeouts.totalLatencyBudget == 3)
        #expect(try roundTrip(customTimeouts) == customTimeouts && customTimeouts != timeouts)

        let limits = Config.LimitSettings()
        #expect(limits.maxResults == 10 && limits.maxPagesToScrape == 3 && limits.maxSnippetCharacters == 300 && limits.maxHighlights == 3)
        let customLimits = Config.LimitSettings(maxResults: 1, maxPagesToScrape: 2, maxSnippetCharacters: 30, maxHighlights: 4)
        #expect(customLimits.maxResults == 1 && customLimits.maxPagesToScrape == 2 && customLimits.maxSnippetCharacters == 30 && customLimits.maxHighlights == 4)
        #expect(try roundTrip(customLimits) == customLimits && customLimits != limits)
    }

    @Test("SearchHostAuthority tiers, weights and host classification")
    func hostAuthority() throws {
        typealias Tier = SearchHostAuthority.Tier
        #expect([Tier.official, .trusted, .standard, .unverified].map(\.rawValue) == ["official", "trusted", "standard", "unverified"])
        #expect([Tier.official, .trusted, .standard, .unverified].map(SearchHostAuthority.weight(for:)) == [1.0, 0.8, 0.5, 0.25])
        #expect(try roundTrip([Tier.official, .unverified]) == [.official, .unverified])
        #expect(SearchHostAuthority.tier(forHost: "WWW.Swift.org ") == .official)
        #expect(SearchHostAuthority.tier(forHost: "github.com") == .trusted && SearchHostAuthority.tier(forHost: "mit.edu") == .trusted)
        #expect(SearchHostAuthority.tier(forHost: "blog.example.com") == .standard)
        #expect(SearchHostAuthority.tier(forHost: "best-essaymill.example") == .unverified)
        #expect(SearchHostAuthority.tier(forHost: nil) == .unverified && SearchHostAuthority.tier(forHost: "  ") == .unverified)
        #expect(SearchHostAuthority.score(host: "swift.org") == 1.0 && SearchHostAuthority.score(host: nil) == 0.25)
        #expect(SearchHostAuthority.score(url: URL(string: "https://github.com/apple/swift")!) == 0.8)
    }

    @Test("EmbeddingRerankOptions stores values, clamps weight and character budget")
    func embeddingOptions() throws {
        let defaults = EmbeddingRerankOptions()
        #expect(!defaults.enabled && defaults.weight == 0.4 && defaults.language == "en" && defaults.maxCharsPerResult == 500)
        let custom = EmbeddingRerankOptions(enabled: true, weight: 7, language: "th-TH", maxCharsPerResult: 99_999)
        #expect(custom.enabled && custom.weight == 7 && custom.language == "th-TH" && custom.maxCharsPerResult == 99_999)
        #expect(custom.clampedWeight == 1 && custom.clampedMaxChars == 2000)
        let hostile = EmbeddingRerankOptions(weight: .nan, maxCharsPerResult: -5)
        #expect(hostile.clampedWeight == 0 && hostile.clampedMaxChars == 1)
        #expect(EmbeddingRerankOptions(weight: -1).clampedWeight == 0 && EmbeddingRerankOptions(weight: .infinity).clampedWeight == 0)
        #expect(try roundTrip(custom) == custom && custom != defaults)
    }

    private struct LengthSimilarity: SemanticSimilarity {
        // Deterministic external scorer: prefers the text mentioning "zebra".
        func similarity(between query: String, and text: String) -> Double? { text.contains("zebra") ? 1 : 0 }
    }

    @Test("rankWithSimilarity reports semantic use and lets the scorer reorder keyword ties")
    func rankWithSimilarity() {
        let results = [verificationResult("a", title: "Swift guide", snippet: "plain"), verificationResult("b", title: "Swift guide", snippet: "zebra")]
        let ranker = ResultReranker()
        let semantic = ranker.rankWithSimilarity(results, for: "swift guide", similarity: LengthSimilarity(), semanticWeight: 1)
        #expect(semantic.usedSemanticRerank && semantic.results.map(\.url.lastPathComponent) == ["b", "a"])
        let keyword = ranker.rankWithSimilarity(results, for: "swift guide", similarity: nil)
        #expect(!keyword.usedSemanticRerank && keyword.results.map(\.url) == ranker.rank(results, for: "swift guide").map(\.url))
        let zeroWeight = ranker.rankWithSimilarity(results, for: "swift guide", similarity: LengthSimilarity(), semanticWeight: 0)
        #expect(zeroWeight.results.map(\.url) == keyword.results.map(\.url))
        #expect(ranker.rankWithSimilarity([], for: "q", similarity: LengthSimilarity()).results.isEmpty)
    }

    @Test("AnswerQualityEval stores configuration, clamps maxFixtures and scores fixtures")
    func answerQuality() throws {
        let builder = ContextBuilder(maxTokens: 50, charsPerToken: 0.2)
        #expect(builder.maxTokens == 50 && builder.charsPerToken == 1)
        #expect(ContextBuilder().maxTokens == 4000 && ContextBuilder().charsPerToken == 4)
        #expect(ContextBuilder(maxCharacters: 40).maxTokens == 100 && ContextBuilder(maxCharacters: 4_000).maxTokens == 1000)
        let eval = AnswerQualityEval(builder: builder, maxFixtures: 0)
        #expect(eval.maxFixtures == 1 && eval.builder.maxTokens == 50)
        #expect(AnswerQualityEval(maxFixtures: 9_999).maxFixtures == 200 && AnswerQualityEval().maxFixtures == 200)
        #expect(throws: SearchError.noResultsFound) { _ = try AnswerQualityEval().score(fixtures: []) }

        let fixture = AnswerQualityFixture(query: "swift actors", results: [verificationResult("a", title: "Swift actors", snippet: "Actors isolate state.")],
                                           answer: "Actors isolate state [S1].", expectedCited: ["https://example.com/a"])
        #expect(fixture.query == "swift actors" && fixture.results.count == 1 && fixture.expectedCited == ["https://example.com/a"] && !fixture.mustAbstain)
        #expect(try roundTrip(fixture) == fixture)
        let abstain = AnswerQualityFixture(query: "q", results: [], answer: "I cannot answer.", mustAbstain: true)
        #expect(abstain.mustAbstain && abstain.expectedCited.isEmpty)
        let scored = try eval.score(fixtures: [fixture, abstain])
        #expect(scored.perFixture.count == 1, "maxFixtures truncates deterministically to the first fixture")
        #expect(scored.aggregate == scored.perFixture[0])
        #expect(try eval.score(fixtures: [fixture, abstain]).perFixture == scored.perFixture, "scoring is deterministic")
        let manual = AnswerQualityScore(citationPrecision: 1, citationRecall: 0.5, hallucinationCount: 2, groundedness: 0.75,
                                        abstainedCorrectly: true, injectionNeutralized: false, deterministic: true)
        #expect(manual.citationPrecision == 1 && manual.citationRecall == 0.5 && manual.hallucinationCount == 2 && manual.groundedness == 0.75)
        #expect(manual.abstainedCorrectly && !manual.injectionNeutralized && manual.deterministic)
    }

    @Test("RobotsParser.rules fetches, parses and caches robots.txt; failures fail closed")
    func robotsRules() async {
        let host = "robots-rules.verification.example"
        VerificationURLProtocol.register(host: host) { _ in
            (200, ["Content-Type": "text/plain"], Data("User-agent: *\nDisallow: /private\nCrawl-delay: 2\n".utf8))
        }
        let parser = RobotsParser(session: VerificationURLProtocol.session())
        let page = URL(string: "https://\(host)/private/page")!
        let rules = await parser.rules(for: page)
        #expect(rules.disallowPaths == ["/private"] && rules.crawlDelay == 2)
        #expect(await parser.crawlDelay(for: page) == 2)
        #expect(await !parser.canCrawl(page))
        #expect(await parser.canCrawl(URL(string: "https://\(host)/public")!))
        let requests = VerificationURLProtocol.requests(host: host)
        #expect(requests.count == 1 && requests.first?.url?.path == "/robots.txt", "rules are cached per host")

        let missing = "robots-missing.verification.example", broken = "robots-broken.verification.example"
        VerificationURLProtocol.register(host: missing) { _ in (404, [:], Data()) }
        VerificationURLProtocol.register(host: broken) { _ in (503, [:], Data()) }
        #expect(await parser.rules(for: URL(string: "https://\(missing)/x")!).disallowPaths.isEmpty)
        #expect(await parser.canCrawl(URL(string: "https://\(missing)/x")!), "404 means no restrictions")
        #expect(await parser.rules(for: URL(string: "https://\(broken)/x")!).disallowPaths.isEmpty)
        #expect(await !parser.canCrawl(URL(string: "https://\(broken)/x")!), "unavailable robots.txt fails closed")
        #expect(await parser.rules(for: URL(string: "ftp://\(host)/x")!).disallowPaths.isEmpty)
        #expect(await !parser.canCrawl(URL(string: "https://127.0.0.1/x")!))
        let zeroHost = "robots-zero.verification.example"
        VerificationURLProtocol.register(host: zeroHost) { _ in (200, [:], Data("User-agent: *\nDisallow: /\n".utf8)) }
        await ArchonNetworkSecurity.withZeroCloud {
            #expect(await parser.rules(for: URL(string: "https://\(zeroHost)/x")!).disallowPaths.isEmpty)
        }
        #expect(VerificationURLProtocol.requests(host: zeroHost).isEmpty)
    }

    @Test("FoundationEmbedding.vector yields a comparable vector or the documented NSError")
    func foundationEmbeddingVector() async {
        let embedding = FoundationEmbedding()
        do {
            let first = try await embedding.vector(for: "swift concurrency actors")
            let again = try await embedding.vector(for: "swift concurrency actors")
            #expect(!first.isEmpty && first == again)
            #expect(abs(embedding.similarity(first, again) - 1) < 1e-9)
        } catch let error as NSError {
            // Platform limitation: the sentence-embedding asset may be absent (simulator/CI).
            #expect(error.domain == "FoundationEmbedding" && [1, 2].contains(error.code))
        }
    }

    @Test("Value models expose the remaining stored properties")
    func remainingProperties() async throws {
        let contents = ContentsResult(url: URL(string: "https://example.com/c")!, title: "T", markdown: "# T", html: "<h1>T</h1>", highlights: ["h"])
        #expect(contents.html == "<h1>T</h1>" && contents.markdown == "# T" && contents.highlights == ["h"])
        #expect(try roundTrip(contents) == contents)
        let comment = ReachComment(author: "ann", text: "hello")
        #expect(comment.text == "hello" && comment.author == "ann")
        let cachedAt = Date(timeIntervalSince1970: 5)
        let cache = CacheEntryRecord(url: "u", title: "T", text: "x", cachedAt: cachedAt, expiresAt: Date(timeIntervalSince1970: 9))
        #expect(cache.cachedAt == cachedAt)
        let document = LocalSearchDocument(url: URL(string: "https://example.com/d")!, title: "Doc", content: "body text")
        #expect(document.content == "body text" && document.title == "Doc")
        #expect(ScoredPassage(text: "t", heading: "H", score: 0.5).heading == "H")
        let reference = CitationGraph.CitationReference(rawToken: "[S1/P2]", sourceIndex: 1, passageIndex: 2)
        #expect(reference.passageIndex == 2 && reference.sourceIndex == 1 && reference.rawToken == "[S1/P2]")
        #expect(CitationGraph.CitationReference(rawToken: "[S1]", sourceIndex: 1).passageIndex == nil)
        let request = SearXNGRequest(query: "q", categories: ["it"], engines: ["brave"], timeRange: "day", safeSearch: 2)
        #expect(request.categories == ["it"] && request.engines == ["brave"] && request.timeRange == "day" && request.safeSearch == 2)
        let report = ResearchReport(query: "q", summary: "sum", sections: [], sources: [], citations: [])
        #expect(report.summary == "sum" && report.query == "q")
        let source = Source(url: URL(string: "https://example.com/s")!, title: "S")
        let encoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(source)) as? [String: Any])
        #expect(encoded["title"] as? String == "S" && encoded["url"] as? String == "https://example.com/s")
        let primary = VerificationStubEngine(), fallback = VerificationStubEngine()
        let composite = CompositeSearchEngine(primary: primary, fallback: fallback)
        #expect(await composite.fallback as? VerificationStubEngine === fallback)
        func provider(_ p: some SearchProvider) -> any SearchProvider { p }
        #expect(provider(ArchonSearchProvider()) is ArchonSearchProvider)
    }

    @Test("FrontierQueueActor exposes the injected container and SwiftData schema metadata")
    func swiftDataSurface() throws {
        let container = try ModelContainer(for: Schema([CrawlNode.self, ScrapedPage.self]),
                                           configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let queue = FrontierQueueActor(modelContainer: container)
        #expect(queue.modelContainer === container)
        #expect(queue.modelExecutor.modelContext.container === container)
        #expect(Set(container.schema.entities.map(\.name)) == ["CrawlNode", "ScrapedPage"])
        #expect(CrawlNode.schemaMetadata.count >= 12 && ScrapedPage.schemaMetadata.count >= 6)
    }
}
