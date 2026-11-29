import ArchonCore
import Foundation
import Testing
@testable import ArchonSearch

// All HTTP in this file is served by `VerificationURLProtocol` (external I/O
// stand-in). The clients, router, reader and coordinator under test are real.

private struct FixedArticleExtractor: ArticleExtractor {
    let text: String
    func extractArticle(from html: String, url: URL) -> CleanArticle? {
        CleanArticle(url: url, title: "Fixed Title", publishedAt: Date(timeIntervalSince1970: 86_400), text: text, method: .staticFetch)
    }
}

private let longBody = String(repeating: "Verification sentence about durable search pipelines. ", count: 12)

private func json(_ object: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
}

@Suite("Verification: SearXNG adapter")
struct VerificationSearXNGTests {
    @Test("SearXNGResponse tolerates missing arrays and decodes infoboxes")
    func responseDecoding() throws {
        let minimal = try JSONDecoder().decode(SearXNGResponse.self, from: Data(#"{"query":"q"}"#.utf8))
        #expect(minimal == SearXNGResponse(query: "q"))
        #expect(minimal.results.isEmpty && minimal.answers.isEmpty && minimal.infoboxes.isEmpty && minimal.suggestions.isEmpty)
        #expect(minimal.numberOfResults == nil)
        let full = try JSONDecoder().decode(SearXNGResponse.self, from: Data("""
        {"query":"swift","number_of_results":2,
         "results":[{"url":"https://a.example","title":"A","content":"c","engine":"e","score":1.5,"publishedDate":"2026-01-01"}],
         "answers":["42"],"infoboxes":[{"infobox":"Swift","id":"Q1","content":"lang"}],"suggestions":["swiftui"]}
        """.utf8))
        #expect(full.numberOfResults == 2)
        #expect(full.results == [RawSearXNGResult(url: "https://a.example", title: "A", content: "c", engine: "e", score: 1.5, publishedDate: "2026-01-01")])
        #expect(full.results[0].content == "c" && full.results[0].engine == "e" && full.results[0].score == 1.5)
        #expect(full.results[0].publishedDate == "2026-01-01")
        #expect(full.infoboxes == [RawSearXNGInfobox(infobox: "Swift", id: "Q1", content: "lang")])
        #expect(full.infoboxes[0].infobox == "Swift" && full.infoboxes[0].id == "Q1" && full.infoboxes[0].content == "lang")
        #expect(full.answers == ["42"] && full.suggestions == ["swiftui"])
        #expect(try JSONDecoder().decode(SearXNGResponse.self, from: JSONEncoder().encode(full)) == full)
        #expect(RawSearXNGResult(url: "u", title: "t").content == nil)
        #expect(RawSearXNGInfobox() == RawSearXNGInfobox(infobox: nil, id: nil, content: nil))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SearXNGResponse.self, from: Data("{}".utf8)) }
    }

    @Test("SearXNGRequest clamps the page and builds the documented query string")
    func requestURL() throws {
        let request = SearXNGRequest(query: "a b", categories: ["news", "it"], engines: ["ddg"], pageno: -4, timeRange: "day", safeSearch: 2)
        #expect(request.pageno == 1 && request.format == "json")
        let url = try #require(request.makeURL(baseURL: URL(string: "https://searx.example/base")!))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.path == "/base/search")
        #expect(items == [
            URLQueryItem(name: "q", value: "a b"), URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "pageno", value: "1"), URLQueryItem(name: "categories", value: "news,it"),
            URLQueryItem(name: "engines", value: "ddg"), URLQueryItem(name: "time_range", value: "day"),
            URLQueryItem(name: "safesearch", value: "2")
        ])
        let bare = try #require(SearXNGRequest(query: "q", categories: [], engines: [], timeRange: "").makeURL(baseURL: URL(string: "https://searx.example")!))
        #expect(URLComponents(url: bare, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) == ["q", "format", "pageno"])
    }

    @Test("SearXNGClient maps results, drops malformed URLs and surfaces HTTP failures")
    func clientSearch() async throws {
        let host = "searx-search.verification.test"
        VerificationURLProtocol.register(host: host) { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
            if query == "boom" { return (502, [:], Data()) }
            if query == "garbage" { return (200, [:], Data("<html>".utf8)) }
            return (200, [:], json(["query": "q", "results": [
                ["url": "https://a.example/1", "title": "One", "content": "first", "engine": "e1", "score": 2.0],
                ["url": "", "title": "Broken"],
                ["url": "https://a.example/2", "title": "Two"]
            ]]))
        }
        let client = SearXNGClient(endpoint: URL(string: "https://\(host)")!, session: VerificationURLProtocol.session())
        #expect(await client.endpoint.host == host)
        let results = try await client.search("ok", categories: ["news"], engines: ["e1"], page: 3)
        #expect(results.map(\.title) == ["One", "Two"])
        #expect(results[0].snippet == "first" && results[0].highlights == ["first"] && results[0].engine == "e1" && results[0].score == 2.0)
        #expect(results[1].snippet.isEmpty && results[1].highlights.isEmpty)
        let sent = try #require(VerificationURLProtocol.requests(host: host).first)
        #expect(sent.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(sent.url?.query?.contains("pageno=3") == true && sent.url?.query?.contains("categories=news") == true)
        await #expect(throws: SearchError.self) { _ = try await client.search("boom") }
        await #expect(throws: DecodingError.self) { _ = try await client.search("garbage") }
        #expect(try await (client as any SearchEngine).search("ok", categories: nil, page: 1).count == 2)
        #expect(await SearXNGClient().endpoint.absoluteString == "http://localhost:8080")
    }

    @Test("SearXNG health: /healthz, root fallback and total failure")
    func health() async {
        for (host, healthz, root, expected) in [("searx-h1.verification.test", 200, 500, true),
                                                ("searx-h2.verification.test", 500, 302, true),
                                                ("searx-h3.verification.test", 500, 500, false)] {
            VerificationURLProtocol.register(host: host) { request in
                (request.url?.path == "/healthz" ? healthz : root, [:], Data())
            }
            let client = SearXNGClient(endpoint: URL(string: "https://\(host)")!, session: VerificationURLProtocol.session())
            #expect(await client.checkHealth() == expected, "\(host)")
        }
        let unreachable = SearXNGClient(endpoint: URL(string: "https://searx-unregistered.verification.test")!, session: VerificationURLProtocol.session())
        #expect(await !unreachable.checkHealth())
    }

    @Test("Zero Cloud Mode blocks remote SearXNG search and health probes before any request")
    func zeroCloud() async {
        let host = "searx-zero.verification.test"
        VerificationURLProtocol.register(host: host) { _ in (200, [:], json(["query": "q", "results": []])) }
        let client = SearXNGClient(endpoint: URL(string: "https://\(host)")!, session: VerificationURLProtocol.session())
        await ArchonNetworkSecurity.withZeroCloud {
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "SearXNG")) { _ = try await client.search("q") }
            #expect(await !client.checkHealth())
        }
        #expect(VerificationURLProtocol.requests(host: host).isEmpty)
        #expect(await client.checkHealth())
    }
}

