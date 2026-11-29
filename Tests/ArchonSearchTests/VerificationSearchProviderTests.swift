import Foundation
import Testing
@testable import ArchonSearch

private struct DefaultCapabilityProvider: SearchProvider {
    let providerID = "verification.default"
    func search(_ request: SearchRequest) async throws -> SearchResponse {
        SearchResponse(results: [], providerID: providerID, networkPolicy: request.networkPolicy, usedNetwork: true)
    }
}

@Suite("Verification: search providers and local index")
struct VerificationSearchProviderTests {
    @Test("SearchNetworkPolicy raw values and SearchRequest defaults")
    func requestDefaults() throws {
        #expect(SearchNetworkPolicy.localOnly.rawValue == "localOnly")
        #expect(SearchNetworkPolicy.networkAllowed.rawValue == "networkAllowed")
        #expect(SearchNetworkPolicy(rawValue: "open") == nil)
        let request = SearchRequest(query: "q", source: .duckDuckGo)
        #expect(request.maxResults == 10 && request.maxSnippetCharacters == 300 && request.maxHighlights == 3)
        #expect(request.livecrawl == .fast)
        #expect(request.latency == nil)
        #expect(request.networkPolicy == .localOnly)
        #expect(!request.isLocalSource)
        #expect(!SearchRequest(query: "q", source: .wikipedia).isLocalSource)
        #expect(!SearchRequest(query: "q", source: .allSocialMedia).isLocalSource)
        let local = SearchRequest(query: "q", source: .localWorkspace(directoryPath: "/tmp/ws"), maxResults: 2,
                                  maxSnippetCharacters: 20, maxHighlights: 1, latency: 0.5, networkPolicy: .networkAllowed)
        #expect(local.isLocalSource)
        let decoded = try JSONDecoder().decode(SearchRequest.self, from: JSONEncoder().encode(local))
        #expect(decoded == local)
        #expect(decoded.source == .localWorkspace(directoryPath: "/tmp/ws"))
        #expect(decoded != request)
    }

    @Test("SearchResponse stores fields and round-trips")
    func response() throws {
        let result = verificationResult("r")
        let response = SearchResponse(results: [result], providerID: "p", networkPolicy: .networkAllowed, usedNetwork: true)
        #expect(response.results == [result] && response.providerID == "p")
        #expect(response.networkPolicy == .networkAllowed && response.usedNetwork)
        #expect(try JSONDecoder().decode(SearchResponse.self, from: JSONEncoder().encode(response)) == response)
    }

