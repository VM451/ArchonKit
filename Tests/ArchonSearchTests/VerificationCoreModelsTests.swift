import Foundation
import Testing
@testable import ArchonSearch

private struct VerificationFact: ArchonGenerable, Equatable {
    var name: String
    var value: Int
}

private func roundTrip<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

private let verificationURL = URL(string: "https://example.com/a")!

@Suite("Verification: configuration and settings")
struct VerificationConfigurationTests {
    @Test("Default configuration is native-only with documented defaults")
    func defaultConfiguration() {
        let config = ArchonSearchConfiguration()
        #expect(config.routingMode == .nativeOnly)
        #expect(config.searchEngine.searxngURL == nil)
        #expect(config.searchEngine.enabledEngines.isEmpty)
        #expect(config.searchEngine.categories == ["general"])
        #expect(config.searchEngine.language == "auto")
        #expect(config.searchEngine.safeSearch == 1)
        #expect(config.crawler.crawl4aiURL == nil)
        #expect(config.crawler.maxDepth == 1)
        #expect(config.crawler.maxConcurrentFetches == 5)
        #expect(config.crawler.userAgent == nil)
        #expect(config.crawler.respectRobotsTxt)
        #expect(!config.crawler.renderJavaScript)
        #expect(config.timeouts.searchTimeout == 10.0)
        #expect(config.timeouts.fetchTimeout == 15.0)
        #expect(config.timeouts.totalLatencyBudget == nil)
        #expect(config.limits.maxResults == 10)
        #expect(config.limits.maxPagesToScrape == 3)
        #expect(config.limits.maxSnippetCharacters == 300)
        #expect(config.limits.maxHighlights == 3)
    }

    @Test("onDevice factory never configures remote backends")
    func onDeviceFactory() {
        let config = ArchonSearchConfiguration.onDevice()
        #expect(config.routingMode == .nativeOnly)
        #expect(config.searchEngine.searxngURL == nil)
        #expect(config.crawler.crawl4aiURL == nil)
        #expect(config.timeouts.searchTimeout == 8.0)
        #expect(config.timeouts.fetchTimeout == 12.0)
        #expect(config.limits.maxResults == 10)
        #expect(config.limits.maxPagesToScrape == 5)
    }

    @Test("localFirst and dockerCompanion honour custom and nil endpoints")
    func companionFactories() {
        let searx = URL(string: "http://127.0.0.1:9000")
        let crawl = URL(string: "http://127.0.0.1:9001")
        let local = ArchonSearchConfiguration.localFirst(searxngURL: searx, crawl4aiURL: crawl)
        #expect(local.searchEngine.searxngURL == searx)
        #expect(local.crawler.crawl4aiURL == crawl)
        #expect(local.routingMode == .preferCrawler)
        #expect(ArchonSearchConfiguration.dockerCompanion(searxngURL: searx, crawl4aiURL: crawl) == local)
        #expect(ArchonSearchConfiguration.dockerCompanion() == ArchonSearchConfiguration.localFirst())
        let none = ArchonSearchConfiguration.localFirst(searxngURL: nil, crawl4aiURL: nil)
        #expect(none.searchEngine.searxngURL == nil)
        #expect(none.crawler.crawl4aiURL == nil)
    }

