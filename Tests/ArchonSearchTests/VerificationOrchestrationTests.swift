import ArchonCore
import Foundation
import Testing
@testable import ArchonSearch
#if canImport(SwiftUI)
import SwiftUI
#endif

private let paragraph = "This is a sufficiently long paragraph about swift concurrency and structured tasks for research passages."

/// Crawl4AI HTTP stand-in: every crawl succeeds with a two-paragraph markdown body.
private func researchRouter(_ name: String, failing: Bool = false) -> RetrievalRouter {
    let host = "\(name).verification.test"
    VerificationURLProtocol.register(host: host) { request in
        if request.url?.path != "/crawl" { return (200, [:], Data()) }
        if failing { return (500, [:], Data()) }
        let body = (try? JSONSerialization.jsonObject(with: VerificationURLProtocol.body(of: request))) as? [String: Any]
        let target = (body?["urls"] as? [String])?.first ?? ""
        let payload: [String: Any] = ["url": target, "success": true, "markdown": "\(paragraph)\n\nshort\n\n\(paragraph) Second.",
                                      "metadata": ["title": "Doc \(URL(string: target)?.lastPathComponent ?? "")"]]
        return (200, [:], (try? JSONSerialization.data(withJSONObject: payload)) ?? Data())
    }
    let crawl = Crawl4AIClient(endpoint: URL(string: "https://\(host)")!, session: VerificationURLProtocol.session())
    return RetrievalRouter(crawlClient: crawl)
}

@Suite("Verification: ResearchCoordinator and ResearchTool")
struct VerificationResearchTests {
    @Test("research gathers sources, builds sections and verified citations, and records diagnostics")
    func researchHappyPath() async throws {
        let engine = VerificationStubEngine(results: [verificationResult("a"), verificationResult("b"), verificationResult("a")])
        let coordinator = ResearchCoordinator(searchEngine: engine, retrievalRouter: researchRouter("research-ok"), options: .fast)
        #expect(await coordinator.options == .fast)
        let report = try await coordinator.research(topic: "swift")
        #expect(report.query == "swift")
        #expect(report.sources.map(\.title) == ["Doc a", "Doc b"])
        #expect(report.sources.allSatisfy { $0.passages.count == 2 && $0.passages[0].score == 1.0 && abs($0.passages[1].score - 0.9) < 1e-9 })
        #expect(report.summary == "- Doc a: [SOURCE:S1/P1]\n- Doc b: [SOURCE:S2/P1]")
        #expect(report.sections.map(\.heading) == ["Doc a", "Doc b"])
        #expect(report.sections[0].content == "\(paragraph) [S1]" && report.sections[1].content.hasSuffix("[S2]"))
        #expect(report.citations.map(\.label) == ["[S1]", "[S2]"])
        #expect(report.citations.map(\.url.path) == ["/a", "/b"])
        #expect(report.citations[0].snippet == paragraph && report.citations[0].sourceID == report.sources[0].id)
        #expect(report.diagnostics.urlFetchCount == 2 && report.diagnostics.errors.isEmpty)
        #expect(report.diagnostics.engineResults == ["swift": 3, "swift overview": 3])
        #expect(report.diagnostics.searchDuration >= 0)
        #expect(await engine.calls.map(\.query) == ["swift", "swift overview"])
    }

    @Test("research respects maxDocuments, per-call options and multiple rounds")
    func researchLimits() async throws {
        let many = (1...9).map { verificationResult("d\($0)") }
        let coordinator = ResearchCoordinator(searchEngine: VerificationStubEngine(results: many), retrievalRouter: researchRouter("research-limits"))
        let limited = try await coordinator.research(topic: "t", options: ResearchOptions(maxRounds: 3, queriesPerRound: 1, maxDocuments: 4))
        #expect(limited.sources.count == 4 && limited.diagnostics.urlFetchCount == 4)
        #expect(limited.diagnostics.engineResults.keys.sorted() == ["t"])
        let defaulted = try await coordinator.research(topic: "t")
        #expect(defaulted.sources.count == 9)
        #expect(defaulted.diagnostics.engineResults.keys.sorted() == ["t", "t analysis", "t details round 2", "t details round 3", "t latest", "t overview"])
    }