    @Test("Provider capabilities: protocol default vs. bundled providers")
    func capabilities() async throws {
        let fallback = DefaultCapabilityProvider().capabilities
        #expect(!fallback.supportsOffline && fallback.isNetworkDependent)
        #expect(!fallback.supportsQueryRewriting && !fallback.supportsStructuredExtraction)
        let archon = ArchonSearchProvider()
        #expect(archon.providerID == "archon.search")
        #expect(archon.capabilities == SearchProviderCapabilities(
            supportsOffline: true, supportsQueryRewriting: true, supportsStructuredExtraction: true, isNetworkDependent: false))
        let local = LocalSearchIndexProvider(index: try LocalSearchIndex())
        #expect(local.providerID == "archon.local-search")
        #expect(local.capabilities == SearchProviderCapabilities(supportsOffline: true, isNetworkDependent: false))
        let decoded = try JSONDecoder().decode(SearchProviderCapabilities.self, from: JSONEncoder().encode(archon.capabilities))
        #expect(decoded == archon.capabilities)
        #expect(decoded != local.capabilities)
    }

    @Test("ArchonSearchProvider rejects network and WebKit use under localOnly before doing any work")
    func archonProviderPolicy() async {
        let provider = ArchonSearchProvider(providerID: "custom.id")
        #expect(provider.providerID == "custom.id")
        for source in [DiscoverySource.duckDuckGo, .wikipedia, .allSocialMedia] {
            await #expect(throws: SearchError.localOnlyRequiresLocalSource) {
                _ = try await provider.search(SearchRequest(query: "q", source: source))
            }
        }
        await #expect(throws: SearchError.localOnlyRequiresStaticLocalCrawl) {
            _ = try await provider.search(SearchRequest(
                query: "q", source: .localWorkspace(directoryPath: "/nonexistent"),
                livecrawl: .full(scrapeConfig: ScrapeConfiguration())))
        }
    }

    @Test("ArchonSearchProvider searches a local workspace offline and reports no network use")
    func archonProviderLocalWorkspace() async throws {
        let directory = try verificationTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try "Quokkas are small marsupials found on Rottnest Island.".write(
            to: directory.appendingPathComponent("quokka.md"), atomically: true, encoding: .utf8)
        try "Completely unrelated text about compilers.".write(
            to: directory.appendingPathComponent("other.md"), atomically: true, encoding: .utf8)
        let response = try await ArchonSearchProvider(engine: ArchonSearch(localWorkspaceRoots: [directory])).search(
            SearchRequest(query: "quokkas marsupials", source: .localWorkspace(directoryPath: directory.path), maxResults: 5))
        #expect(response.providerID == "archon.search")
        #expect(response.networkPolicy == .localOnly)
        #expect(!response.usedNetwork)
        #expect(response.results.first?.url.lastPathComponent == "quokka.md")
        #expect(response.results.allSatisfy { $0.url.isFileURL })
    }

    @Test("ArchonSearchProvider honours task cancellation")
    func archonProviderCancellation() async {
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await ArchonSearchProvider().search(
                SearchRequest(query: "q", source: .localWorkspace(directoryPath: "/tmp")))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test("LocalSearchIndex ranks, limits, snippets and validates limits")
    func localIndexSearch() async throws {
        let index = try LocalSearchIndex()
        let old = Date(timeIntervalSince1970: 10)
        let swift = LocalSearchDocument(url: URL(string: "file:///b.md")!, title: "Swift actors", content: "Actors isolate mutable state in Swift.", updatedAt: old)
        let rust = LocalSearchDocument(url: URL(string: "file:///a.md")!, title: "Rust", content: "Ownership isolates memory bugs.")
        let both = LocalSearchDocument(url: URL(string: "file:///c.md")!, title: "Notes", content: String(repeating: "x", count: 300) + " swift and actors together " + String(repeating: "y", count: 400))
        #expect(swift.updatedAt == old)
        try await index.rebuild([swift, rust, both])
        #expect(await index.count == 3)

        let hits = try await index.search(query: "Swift, ACTORS!")
        #expect(hits.map(\.id) == [swift.id, both.id])
        #expect(hits[0].highlights == ["swift", "actors"])
        #expect(hits[1].snippet.hasPrefix("swift and actors together"))
        #expect(hits[1].snippet.count == 240)
        #expect(try await index.search(query: "swift actors", limit: 1).map(\.id) == [swift.id])
        #expect(try await index.search(query: "swift", limit: 0).isEmpty)
        #expect(try await index.search(query: "  ...  ").isEmpty)
        #expect(try await index.search(query: "zebra").isEmpty)
        #expect(try await index.search(query: "swift", limit: 500).count == 2)
        await #expect(throws: LocalSearchIndexError.invalidLimit(-1)) { _ = try await index.search(query: "swift", limit: -1) }
        await #expect(throws: LocalSearchIndexError.invalidLimit(501)) { _ = try await index.search(query: "swift", limit: 501) }
        #expect(LocalSearchIndexError.invalidLimit(501).errorDescription == "Local search limit is invalid: 501.")
        #expect(LocalSearchIndexError.invalidStorageURL.errorDescription == "The local search index storage URL is invalid.")
    }

    @Test("LocalSearchIndex upsert/remove lifecycle persists across instances")
    func localIndexPersistence() async throws {
        let directory = try verificationTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = directory.appendingPathComponent("nested/index.json")
        let doc = LocalSearchDocument(url: URL(string: "file:///d.md")!, title: "Persisted", content: "durable content")
        do {
            let index = try LocalSearchIndex(storageURL: storage)
            #expect(await index.count == 0)
            try await index.upsert(doc)
            try await index.upsert(LocalSearchDocument(id: doc.id, url: doc.url, title: "Persisted v2", content: "durable content"))
            #expect(await index.count == 1)
        }
        let reopened = try LocalSearchIndex(storageURL: storage)
        #expect(await reopened.count == 1)
        #expect(try await reopened.search(query: "durable").first?.title == "Persisted v2")
        #expect(try await reopened.remove(id: doc.id))
        #expect(try await !reopened.remove(id: doc.id))
        #expect(await (try LocalSearchIndex(storageURL: storage)).count == 0)

        #expect(throws: LocalSearchIndexError.invalidStorageURL) { _ = try LocalSearchIndex(storageURL: URL(string: "https://example.com/i.json")!) }
        try Data("not json".utf8).write(to: storage)
        #expect(throws: DecodingError.self) { _ = try LocalSearchIndex(storageURL: storage) }
    }

    @Test("LocalSearchIndex.rebuild keeps the last document when identifiers collide")
    func localIndexRebuildDuplicateIDs() async throws {
        let index = try LocalSearchIndex()
        let id = UUID()
        let first = LocalSearchDocument(id: id, url: URL(string: "file:///one.md")!, title: "One", content: "alpha")
        let second = LocalSearchDocument(id: id, url: URL(string: "file:///two.md")!, title: "Two", content: "beta")
        try await index.rebuild([first, second])
        #expect(await index.count == 1)
        #expect(try await index.search(query: "beta").map(\.title) == ["Two"])
        #expect(try await index.search(query: "alpha").isEmpty)
        try await index.rebuild([])
        #expect(await index.count == 0)
    }

    @Test("LocalSearchIndex survives concurrent upserts")
    func localIndexConcurrency() async throws {
        let index = try LocalSearchIndex()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<50 {
                group.addTask {
                    try await index.upsert(LocalSearchDocument(url: URL(string: "file:///\(i).md")!, title: "Doc \(i)", content: "shared token"))
                }
            }
            try await group.waitForAll()
        }
        #expect(await index.count == 50)
        #expect(try await index.search(query: "token", limit: 500).count == 50)
    }

    @Test("LocalSearchIndexProvider enforces localOnly and clamps the limit")
    func localIndexProvider() async throws {
        let index = try LocalSearchIndex()
        try await index.rebuild((0..<3).map { LocalSearchDocument(url: URL(string: "file:///\($0).md")!, title: "Kiwi \($0)", content: "kiwi") })
        let provider = LocalSearchIndexProvider(index: index, providerID: "local.custom")
        let response = try await provider.search(SearchRequest(query: "kiwi", source: .duckDuckGo, maxResults: 2))
        #expect(response.results.count == 2)
        #expect(response.providerID == "local.custom" && response.networkPolicy == .localOnly && !response.usedNetwork)
        #expect(try await provider.search(SearchRequest(query: "kiwi", source: .duckDuckGo, maxResults: -5)).results.isEmpty)
        #expect(try await provider.search(SearchRequest(query: "kiwi", source: .duckDuckGo, maxResults: 9_999)).results.count == 3)
        await #expect(throws: SearchError.localOnlyRequiresLocalSource) {
            _ = try await provider.search(SearchRequest(query: "kiwi", source: .duckDuckGo, networkPolicy: .networkAllowed))
        }
    }
}