    @Test("RoutingMode exposes exactly five stable raw values")
    func routingModeCases() {
        #expect(ArchonSearchConfiguration.RoutingMode.allCases.map(\.rawValue)
            == ["automatic", "preferCrawler", "preferNative", "nativeOnly", "crawlerOnly"])
        #expect(ArchonSearchConfiguration.RoutingMode(rawValue: "automatic") == .automatic)
        #expect(ArchonSearchConfiguration.RoutingMode(rawValue: "preferNative") == .preferNative)
        #expect(ArchonSearchConfiguration.RoutingMode(rawValue: "crawlerOnly") == .crawlerOnly)
        #expect(ArchonSearchConfiguration.RoutingMode(rawValue: "bogus") == nil)
    }

    @Test("Configuration round-trips through Codable with every option customised")
    func configurationCodable() throws {
        let config = ArchonSearchConfiguration(
            routingMode: .crawlerOnly,
            searchEngine: .init(
                searxngURL: URL(string: "http://searx.local"),
                enabledEngines: ["duckduckgo", "wikipedia"],
                categories: ["news", "it"],
                language: "th",
                safeSearch: 2
            ),
            crawler: .init(
                crawl4aiURL: URL(string: "http://crawl.local"),
                maxDepth: 4,
                maxConcurrentFetches: 9,
                userAgent: "VerifierBot/1.0",
                respectRobotsTxt: false,
                renderJavaScript: true
            ),
            timeouts: .init(searchTimeout: 1.5, fetchTimeout: 2.5, totalLatencyBudget: 7),
            limits: .init(maxResults: 2, maxPagesToScrape: 1, maxSnippetCharacters: 50, maxHighlights: 0)
        )
        let decoded = try roundTrip(config)
        #expect(decoded == config)
        #expect(decoded.searchEngine.enabledEngines == ["duckduckgo", "wikipedia"])
        #expect(decoded.searchEngine.categories == ["news", "it"])
        #expect(decoded.searchEngine.safeSearch == 2)
        #expect(decoded.crawler.maxDepth == 4)
        #expect(decoded.crawler.maxConcurrentFetches == 9)
        #expect(decoded.crawler.userAgent == "VerifierBot/1.0")
        #expect(!decoded.crawler.respectRobotsTxt)
        #expect(decoded.crawler.renderJavaScript)
        #expect(decoded.timeouts.fetchTimeout == 2.5)
        #expect(decoded.timeouts.totalLatencyBudget == 7)
        #expect(decoded.limits.maxSnippetCharacters == 50)
        #expect(decoded.limits.maxHighlights == 0)
        #expect(decoded != ArchonSearchConfiguration())
    }

    @Test("Decoding a configuration with an unknown routing mode fails")
    func configurationRejectsUnknownRoutingMode() throws {
        var object = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ArchonSearchConfiguration())) as? [String: Any])
        object["routingMode"] = "teleport"
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ArchonSearchConfiguration.self, from: data)
        }
    }

    @Test("ReaderOptions defaults, mutation, Codable and Hashable")
    func readerOptions() throws {
        let defaults = ReaderOptions()
        #expect(defaults.mode == .automatic)
        #expect(defaults.timeout == nil)
        #expect(defaults.minBodyCharacters == 400)
        #expect(defaults.useChannelReach)
        var custom = ReaderOptions(mode: .preferNative, timeout: 3, minBodyCharacters: 10, useChannelReach: false)
        #expect(try roundTrip(custom) == custom)
        #expect(custom != defaults)
        custom.useChannelReach = true
        custom.mode = .automatic
        custom.timeout = nil
        custom.minBodyCharacters = 400
        #expect(custom == defaults)
        #expect(Set([custom, defaults]).count == 1)
    }

    @Test("ResearchOptions clamps every bounded option")
    func researchOptionsClamping() throws {
        let low = ResearchOptions(maxRounds: 0, queriesPerRound: -3, maxDocuments: 0, timeout: 0.1, tokenBudget: 1, minPassageScore: -1)
        #expect(low.maxRounds == 1)
        #expect(low.queriesPerRound == 1)
        #expect(low.maxDocuments == 1)
        #expect(low.timeout == 5.0)
        #expect(low.tokenBudget == 500)
        #expect(low.minPassageScore == -1)
        let high = ResearchOptions(maxRounds: 99, queriesPerRound: 99, maxDocuments: 999, timeout: 1e6, tokenBudget: 1_000_000, minPassageScore: 2)
        #expect(high.maxRounds == 10)
        #expect(high.queriesPerRound == 10)
        #expect(high.maxDocuments == 50)
        #expect(high.timeout == 1e6)
        #expect(high.tokenBudget == 1_000_000)
        let defaults = ResearchOptions()
        #expect(defaults.maxRounds == 3 && defaults.queriesPerRound == 4 && defaults.maxDocuments == 15)
        #expect(defaults.timeout == 60 && defaults.tokenBudget == 4000 && defaults.minPassageScore == 0.2)
        #expect(ResearchOptions.fast == ResearchOptions(maxRounds: 1, queriesPerRound: 2, maxDocuments: 5, timeout: 15))
        #expect(ResearchOptions.deep == ResearchOptions(maxRounds: 4, queriesPerRound: 5, maxDocuments: 25, timeout: 120))
        #expect(try roundTrip(high) == high)
    }
}