    @Test("research survives search and fetch failures and reports them in diagnostics")
    func researchFailures() async throws {
        let failingSearch = ResearchCoordinator(searchEngine: VerificationStubEngine(error: SearchError.offline), retrievalRouter: researchRouter("research-search-fail"), options: .fast)
        let empty = try await failingSearch.research(topic: "t")
        #expect(empty.summary == "No sources retrieved." && empty.sources.isEmpty && empty.sections.isEmpty && empty.citations.isEmpty)
        #expect(empty.diagnostics.errors == [SearchError.offline.description, SearchError.offline.description])
        #expect(empty.diagnostics.urlFetchCount == 0)

        let crawlOnlyFails = ResearchCoordinator(
            searchEngine: VerificationStubEngine(results: [SearchResult(title: "local", url: URL(string: "https://localhost/x")!, snippet: "")]),
            retrievalRouter: RetrievalRouter(), options: .fast)
        let unreadable = try await crawlOnlyFails.research(topic: "t")
        #expect(unreadable.sources.isEmpty && unreadable.diagnostics.urlFetchCount == 1)
        #expect(unreadable.diagnostics.errors == [SearchError.invalidURL(urlString: "https://localhost/x").description])
    }

    @Test("research does not trap when maxRounds is forced below one after construction")
    func researchZeroRounds() async throws {
        var options = ResearchOptions.fast
        options.maxRounds = 0
        let coordinator = ResearchCoordinator(searchEngine: VerificationStubEngine(results: [verificationResult("a")]), retrievalRouter: researchRouter("research-zero"))
        let report = try await coordinator.research(topic: "t", options: options)
        #expect(report.sources.count == 1)
        let decoded = try JSONDecoder().decode(ResearchOptions.self, from: Data(
            #"{"maxRounds":-4,"queriesPerRound":1,"maxDocuments":2,"timeout":30,"tokenBudget":500,"minPassageScore":0}"#.utf8))
        #expect(try await coordinator.research(topic: "t", options: decoded).sources.count == 1)
    }

    @Test("research stops promptly when its task is cancelled")
    func researchCancellation() async {
        let coordinator = ResearchCoordinator(searchEngine: VerificationStubEngine(results: [verificationResult("a")]), retrievalRouter: researchRouter("research-cancel"))
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await coordinator.research(topic: "t")
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test("Convenience initialisers wire the SearXNG client and router into the coordinator")
    func convenienceInitialisers() async {
        let searx = SearXNGClient(endpoint: URL(string: "https://searx.example")!)
        let router = RetrievalRouter()
        let a = ResearchCoordinator(searxngClient: searx, retrievalRouter: router, options: .deep)
        let b = ResearchCoordinator(searchClient: searx, router: router)
        #expect(await a.searchEngine is SearXNGClient)
        #expect(await b.searchEngine is SearXNGClient)
        #expect(await a.retrievalRouter === router)
        #expect(await b.retrievalRouter === router)
        #expect(await a.options == .deep)
        #expect(await b.options == ResearchOptions())
        let tool = ResearchTool(searxngClient: searx, retrievalRouter: router, options: .fast)
        #expect(await tool.coordinator.searchEngine is SearXNGClient)
        #expect(await tool.coordinator.options == .fast)
        #expect(ResearchTool(coordinator: a).coordinator === a)
    }

    @Test("ResearchTool renders the report and honours maxRounds/maxDocuments overrides")
    func researchTool() async throws {
        let many = (1...6).map { verificationResult("d\($0)") }
        let engine = VerificationStubEngine(results: many)
        let tool = ResearchTool(searchEngine: engine, retrievalRouter: researchRouter("research-tool"))
        #expect(tool.name == "deep_research" && tool.description.contains("research"))
        let full = try await tool.execute(topic: "swift")
        #expect(full.hasPrefix("# Research Report: swift\n\n## Summary\n- Doc d1: [SOURCE:S1/P1]"))
        #expect(full.components(separatedBy: "\n### ").count - 1 == 6)
        #expect(full.contains("## Key Findings\n### Doc d1\n\(paragraph) [S1]\n"))
        #expect(full.hasSuffix("## Verified Citations\n[1] Doc d1 - https://example.com/d1\n[2] Doc d2 - https://example.com/d2\n[3] Doc d3 - https://example.com/d3\n[4] Doc d4 - https://example.com/d4\n[5] Doc d5 - https://example.com/d5\n[6] Doc d6 - https://example.com/d6"))

        let capped = try await tool.execute(topic: "swift", maxRounds: 1, maxDocuments: 2)
        #expect(capped.components(separatedBy: "\n### ").count - 1 == 2)
        let viaJSON = try await tool.call(argumentsJSON: #"{"query":"swift","maxDocuments":1}"#)
        #expect(viaJSON.components(separatedBy: "\n### ").count - 1 == 1)
        let before = await engine.calls.count
        _ = try await tool.call(argumentsJSON: #"{"topic":"swift","maxRounds":1}"#)
        #expect(await engine.calls.count - before == 4)
        for bad in ["", "[]", #"{"maxRounds":1}"#] {
            await #expect(throws: SearchError.extraction(reason: "deep_research requires a 'topic' or 'query' string parameter.")) {
                _ = try await tool.call(argumentsJSON: bad)
            }
        }
    }
}

@Suite("Verification: ArchonSearchClient facade")
struct VerificationClientFacadeTests {
    @Test("Default client is on-device and reports health without touching the network")
    func defaults() async {
        let client = ArchonSearchClient()
        #expect(await client.configuration == .onDevice())
        let health = await client.checkHealth()
        #expect(health.searxngHealthy && !health.crawlerHealthy)
    }

    @Test("Every networked facade call fails closed under Zero Cloud Mode")
    func zeroCloudFacade() async throws {
        let client = ArchonSearchClient()
        let violation = ArchonNetworkPolicyError.zeroCloudViolation(provider: "DuckDuckGo search")
        try await ArchonNetworkSecurity.withZeroCloud {
            await #expect(throws: violation) { _ = try await client.search("swift") }
            await #expect(throws: violation) { _ = try await client.rankedSearch("swift") }
            await #expect(throws: violation) { _ = try await client.rankedSearchWithDiagnostics("swift", options: SearchRankingOptions(maxResults: 1)) }
            await #expect(throws: violation) { _ = try await client.ask(query: "swift") }
            await #expect(throws: violation) { try await client.ask("swift") }
            await #expect(throws: violation) { _ = try await client.ask(query: "swift", options: ContextQualityOptions(includeDirectAnswer: false)) }
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "RetrievalRouter")) {
                _ = try await client.read(url: URL(string: "https://example.com/a")!, options: ReaderOptions(mode: .nativeOnly))
            }
            let report = try await client.research(topic: "swift", options: .fast)
            #expect(report.summary == "No sources retrieved." && report.sources.isEmpty)
            #expect(report.diagnostics.errors.count == 2)
            #expect(report.diagnostics.errors.allSatisfy { $0.contains("zeroCloudViolation") })
        }
        await #expect(throws: SearchError.invalidURL(urlString: "ftp://example.com/f")) { _ = try await client.read(url: URL(string: "ftp://example.com/f")!) }
    }

    @Test("A SearXNG-configured client composes SearXNG with the DuckDuckGo fallback and keeps both blocked")
    func compositeUnderZeroCloud() async {
        let config = ArchonSearchConfiguration.localFirst(searxngURL: URL(string: "https://searx.remote.example"), crawl4aiURL: nil)
        let client = ArchonSearchClient(configuration: config, database: try? SearchDatabase(inMemory: true))
        #expect(await client.configuration == config)
        await ArchonNetworkSecurity.withZeroCloud {
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "DuckDuckGo search")) { _ = try await client.search("swift", categories: ["it"], page: 2) }
        }
    }