@Suite("Verification: engine registry and composite engine")
struct VerificationEngineTests {
    @Test("Registry replaces same-name engines, removes, and reports names in order")
    func registryLifecycle() async {
        let registry = SearchEngineRegistry()
        #expect(await registry.names.isEmpty)
        #expect(await registry.searchAll("q").isEmpty)
        await registry.register(name: "a", engine: VerificationStubEngine(results: [verificationResult("old")]))
        await registry.register(name: "b", engine: VerificationStubEngine(error: SearchError.offline))
        await registry.register(name: "a", engine: VerificationStubEngine(results: [verificationResult("new")]))
        #expect(await registry.names == ["b", "a"])
        #expect(await registry.searchAll("q").map(\.url.path) == ["/new"])
        await registry.remove(name: "a")
        await registry.remove(name: "missing")
        #expect(await registry.names == ["b"])
        #expect(await registry.searchAll("q").isEmpty)
    }

    @Test("Registry forwards query arguments to every engine")
    func registryForwardsArguments() async {
        let engine = VerificationStubEngine(results: [verificationResult("x")])
        let registry = SearchEngineRegistry()
        await registry.register(name: "e", engine: engine)
        _ = await registry.searchAll("needle", categories: ["news"], page: 4, limit: 1)
        let calls = await engine.calls
        #expect(calls.count == 1)
        #expect(calls.first?.query == "needle" && calls.first?.categories == ["news"] && calls.first?.page == 4)
    }