@Suite("Verification: Crawl4AI adapter")
struct VerificationCrawl4AITests {
    @Test("Crawl4AIMarkdown decodes object and bare-string forms; response uses snake_case keys")
    func models() throws {
        let object = try JSONDecoder().decode(Crawl4AIMarkdown.self, from: Data(#"{"raw_markdown":"raw","fit_markdown":"fit"}"#.utf8))
        #expect(object == Crawl4AIMarkdown(rawMarkdown: "raw", fitMarkdown: "fit"))
        let response = try JSONDecoder().decode(Crawl4AIResponse.self, from: Data("""
        {"url":"https://a.example","success":false,"status_code":451,"html":"<p>h</p>","fit_html":"<p>f</p>",
         "markdown":"plain","metadata":{"title":"T"},"error_message":"blocked"}
        """.utf8))
        #expect(response.markdown == Crawl4AIMarkdown(rawMarkdown: "plain", fitMarkdown: "plain"))
        #expect(response.url == "https://a.example" && !response.success && response.statusCode == 451)
        #expect(response.html == "<p>h</p>" && response.fitHtml == "<p>f</p>")
        #expect(response.metadata == ["title": "T"] && response.errorMessage == "blocked")
        let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
        #expect(encoded["status_code"] as? Int == 451 && encoded["fit_html"] as? String == "<p>f</p>" && encoded["error_message"] as? String == "blocked")
        #expect((encoded["markdown"] as? [String: Any])?["raw_markdown"] as? String == "plain")
        let minimal = Crawl4AIResponse(url: "u", success: true)
        #expect(minimal.statusCode == nil && minimal.html == nil && minimal.fitHtml == nil && minimal.markdown == nil)
        #expect(minimal.metadata == nil && minimal.errorMessage == nil)
        #expect(Crawl4AIMarkdown().rawMarkdown == nil && Crawl4AIMarkdown().fitMarkdown == nil)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Crawl4AIResponse.self, from: Data(#"{"url":"u"}"#.utf8)) }
    }

    @Test("CrawlOptions defaults flow into Crawl4AIRequest; explicit urls initialiser")
    func requestModels() throws {
        let defaults = CrawlOptions()
        #expect(defaults.priority == 10 && defaults.wordCountThreshold == nil && defaults.cssSelector == nil)
        #expect(!defaults.magic && !defaults.simulateUser && defaults.extractionStrategy == nil)
        let request = Crawl4AIRequest(url: URL(string: "https://a.example/x")!, options: defaults)
        #expect(request == Crawl4AIRequest(urls: ["https://a.example/x"], priority: 10, magic: false, simulateUser: false))
        let multi = Crawl4AIRequest(urls: ["u1", "u2"], priority: nil)
        #expect(multi.urls == ["u1", "u2"] && multi.priority == nil && multi.magic == nil)
        #expect(try JSONDecoder().decode(Crawl4AIRequest.self, from: JSONEncoder().encode(request)) == request)
        #expect(try JSONDecoder().decode(CrawlOptions.self, from: JSONEncoder().encode(defaults)) == defaults)
    }

    @Test("crawl sends an authenticated JSON POST and maps single, array and envelope payloads")
    func crawlPayloadShapes() async throws {
        let host = "crawl-shapes.verification.test"
        VerificationURLProtocol.register(host: host) { request in
            let body = (try? JSONSerialization.jsonObject(with: VerificationURLProtocol.body(of: request))) as? [String: Any]
            let target = (body?["urls"] as? [String])?.first ?? ""
            let item: [String: Any] = ["url": target, "success": true, "fit_html": "<p>fit</p>", "html": "<p>raw</p>",
                                       "markdown": ["raw_markdown": "RAW", "fit_markdown": target.hasSuffix("rawonly") ? "" : "FIT"],
                                       "metadata": ["title": "Crawled"]]
            if target.hasSuffix("array") { return (200, [:], json([item])) }
            if target.hasSuffix("envelope") { return (200, [:], json(["results": [item]])) }
            if target.hasSuffix("failed") { return (200, [:], json(["url": target, "success": false, "error_message": "robots"])) }
            if target.hasSuffix("failed-silent") { return (200, [:], json(["url": target, "success": false])) }
            if target.hasSuffix("http500") { return (500, [:], Data()) }
            if target.hasSuffix("nomarkdown") { return (200, [:], json(["url": "", "success": true])) }
            return (200, [:], json(item))
        }
        let client = Crawl4AIClient(endpoint: URL(string: "https://\(host)")!, apiToken: "secret-token", session: VerificationURLProtocol.session())
        #expect(await client.apiToken == "secret-token")
        for suffix in ["single", "array", "envelope"] {
            let url = URL(string: "https://pages.example/\(suffix)")!
            let doc = try await client.crawl(url: url, options: CrawlOptions(priority: 3, cssSelector: "main"))
            #expect(doc.url == url && doc.title == "Crawled" && doc.markdown == "FIT" && doc.text == "<p>fit</p>", "\(suffix)")
            #expect(doc.metadata == ["title": "Crawled"] && doc.publishedAt == nil)
        }
        #expect(try await client.crawl(url: URL(string: "https://pages.example/rawonly")!).markdown == "RAW")
        let bare = try await client.crawl(url: URL(string: "https://pages.example/nomarkdown")!)
        #expect(bare.url.absoluteString == "https://pages.example/nomarkdown" && bare.title.isEmpty && bare.markdown.isEmpty && bare.text.isEmpty)

        let sent = try #require(VerificationURLProtocol.requests(host: host).first)
        #expect(sent.httpMethod == "POST" && sent.url?.path == "/crawl")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token")
        #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(JSONSerialization.jsonObject(with: VerificationURLProtocol.body(of: sent)) as? [String: Any])
        #expect(body["priority"] as? Int == 3 && body["css_selector"] as? String == "main")

        await #expect(throws: SearchError.extractionFailed(reason: "robots")) { _ = try await client.crawl(url: URL(string: "https://pages.example/failed")!) }
        await #expect(throws: SearchError.extractionFailed(reason: "Crawl4AI extraction failed")) { _ = try await client.crawl(url: URL(string: "https://pages.example/failed-silent")!) }
        await #expect(throws: SearchError.networkFailure(urlString: "https://\(host)/crawl", statusCode: 500)) { _ = try await client.crawl(url: URL(string: "https://pages.example/http500")!) }
    }

    @Test("Crawl4AI health probes /healthz then /schema, omits blank tokens, and obeys Zero Cloud Mode")
    func health() async throws {
        let host = "crawl-health.verification.test"
        VerificationURLProtocol.register(host: host) { request in (request.url?.path == "/schema" ? 200 : 503, [:], Data()) }
        let client = Crawl4AIClient(endpoint: URL(string: "https://\(host)")!, apiToken: "", session: VerificationURLProtocol.session())
        #expect(await client.checkHealth())
        let probes = VerificationURLProtocol.requests(host: host)
        #expect(probes.map { $0.url?.path } == ["/healthz", "/schema"])
        #expect(probes.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
        let down = Crawl4AIClient(endpoint: URL(string: "https://crawl-down.verification.test")!, session: VerificationURLProtocol.session())
        #expect(await !down.checkHealth())
        #expect(await Crawl4AIClient().endpoint.absoluteString == "http://localhost:11235")

        let zeroHost = "crawl-zero.verification.test"
        VerificationURLProtocol.register(host: zeroHost) { _ in (200, [:], Data()) }
        let zero = Crawl4AIClient(endpoint: URL(string: "https://\(zeroHost)")!, session: VerificationURLProtocol.session())
        await ArchonNetworkSecurity.withZeroCloud {
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "Crawl4AI")) { _ = try await zero.crawl(url: URL(string: "https://pages.example/x")!) }
            #expect(await !zero.checkHealth())
        }
        #expect(VerificationURLProtocol.requests(host: zeroHost).isEmpty)
    }
}