@Suite("Verification: SearchError and diagnostics")
struct VerificationSearchErrorTests {
    static let allErrors: [(SearchError, String)] = [
        (.offline, "Offline:"),
        (.timeout(reason: "r1"), "Timeout:"),
        (.networkPolicy(reason: "r2"), "NetworkPolicy:"),
        (.searxng(reason: "r3"), "SearXNG:"),
        (.crawl4ai(reason: "r4"), "Crawl4AI:"),
        (.extraction(reason: "r5"), "Extraction:"),
        (.invalidURL(urlString: "bad://u"), "InvalidURL:"),
        (.localOnlyRequiresLocalSource, "LocalOnlyRequiresLocalSource:"),
        (.localOnlyRequiresStaticLocalCrawl, "LocalOnlyRequiresStaticLocalCrawl:"),
        (.robotsDisallowed(urlString: "https://r.example"), "RobotsDisallowed:"),
        (.rateLimited(urlString: "https://l.example", retryAfter: 12), "RateLimited:"),
        (.extractionFailed(reason: "r6"), "ExtractionFailed:"),
        (.networkFailure(urlString: "https://n.example", statusCode: 503), "NetworkFailure:"),
        (.initializationFailed(reason: "r7"), "InitializationFailed:"),
        (.timeoutBudgetExceeded, "TimeoutBudgetExceeded:"),
        (.noResultsFound, "NoResultsFound:")
    ]

    @Test("Every SearchError case has a distinct prefixed description and round-trips")
    func everyCase() throws {
        #expect(Self.allErrors.count == 16)
        var seen = Set<String>()
        for (error, prefix) in Self.allErrors {
            #expect(error.description.hasPrefix(prefix), "\(error)")
            #expect(error.errorDescription == error.description)
            #expect(error.localizedDescription == error.description)
            #expect(seen.insert(error.description).inserted)
            #expect(try roundTrip(error) == error)
        }
    }

    @Test("Associated values are surfaced in descriptions and affect equality")
    func associatedValues() {
        #expect(SearchError.timeout(reason: "r1").description.hasSuffix("r1"))
        #expect(SearchError.invalidURL(urlString: "bad://u").description.contains("bad://u"))
        #expect(SearchError.networkFailure(urlString: "https://n.example", statusCode: 503).description
            == "NetworkFailure: HTTP 503 for URL: https://n.example")
        #expect(SearchError.rateLimited(urlString: "u", retryAfter: 12).description.contains("Retry-After: 12.0s"))
        #expect(SearchError.rateLimited(urlString: "u", retryAfter: nil).description.contains("Retry-After: 0.0s"))
        #expect(SearchError.timeout(reason: "a") != SearchError.timeout(reason: "b"))
        #expect(SearchError.extraction(reason: "a") != SearchError.extractionFailed(reason: "a"))
        #expect(SearchError.rateLimited(urlString: "u", retryAfter: 1) != SearchError.rateLimited(urlString: "u", retryAfter: nil))
    }

    @Test("SearchDiagnostics defaults, legacy decoding and mutation counters")
    func diagnostics() throws {
        let empty = try JSONDecoder().decode(SearchDiagnostics.self, from: Data("{}".utf8))
        #expect(empty == SearchDiagnostics())
        #expect(empty.extractionMethod == "native")
        #expect(!empty.usedSemanticRerank)
        var diag = SearchDiagnostics(
            searchDuration: 1.25, engineResults: ["ddg": 3], urlFetchCount: 2, cacheHits: 1,
            extractionMethod: "crawl4ai", characterEstimate: 400, tokenEstimate: 100,
            errors: ["e"], usedSemanticRerank: true)
        #expect(try roundTrip(diag) == diag)
        for _ in 0..<3 { diag.recordFetch() }
        diag.recordCacheHit()
        diag.recordError(SearchError.noResultsFound)
        #expect(diag.urlFetchCount == 5)
        #expect(diag.cacheHits == 2)
        #expect(diag.errors == ["e", SearchError.noResultsFound.description])
        #expect(diag.usedSemanticRerank)
        #expect(diag.searchDuration == 1.25 && diag.engineResults == ["ddg": 3])
        #expect(diag.characterEstimate == 400 && diag.tokenEstimate == 100)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SearchDiagnostics.self, from: Data(#"{"cacheHits":"many"}"#.utf8))
        }
    }

    @Test("ArchonSemanticCoreError is described and thrown when no handler is injected")
    func semanticCoreError() async {
        #expect(ArchonSemanticCoreError.structuredExtractionUnavailable.errorDescription
            == "Structured extraction requires an injected model/runtime adapter.")
        await #expect(throws: ArchonSemanticCoreError.structuredExtractionUnavailable) {
            _ = try await ArchonSemanticCore().extract(from: "text", query: "q", as: VerificationFact.self)
        }
    }
}