    @Test("SearchAnswer stores every field and defaults the optional ones")
    func searchAnswer() {
        let source = Source(url: URL(string: "https://example.com/a")!, title: "T")
        let citation = Citation(label: "[S1]", url: source.url)
        let stats = ContextQualityStats(sourcesUsed: 1, passagesKept: 2, passagesDropped: 3, rawCharacters: 400, packedCharacters: 100,
                                        estimatedTokens: 25, signalToTokenRatio: 0.25, usedSemanticRerank: true)
        let answer = SearchAnswer(text: "direct", context: "ctx", sources: [source], citations: [citation], directAnswer: "direct", qualityStats: stats)
        #expect(answer.text == "direct" && answer.context == "ctx" && answer.sources == [source] && answer.citations == [citation])
        #expect(answer.directAnswer == "direct" && answer.qualityStats == stats)
        let bare = SearchAnswer(text: "ctx", context: "ctx", sources: [], citations: [])
        #expect(bare.directAnswer == nil && bare.qualityStats == nil)
    }
}

@Suite("Verification: ArchonSearchMonitor")
struct VerificationMonitorTests {
    @Test("Configuration is sanitised: cadence, result limit and webhook URL")
    func configurationSanitised() async {
        let engine = ArchonSearch()
        func monitor(cadence: TimeInterval, maxResults: Int = 10, webhook: String? = nil) async -> ArchonSearchMonitor.Configuration {
            await engine.startMonitor(query: "q", cadence: cadence, source: .wikipedia, maxResults: maxResults,
                                livecrawl: .fast, webhookURL: webhook.flatMap(URL.init(string:))).configuration
        }
        #expect(await monitor(cadence: 0).cadence == 0.1)
        #expect(await monitor(cadence: -5).cadence == 0.1)
        #expect(await monitor(cadence: 1e9).cadence == 86_400)
        #expect(await monitor(cadence: .nan).cadence == 1)
        #expect(await monitor(cadence: .infinity).cadence == 1)
        #expect(await monitor(cadence: 30).cadence == 30)
        #expect(await monitor(cadence: 1, maxResults: -1).maxResults == 0)
        #expect(await monitor(cadence: 1, maxResults: 5_000).maxResults == 100)
        #expect(await monitor(cadence: 1, webhook: "http://localhost:9000/hook").webhookURL == nil)
        #expect(await monitor(cadence: 1, webhook: "https://10.0.0.8/hook").webhookURL == nil)
        #expect(await monitor(cadence: 1, webhook: "https://hooks.example.com/x").webhookURL?.host == "hooks.example.com")
        let config = await monitor(cadence: 1)
        #expect(config.query == "q" && config.source == .wikipedia && config.livecrawl == .fast && config.webhookURL == nil)
        let defaults = ArchonSearchMonitor.Configuration(query: "q", cadence: 2)
        #expect(defaults.source == .duckDuckGo && defaults.maxResults == 10 && defaults.livecrawl == .fast && defaults.webhookURL == nil)
        let decoded = try? JSONDecoder().decode(ArchonSearchMonitor.Configuration.self, from: JSONEncoder().encode(defaults))
        #expect(decoded?.query == "q" && decoded?.cadence == 2)
    }