    @Test("dedupe ignores query, fragment and case; respects limit boundaries")
    func dedupe() {
        let results = [
            SearchResult(title: "1", url: URL(string: "https://Example.com/Page?utm=1")!, snippet: ""),
            SearchResult(title: "2", url: URL(string: "https://example.com/page#frag")!, snippet: ""),
            SearchResult(title: "3", url: URL(string: "https://example.com/other")!, snippet: ""),
            SearchResult(title: "4", url: URL(string: "http://example.com/page")!, snippet: "")
        ]
        #expect(SearchEngineRegistry.dedupe(results, limit: 10).map(\.title) == ["1", "3", "4"])
        #expect(SearchEngineRegistry.dedupe(results, limit: 2).map(\.title) == ["1", "3"])
        #expect(SearchEngineRegistry.dedupe(results, limit: 0).isEmpty)
        #expect(SearchEngineRegistry.dedupe(results, limit: -3).isEmpty)
        #expect(SearchEngineRegistry.dedupe([], limit: 5).isEmpty)
    }

    @Test("SearchEngine protocol extension defaults to nil categories and page 1")
    func searchEngineDefaultOverload() async throws {
        let engine = VerificationStubEngine(results: [verificationResult("x")])
        let results = try await (engine as any SearchEngine).search("plain")
        #expect(results.count == 1)
        let calls = await engine.calls
        #expect(calls.first?.query == "plain" && calls.first?.categories == nil && calls.first?.page == 1)
    }

    @Test("Composite engine falls back on primary error or empty results and propagates fallback errors")
    func compositeFallback() async throws {
        let fallback = VerificationStubEngine(results: [verificationResult("fallback")], healthy: false)
        let failing = CompositeSearchEngine(primary: VerificationStubEngine(error: SearchError.offline), fallback: fallback)
        #expect(try await failing.search("q").map(\.url.path) == ["/fallback"])
        let empty = CompositeSearchEngine(primary: VerificationStubEngine(results: []), fallback: fallback)
        #expect(try await empty.search("q", categories: ["it"], page: 2).map(\.url.path) == ["/fallback"])
        #expect(await fallback.calls.last?.page == 2)
        let primaryWins = CompositeSearchEngine(primary: VerificationStubEngine(results: [verificationResult("primary")]), fallback: fallback)
        #expect(try await primaryWins.search("q").map(\.url.path) == ["/primary"])
        #expect(await primaryWins.checkHealth())
        let noPrimary = CompositeSearchEngine(fallback: fallback)
        #expect(await noPrimary.primary == nil)
        #expect(await !noPrimary.checkHealth())
        let broken = CompositeSearchEngine(primary: nil, fallback: VerificationStubEngine(error: SearchError.noResultsFound))
        await #expect(throws: SearchError.noResultsFound) { _ = try await broken.search("q") }
    }
}