@Suite("Verification: value models")
struct VerificationValueModelTests {
    @Test("SearchResult initialisers agree and derived properties prefer canonical/modified values")
    func searchResult() throws {
        let id = UUID()
        let published = Date(timeIntervalSince1970: 1_000)
        let modified = Date(timeIntervalSince1970: 2_000)
        let canonical = URL(string: "https://en.wikipedia.org/wiki/Swift")!
        let a = SearchResult(id: id, title: "T", url: verificationURL, snippet: "S", publishedAt: published,
                             lastModified: modified, canonicalURL: canonical, score: 0.5, engine: "ddg", highlights: ["h"])
        let b = SearchResult(id: id, url: verificationURL, title: "T", snippet: "S", highlights: ["h"],
                             publishedAt: published, lastModified: modified, canonicalURL: canonical, score: 0.5, engine: "ddg")
        #expect(a == b)
        #expect(a.effectiveDate == modified)
        #expect(a.effectiveURL == canonical)
        #expect(a.canonicalURL == canonical)
        #expect(a.domain == "example.com")
        #expect(a.hostAuthority == SearchHostAuthority.score(url: canonical))
        #expect(try roundTrip(a) == a)
        let minimal = SearchResult(title: "T", url: verificationURL, snippet: "")
        #expect(minimal.effectiveDate == nil)
        #expect(minimal.effectiveURL == verificationURL)
        #expect(minimal.score == nil && minimal.engine == nil && minimal.highlights.isEmpty)
        #expect(minimal.id != SearchResult(title: "T", url: verificationURL, snippet: "").id)
        #expect(SearchResult(title: "T", url: verificationURL, snippet: "", publishedAt: published).effectiveDate == published)
        #expect(SearchResult(title: "f", url: URL(fileURLWithPath: "/tmp/x.md"), snippet: "").domain == nil)
    }