    @Test("Monitor emits only new results, then finishes its stream on stop")
    func lifecycle() async throws {
        let directory = try verificationTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try "Pangolins are scaly mammals studied by the monitor test.".write(to: directory.appendingPathComponent("one.md"), atomically: true, encoding: .utf8)
        let engine = ArchonSearch(localWorkspaceRoots: [directory])
        let monitor = ArchonSearchMonitor(searchEngine: engine, configuration: .init(
            query: "pangolins", cadence: 0.1, source: .localWorkspace(directoryPath: directory.path)))
        await monitor.start()
        await monitor.start()
        var iterator = await monitor.events.makeAsyncIterator()
        let first = try #require(await iterator.next())
        #expect(first.newResults.map(\.url.lastPathComponent) == ["one.md"])
        #expect(abs(first.timestamp.timeIntervalSinceNow) < 30)
        try "More pangolins facts appear in a second document.".write(to: directory.appendingPathComponent("two.md"), atomically: true, encoding: .utf8)
        let second = try #require(await iterator.next())
        #expect(second.newResults.map(\.url.lastPathComponent) == ["two.md"])
        await monitor.stop()
        #expect(await iterator.next() == nil)
        await monitor.stop()
    }

    @Test("Monitor reports search failures as empty events and Event round-trips")
    func failureEvents() async throws {
        let monitor = ArchonSearch().startMonitor(query: "q", cadence: 0.1, source: .localWorkspace(directoryPath: "/not/authorised"))
        await monitor.start()
        var iterator = await monitor.events.makeAsyncIterator()
        let event = try #require(await iterator.next())
        #expect(event.newResults.isEmpty)
        await monitor.stop()
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let manual = ArchonSearchMonitor.Event(timestamp: stamp, newResults: [verificationResult("x")])
        let decoded = try JSONDecoder().decode(ArchonSearchMonitor.Event.self, from: JSONEncoder().encode(manual))
        #expect(decoded.timestamp == stamp && decoded.newResults == manual.newResults)
    }
}

@Suite("Verification: chat UI layer")
@MainActor
struct VerificationChatUITests {
    @Test("SearchComposerMode cases, raw values and identity")
    func composerMode() {
        #expect(SearchComposerMode.allCases == [.standard, .deepResearch])
        #expect(SearchComposerMode.standard.rawValue == "Search" && SearchComposerMode.deepResearch.rawValue == "Deep Research")
        #expect(SearchComposerMode.allCases.map(\.id) == ["Search", "Deep Research"])
        #expect(SearchComposerMode(rawValue: "search") == nil)
    }