@Suite("Verification: NativeReader, RetrievalRouter and ReadabilityWebKitBridge")
struct VerificationRetrievalTests {
    private func pageHost(_ name: String, status: Int = 200, html: String = "<html><body>x</body></html>") -> String {
        let host = "\(name).verification.test"
        VerificationURLProtocol.register(host: host) { _ in (status, ["Content-Type": "text/html"], Data(html.utf8)) }
        return host
    }

    private func crawler(_ name: String, healthy: Bool = true, crawlStatus: Int = 200, delay: TimeInterval = 0) -> Crawl4AIClient {
        let host = "\(name).verification.test"
        VerificationURLProtocol.register(host: host) { request in
            if request.url?.path != "/crawl" { return (healthy ? 200 : 503, [:], Data()) }
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            let body = (try? JSONSerialization.jsonObject(with: VerificationURLProtocol.body(of: request))) as? [String: Any]
            let target = (body?["urls"] as? [String])?.first ?? ""
            return (crawlStatus, [:], json(["url": target, "success": true, "markdown": "crawled markdown", "metadata": ["title": "From Crawler"]]))
        }
        return Crawl4AIClient(endpoint: URL(string: "https://\(host)")!, session: VerificationURLProtocol.session())
    }

    @Test("NativeReader returns the static extraction when the body is long enough")
    func nativeReaderStatic() async throws {
        #expect(NativeReader.minimumBodyCharacters == 400)
        let host = pageHost("native-static")
        let reader = NativeReader(session: VerificationURLProtocol.session(), extractor: FixedArticleExtractor(text: longBody), timeout: 2)
        let url = URL(string: "https://\(host)/article")!
        let doc = try await reader.read(url: url)
        #expect(doc.url == url && doc.title == "Fixed Title" && doc.text == longBody && doc.markdown == longBody)
        #expect(doc.publishedAt == Date(timeIntervalSince1970: 86_400) && doc.metadata.isEmpty)
        let sent = try #require(VerificationURLProtocol.requests(host: host).first)
        #expect(sent.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Mozilla/5.0") == true)
        #expect(sent.timeoutInterval == 2)
    }