    @Test("Source derives authority/domain, decodes legacy payloads and round-trips")
    func source() throws {
        let retrieved = Date(timeIntervalSince1970: 5_000)
        let derived = Source(url: verificationURL, title: "T", retrievedAt: retrieved)
        #expect(derived.authority == SearchHostAuthority.score(url: verificationURL))
        #expect(derived.domain == "example.com")
        #expect(derived.effectiveDate == retrieved)
        #expect(derived.passages.isEmpty)
        let published = Date(timeIntervalSince1970: 1_000)
        let modified = Date(timeIntervalSince1970: 2_000)
        let explicit = Source(url: verificationURL, title: "T", retrievedAt: retrieved, publishedAt: published,
                              lastModified: modified, authority: 0.123, domain: "override.test")
        #expect(explicit.authority == 0.123)
        #expect(explicit.domain == "override.test")
        #expect(explicit.effectiveDate == modified)
        #expect(Source(url: verificationURL, title: "T", retrievedAt: retrieved, publishedAt: published).effectiveDate == published)
        #expect(try roundTrip(explicit) == explicit)

        let legacy = #"{"id":"\#(UUID().uuidString)","url":"https://example.com/a","title":"L","passages":[],"retrievedAt":0}"#
        let decoded = try JSONDecoder().decode(Source.self, from: Data(legacy.utf8))
        #expect(decoded.authority == SearchHostAuthority.score(url: verificationURL))
        #expect(decoded.domain == "example.com")
        #expect(decoded.publishedAt == nil && decoded.lastModified == nil)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Source.self, from: Data(#"{"url":"https://example.com"}"#.utf8))
        }
    }

    @Test("SourcePassage, WebDocument, ScrapedPageData and ContentsResult store and round-trip fields")
    func simpleModels() throws {
        let sourceID = UUID()
        let passage = SourcePassage(sourceID: sourceID, text: "p")
        #expect(passage.score == 0.0)
        #expect(passage.sourceID == sourceID)
        #expect(passage.id != passage.passageID)
        #expect(try roundTrip(passage) == passage)

        let date = Date(timeIntervalSince1970: 42)
        let doc = WebDocument(url: verificationURL, title: "T", text: "body", markdown: "# T", publishedAt: date, metadata: ["k": "v"])
        #expect(doc.publishedAt == date)
        #expect(doc.metadata == ["k": "v"])
        #expect(try roundTrip(doc) == doc)
        let bare = WebDocument(url: verificationURL, title: "T", text: "body")
        #expect(bare.markdown.isEmpty && bare.publishedAt == nil && bare.metadata.isEmpty)
        #expect(bare != doc)

        let page = try roundTrip(ScrapedPageData(url: verificationURL, text: "scraped"))
        #expect(page.url == verificationURL && page.text == "scraped")

        let contentsID = UUID()
        let contents = ContentsResult(id: contentsID, url: verificationURL, title: "T", markdown: "m", html: "<p>m</p>", highlights: ["m"])
        #expect(contents.id == contentsID)
        #expect(try roundTrip(contents) == contents)
        #expect(ContentsResult(url: verificationURL, title: "T", markdown: "m", html: "", highlights: []).id != contentsID)
    }

    @Test("Citation index parsing, legacy initialiser and optional metadata")
    func citation() throws {
        let date = Date(timeIntervalSince1970: 9)
        let rich = Citation(label: "[12]", url: verificationURL, title: "T", snippet: "s", publishedAt: date, authority: 0.9)
        #expect(rich.index == 12)
        #expect(rich.publishedAt == date)
        #expect(rich.authority == 0.9)
        #expect(rich.sourceURLString == "https://example.com/a")
        #expect(try roundTrip(rich) == rich)
        #expect(Citation(label: "S1", url: verificationURL).index == 0)
        #expect(Citation(label: "", url: verificationURL).index == 0)
        let legacy = Citation(index: 3, sourceURLString: "https://example.org/x", snippet: "snip")
        #expect(legacy.label == "[3]" && legacy.index == 3)
        #expect(legacy.url.absoluteString == "https://example.org/x")
        #expect(legacy.snippet == "snip")
        #expect(legacy.passageID == nil && legacy.title == nil && legacy.publishedAt == nil && legacy.authority == nil)
        #expect(Citation(index: 1, sourceURLString: "").url == URL(fileURLWithPath: "/"))
    }

    @Test("ResearchReport and Section defaults, identity and Codable")
    func researchReport() throws {
        let sectionID = UUID()
        let citation = Citation(label: "[1]", url: verificationURL)
        let section = ResearchReport.Section(id: sectionID, heading: "H", content: "C", citations: [citation])
        #expect(section.id == sectionID && section.heading == "H" && section.content == "C")
        #expect(ResearchReport.Section(heading: "H", content: "C").citations.isEmpty)
        let diag = SearchDiagnostics(urlFetchCount: 4)
        let report = ResearchReport(query: "q", summary: "s", sections: [section],
                                    sources: [Source(url: verificationURL, title: "T")], citations: [citation], diagnostics: diag)
        #expect(report.sections == [section])
        #expect(report.diagnostics == diag)
        #expect(try roundTrip(report) == report)
        let empty = ResearchReport(query: "q", summary: "s")
        #expect(empty.sections.isEmpty && empty.sources.isEmpty && empty.citations.isEmpty)
        #expect(empty.diagnostics == SearchDiagnostics())
        #expect(empty != report)
    }

    @Test("Generic research outputs carry typed payloads through Codable")
    func genericOutputs() throws {
        let fact = VerificationFact(name: "n", value: 7)
        let citation = Citation(label: "[1]", url: verificationURL)
        let node = ResearchNode(urlString: "https://example.com/a", status: "completed", priority: 3, parentURLString: "https://example.com")
        #expect(ResearchNode(urlString: "u", status: "pending", priority: 0).parentURLString == nil)
        #expect(try roundTrip(node) == node)
        #expect(node.urlString == "https://example.com/a" && node.status == "completed" && node.priority == 3)

        let output = ResearchOutput(data: fact, citations: [citation], searchPathNodes: [node])
        let step = DeepResearchStep(iteration: 2, subQuery: "sub", output: output)
        let deep = try roundTrip(DeepSearchOutput(originalQuery: "orig", finalAnswer: fact, steps: [step],
                                                  allCitations: [citation], allSearchPathNodes: [node]))
        #expect(deep.originalQuery == "orig")
        #expect(deep.finalAnswer == fact)
        #expect(deep.steps.count == 1)
        #expect(deep.steps[0].iteration == 2 && deep.steps[0].subQuery == "sub")
        #expect(deep.steps[0].output.data == fact)
        #expect(deep.steps[0].output.citations == [citation])
        #expect(deep.steps[0].output.searchPathNodes == [node])
        #expect(deep.allCitations == [citation] && deep.allSearchPathNodes == [node])

        let list = try roundTrip(ListBuildingOutput(query: "list", items: [fact, fact], citations: [citation]))
        #expect(list.query == "list" && list.items == [fact, fact] && list.citations == [citation])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ListBuildingOutput<VerificationFact>.self,
                                     from: Data(#"{"query":"q","items":[{"name":"n"}],"citations":[]}"#.utf8))
        }
    }

    @Test("RetrievalHealthReport health is the OR of both backends")
    func healthReport() throws {
        let date = Date(timeIntervalSince1970: 77)
        let endpoint = URL(string: "http://localhost:11235")
        let report = RetrievalHealthReport(isCrawlerAvailable: false, isNativeAvailable: true, crawlerEndpoint: endpoint,
                                           lastCheckedAt: date, details: ["crawler": "down"])
        #expect(report.isHealthy)
        #expect(report.crawlerEndpoint == endpoint && report.lastCheckedAt == date && report.details == ["crawler": "down"])
        #expect(try roundTrip(report) == report)
        #expect(RetrievalHealthReport(isCrawlerAvailable: true, isNativeAvailable: false).isHealthy)
        let down = RetrievalHealthReport(isCrawlerAvailable: false, isNativeAvailable: false)
        #expect(!down.isHealthy)
        #expect(down.crawlerEndpoint == nil && down.details.isEmpty)
    }

    @Test("FoundationEmbedding cosine similarity handles identical, orthogonal and degenerate vectors")
    func foundationEmbeddingSimilarity() {
        let embedding = FoundationEmbedding()
        #expect(abs(embedding.similarity([1, 2, 3], [2, 4, 6]) - 1.0) < 1e-12)
        #expect(embedding.similarity([1, 0], [0, 1]) == 0)
        #expect(abs(embedding.similarity([1, 0], [-1, 0]) + 1.0) < 1e-12)
        #expect(embedding.similarity([], []) == 0)
        #expect(embedding.similarity([1, 2], [1, 2, 3]) == 0)
        #expect(embedding.similarity([0, 0], [1, 1]) == 0)
    }

    @Test("StructuredExtractionHandler receives source text, query and reflected type name")
    func structuredExtractionHandlerContract() async throws {
        let handler: StructuredExtractionHandler = { text, query, type in
            Data(#"{"name":"\#(text)|\#(query)|\#(type.hasSuffix("VerificationFact"))","value":1}"#.utf8)
        }
        let fact = try await ArchonSemanticCore(structuredExtractionHandler: handler)
            .extract(from: "SRC", query: "QRY", as: VerificationFact.self)
        #expect(fact == VerificationFact(name: "SRC|QRY|true", value: 1))
        let broken = ArchonSemanticCore { _, _, _ in Data("not json".utf8) }
        await #expect(throws: DecodingError.self) {
            _ = try await broken.extract(from: "s", query: "q", as: VerificationFact.self)
        }
    }

    @Test("matchCitations cites only fields found in scraped pages, skipping short values")
    func matchCitations() {
        struct Payload: Codable, Sendable { var product: String; var tiny: String; var missing: String }
        let pages = [
            ScrapedPageData(url: URL(string: "https://one.example")!, text: "nothing relevant"),
            ScrapedPageData(url: URL(string: "https://two.example")!, text: "The HEADLESS CMS launched; abc.")
        ]
        let citations = ArchonSemanticCore().matchCitations(
            for: Payload(product: "headless cms", tiny: "abc", missing: "not present anywhere"), scrapedPages: pages)
        #expect(citations.count == 1)
        #expect(citations.first?.label == "[1]")
        #expect(citations.first?.sourceURLString == "https://two.example")
        #expect(citations.first?.snippet == "Field 'product' extracted: ...headless cms...")
        #expect(ArchonSemanticCore().matchCitations(for: ["a", "b"], scrapedPages: pages).isEmpty)
        #expect(ArchonSemanticCore().matchCitations(for: Payload(product: "headless cms", tiny: "", missing: ""), scrapedPages: []).isEmpty)
    }

    @Test("extractRelevantContext falls back to the source text and honours cancellation")
    func extractRelevantContextBoundaries() async throws {
        let core = ArchonSemanticCore()
        #expect(try await core.extractRelevantContext(from: "short", query: "q") == "short")
        #expect(try await core.extractRelevantContext(from: "", query: "q") == "")
        let long = "This paragraph is clearly longer than fifteen characters."
        #expect(try await core.extractRelevantContext(from: long, query: "paragraph", maxCharacters: 5) == long)
        let task = Task { () -> String in
            while !Task.isCancelled { await Task.yield() }
            return try await core.extractRelevantContext(from: long, query: "paragraph")
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