    @Test("ArchonChatMessage defaults, roles and hashing")
    func chatMessage() throws {
        let id = UUID()
        let stamp = Date(timeIntervalSince1970: 5)
        let message = ArchonChatMessage(id: id, role: .user, content: "hi", timestamp: stamp)
        #expect(message.id == id && message.timestamp == stamp && message.citations.isEmpty && message.role == .user)
        #expect(message == ArchonChatMessage(id: id, role: .user, content: "hi", timestamp: stamp))
        #expect(message != ArchonChatMessage(id: id, role: .assistant, content: "hi", timestamp: stamp))
        #expect(ArchonChatMessage(role: .user, content: "a").id != ArchonChatMessage(role: .user, content: "a").id)
        #expect(ArchonChatMessage.Role.user.rawValue == "user" && ArchonChatMessage.Role.assistant.rawValue == "assistant")
        #expect(try JSONDecoder().decode([ArchonChatMessage.Role].self, from: Data(#"["user","assistant"]"#.utf8)) == [.user, .assistant])
    }

    #if !LOCAL_STUB
    @Test("View model ignores blank input and starts idle")
    func viewModelBlankInput() async {
        let model = ArchonChatViewModel(client: ArchonSearchClient())
        #expect(model.messages.isEmpty && model.inputText.isEmpty && model.mode == .standard && !model.isSearching && model.errorMessage == nil)
        model.inputText = "  \n "
        await model.sendQuery()
        #expect(model.messages.isEmpty && model.inputText == "  \n " && model.errorMessage == nil)
        model.inputText = "busy"
        model.isSearching = true
        await model.sendQuery()
        #expect(model.messages.isEmpty && model.inputText == "busy")
    }

    @Test("Standard mode surfaces a search failure as an assistant error message")
    func viewModelStandardFailure() async {
        let model = ArchonChatViewModel(client: ArchonSearchClient())
        model.inputText = "  what is swift  "
        await ArchonNetworkSecurity.withZeroCloud { await model.sendQuery() }
        #expect(model.inputText.isEmpty && !model.isSearching)
        #expect(model.messages.map(\.role) == [.user, .assistant])
        #expect(model.messages[0].content == "what is swift")
        let description = ArchonNetworkPolicyError.zeroCloudViolation(provider: "DuckDuckGo search").localizedDescription
        #expect(model.errorMessage == description)
        #expect(model.messages[1].content == "Error performing search: \(description)")
    }

    @Test("Deep research mode appends the report summary and clears earlier errors")
    func viewModelDeepResearch() async {
        let model = ArchonChatViewModel(client: ArchonSearchClient())
        model.errorMessage = "stale"
        model.mode = .deepResearch
        model.inputText = "swift"
        await ArchonNetworkSecurity.withZeroCloud { await model.sendQuery() }
        #expect(model.errorMessage == nil && !model.isSearching)
        #expect(model.messages.map(\.content) == ["swift", "No sources retrieved."])
        #expect(model.messages[1].citations.isEmpty)
    }

    #if canImport(UIKit)
    @Test("SwiftUI views build and lay out inside a hosting controller")
    func viewsRender() async {
        let citation = Citation(label: "[S1]", url: URL(string: "https://example.com/a")!, title: "Title", snippet: "Snippet")
        let badge = CitationBadgeView(citation: citation)
        #expect(badge.citation == citation)
        let badgeSize = UIHostingController(rootView: badge).sizeThatFits(in: CGSize(width: 320, height: 200))
        #expect(badgeSize.width > 0 && badgeSize.height > 0 && badgeSize.width < 320)

        var text = "draft"
        var mode = SearchComposerMode.standard
        var sends = 0
        let composer = SearchComposerView(
            text: Binding(get: { text }, set: { text = $0 }), mode: Binding(get: { mode }, set: { mode = $0 }),
            isSearching: true, onSend: { sends += 1 })
        #expect(composer.text == "draft" && composer.mode == .standard && composer.isSearching)
        composer.text = "edited"
        composer.mode = .deepResearch
        composer.onSend()
        #expect(text == "edited" && mode == .deepResearch && sends == 1)
        let composerSize = UIHostingController(rootView: composer).sizeThatFits(in: CGSize(width: 390, height: 844))
        #expect(composerSize.height > 40)

        let model = ArchonChatViewModel(client: ArchonSearchClient())
        model.messages = [ArchonChatMessage(role: .user, content: "question"), ArchonChatMessage(role: .assistant, content: "answer", citations: [citation])]
        let chat = ArchonChatView(viewModel: model)
        #expect(chat.viewModel === model)
        let controller = UIHostingController(rootView: chat)
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        #expect(controller.view.bounds.size == CGSize(width: 390, height: 844))
        #expect(ArchonChatView(client: ArchonSearchClient()).viewModel.messages.isEmpty)
    }
    #endif
    #endif
}