    @Test("NativeReader extracts a real HTML article with the bundled extractor")
    func nativeReaderRealExtractor() async throws {
        let html = "<html><head><title>Real Page</title></head><body><nav>menu links</nav><article><h1>Heading</h1><p>\(longBody)</p></article></body></html>"
        let host = pageHost("native-real", html: html)
        let doc = try await NativeReader(session: VerificationURLProtocol.session()).read(url: URL(string: "https://\(host)/a")!)
        #expect(doc.title == "Real Page")
        #expect(doc.text.contains("Verification sentence about durable search pipelines."))
        #expect(!doc.text.contains("menu links"))
        #expect(doc.text.count >= NativeReader.minimumBodyCharacters)
    }

    @Test("NativeReader and the WebKit bridge reject non-public URLs and Zero Cloud Mode without I/O")
    func readerPolicy() async {
        let reader = NativeReader(session: VerificationURLProtocol.session())
        let bridge = await ReadabilityWebKitBridge()
        for bad in ["http://example.com/insecure", "https://localhost/x", "https://192.168.1.4/x", "file:///etc/hosts", "ftp://example.com/f"] {
            let url = URL(string: bad)!
            await #expect(throws: SearchError.invalidURL(urlString: bad)) { _ = try await reader.read(url: url) }
            await #expect(throws: SearchError.invalidURL(urlString: bad)) { _ = try await bridge.extract(url: url, timeout: 1) }
            await #expect(throws: SearchError.invalidURL(urlString: bad)) { _ = try await RetrievalRouter().read(url: url) }
        }
        let publicURL = URL(string: "https://example.com/a")!
        await ArchonNetworkSecurity.withZeroCloud {
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "NativeReader")) { _ = try await reader.read(url: publicURL) }
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "ReadabilityWebKitBridge")) { _ = try await bridge.extract(url: publicURL) }
            await #expect(throws: ArchonNetworkPolicyError.zeroCloudViolation(provider: "RetrievalRouter")) { _ = try await RetrievalRouter().read(url: publicURL) }
        }
    }

    @Test("RetrievalRouter dispatches each routing mode to the documented backend")
    func routingModes() async throws {
        let host = pageHost("router-pages")
        let url = URL(string: "https://\(host)/doc")!
        let native = NativeReader(session: VerificationURLProtocol.session(), extractor: FixedArticleExtractor(text: longBody))
        let healthy = RetrievalRouter(crawlClient: crawler("router-crawl-ok"), nativeReader: native)
        #expect(try await healthy.read(url: url).title == "From Crawler")
        #expect(try await healthy.read(url: url, options: ReaderOptions(mode: .preferCrawler)).title == "From Crawler")
        #expect(try await healthy.read(url: url, options: ReaderOptions(mode: .crawlerOnly)).markdown == "crawled markdown")
        #expect(try await healthy.read(url: url, options: ReaderOptions(mode: .preferNative)).title == "Fixed Title")
        #expect(try await healthy.read(url: url, options: ReaderOptions(mode: .nativeOnly)).title == "Fixed Title")

        let unhealthy = RetrievalRouter(crawlClient: crawler("router-crawl-sick", healthy: false), nativeReader: native)
        #expect(try await unhealthy.read(url: url, options: ReaderOptions(mode: .automatic)).title == "Fixed Title")
        let failing = RetrievalRouter(crawlClient: crawler("router-crawl-500", crawlStatus: 500), nativeReader: native)
        #expect(try await failing.read(url: url, options: ReaderOptions(mode: .automatic)).title == "Fixed Title")
        #expect(try await failing.read(url: url, options: ReaderOptions(mode: .preferCrawler)).title == "Fixed Title")
        await #expect(throws: SearchError.self) { _ = try await failing.read(url: url, options: ReaderOptions(mode: .crawlerOnly)) }

        let nativeOnly = RetrievalRouter(nativeReader: native)
        #expect(try await nativeOnly.read(url: url, options: ReaderOptions(mode: .preferCrawler)).title == "Fixed Title")
        #expect(try await nativeOnly.read(url: url).title == "Fixed Title")
        await #expect(throws: SearchError.crawl4ai(reason: "Crawl4AI client is not configured for crawlerOnly mode.")) {
            _ = try await nativeOnly.read(url: url, options: ReaderOptions(mode: .crawlerOnly))
        }
    }

    @Test("RetrievalRouter enforces the per-read timeout and ignores non-positive timeouts")
    func routerTimeout() async throws {
        let url = URL(string: "https://\(pageHost("router-timeout-pages"))/doc")!
        let slow = RetrievalRouter(crawlClient: crawler("router-crawl-slow", delay: 1.5))
        let started = Date()
        do {
            _ = try await slow.read(url: url, options: ReaderOptions(mode: .crawlerOnly, timeout: 0.2))
            Issue.record("expected a timeout")
        } catch let error as SearchError {
            guard case .timeout(let reason) = error else { Issue.record("unexpected \(error)"); return }
            #expect(reason.contains("0.2s") && reason.contains(url.absoluteString))
        }
        #expect(Date().timeIntervalSince(started) < 1.4)
        let fast = RetrievalRouter(crawlClient: crawler("router-crawl-fast"))
        #expect(try await fast.read(url: url, options: ReaderOptions(mode: .crawlerOnly, timeout: 0)).title == "From Crawler")
        #expect(try await fast.read(url: url, options: ReaderOptions(mode: .crawlerOnly, timeout: 5)).title == "From Crawler")
    }

    @Test("RetrievalRouter health report reflects crawler availability")
    func routerHealth() async {
        let before = Date()
        let healthy = await RetrievalRouter(crawlClient: crawler("router-health-ok")).healthReport()
        #expect(healthy.isCrawlerAvailable && healthy.isNativeAvailable && healthy.isHealthy)
        #expect(healthy.crawlerEndpoint?.host == "router-health-ok.verification.test")
        #expect(healthy.lastCheckedAt >= before)
        let sick = await RetrievalRouter(crawlClient: crawler("router-health-sick", healthy: false)).healthReport()
        #expect(!sick.isCrawlerAvailable && sick.isNativeAvailable && sick.isHealthy)
        let none = await RetrievalRouter(configuration: .onDevice()).healthReport()
        #expect(!none.isCrawlerAvailable && none.crawlerEndpoint == nil && none.isHealthy)
    }

    @Test("RetrievalRouter read honours cancellation")
    func routerCancellation() async {
        let router = RetrievalRouter()
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await router.read(url: URL(string: "https://example.com/a")!)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
