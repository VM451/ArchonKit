import ArchonCore
import Foundation
import Testing
@testable import ArchonSearch
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Stand-in for a remote platform backend (external I/O). `AgentReachClient`
/// itself — routing, fallback and error policy — is the real implementation.
private actor StubReachBackend: ReachBackend {
    nonisolated let name: String
    private let outcome: Result<[ReachItem], any Error>
    private(set) var requests: [ReachRequest] = []

    init(name: String, items: [ReachItem]) { self.name = name; self.outcome = .success(items) }
    init(name: String, error: any Error) { self.name = name; self.outcome = .failure(error) }

    func execute(request: ReachRequest) async throws -> [ReachItem] {
        requests.append(request)
        return try outcome.get()
    }
}

private func reachItem(_ title: String, channel: ReachChannel = .github, backend: String = "github-api") -> ReachItem {
    ReachItem(id: title, title: title, url: URL(string: "https://github.com/apple/swift")!, author: "octo",
              text: "body of \(title)", channel: channel, backend: backend,
              comments: [ReachComment(id: "c1", author: nil, text: "nice"), ReachComment(id: "c2", author: "ann", text: "agreed")])
}

@Suite("Verification: Agent Reach models")
struct VerificationReachModelTests {
    @Test("ReachChannel metadata is complete and internally consistent for all 14 channels")
    func channelMetadata() {
        #expect(ReachChannel.allCases.count == 14)
        #expect(Set(ReachChannel.allCases.map(\.displayName)).count == 14)
        for channel in ReachChannel.allCases {
            #expect(!channel.supportedActions.isEmpty, "\(channel)")
            #expect(channel.supportedActions.contains(.read), "\(channel) must be readable")
            #expect(Set(channel.supportedActions).count == channel.supportedActions.count)
            #expect(ReachChannel(identifier: channel.rawValue) == channel)
            #expect(channel.domains.isEmpty == (channel == .web))
            for domain in channel.domains {
                #expect(ReachChannel.channel(for: URL(string: "https://www.\(domain)/path")!) == channel, "\(domain)")
            }
            let descriptor = ReachChannelDescriptor(channel: channel)
            #expect(descriptor.channel == channel && descriptor.displayName == channel.displayName && descriptor.level == channel.level)
            #expect(descriptor.actions == channel.supportedActions && descriptor.domains == channel.domains)
            #expect(descriptor.mayRequireLogin == channel.mayRequireLogin)
            if let platform = channel.socialPlatform { #expect(ReachChannel(socialPlatform: platform) == channel) }
        }
        #expect(ReachChannel.github.level == .default && ReachChannel.reddit.level == .optional && ReachChannel.twitter.level == .experimental)
        #expect(ReachChannel.allCases.filter { $0.level == .default } == [.github, .youtube, .bilibili, .v2ex, .web])
        #expect(ReachChannel.allCases.filter { !$0.mayRequireLogin } == [.github, .youtube, .v2ex, .xiaoyuzhou, .web])
        #expect(ReachChannel.boss.displayName == "Boss Zhipin" && ReachChannel.twitter.displayName == "Twitter/X")
        #expect(ReachChannel.xueqiu.supportedActions == [.quote, .search, .hotPosts, .hotStocks, .read])
        #expect([ReachChannel.boss, .xueqiu, .xiaoyuzhou, .web].allSatisfy { $0.socialPlatform == nil })
        #expect(ReachChannelLevel.default.rawValue == "default" && ReachChannelLevel.optional.rawValue == "optional" && ReachChannelLevel.experimental.rawValue == "experimental")
    }

    @Test("Channel and action identifiers accept aliases and reject unknown input")
    func identifiers() {
        #expect(ReachChannel(identifier: " GH ") == .github)
        #expect(ReachChannel(identifier: "Twitter/X") == .twitter)
        #expect(ReachChannel(identifier: "little-red_book") == .xiaohongshu)
        #expect(ReachChannel(identifier: "雪球") == .xueqiu)
        #expect(ReachChannel(identifier: "https") == .web)
        #expect(ReachChannel(identifier: "myspace") == nil && ReachChannel(identifier: "") == nil)
        #expect(ReachChannel.channel(for: URL(string: "https://notgithub.com/x")!) == .web)
        #expect(ReachChannel.channel(for: URL(string: "https://GIST.GitHub.com/x")!) == .github)
        #expect(ReachChannel.channel(for: URL(fileURLWithPath: "/tmp/x")) == .web)

        #expect(ReachAction.allCases.count == 17)
        for action in ReachAction.allCases { #expect(ReachAction(identifier: action.rawValue) == action) }
        #expect(ReachAction.hotPosts.rawValue == "hot_posts" && ReachAction.hotStocks.rawValue == "hot_stocks")
        #expect(ReachAction(identifier: "Hot-Posts") == .hotPosts && ReachAction(identifier: "hot stocks") == .hotStocks)
        #expect(ReachAction(identifier: "transcript") == .subtitle && ReachAction(identifier: "STOCK") == .quote)
        #expect(ReachAction(identifier: "delete") == nil && ReachAction(identifier: " ") == nil)
        let identifiable: [(String, ReachAction)] = [("search", .search), ("read", .read), ("profile", .profile), ("comments", .comments),
            ("transcribe", .transcribe), ("thread", .thread), ("tweets", .tweets), ("subreddit", .subreddit), ("hot", .hot),
            ("node", .node), ("user", .user), ("jobs", .jobs), ("posts", .posts)]
        for (raw, action) in identifiable { #expect(action.rawValue == raw) }
    }

    @Test("ReachErrorCode wire values and ReachError descriptions")
    func errors() throws {
        let codes: [(ReachErrorCode, String)] = [(.needSetup, "NEED_SETUP"), (.needLogin, "NEED_LOGIN"), (.upstreamBroken, "UPSTREAM_BROKEN"),
            (.timeout, "TIMEOUT"), (.rateLimited, "RATE_LIMITED"), (.platformBlocked, "PLATFORM_BLOCKED"), (.busy, "BUSY"),
            (.notFound, "NOT_FOUND"), (.badInput, "BAD_INPUT")]
        for (code, raw) in codes { #expect(code.rawValue == raw && ReachErrorCode(rawValue: raw) == code) }
        let hinted = ReachError(code: .needLogin, message: "Sign in", hint: "open app", retryAfterSeconds: 3)
        #expect(hinted.errorDescription == "[NEED_LOGIN] Sign in (open app)")
        #expect(hinted.hint == "open app" && hinted.retryAfterSeconds == 3)
        #expect(ReachError(code: .busy, message: "Later").errorDescription == "[BUSY] Later")
        #expect(ReachError(code: .busy, message: "Later", hint: "").errorDescription == "[BUSY] Later")
        #expect(try JSONDecoder().decode(ReachError.self, from: JSONEncoder().encode(hinted)) == hinted)
    }

    @Test("ReachRequest clamps limit; configuration defaults; results and items round-trip")
    func requestsAndResults() throws {
        #expect(ReachRequest(channel: .web, action: .read, target: "t", limit: 0).limit == 1)
        #expect(ReachRequest(channel: .web, action: .read, target: "t", limit: 500).limit == 50)
        let request = ReachRequest(channel: .youtube, action: .subtitle, target: "id", preferredBackend: "b", language: "th", extra: ["k": "v"])
        #expect(request.limit == 5 && request.preferredBackend == "b" && request.language == "th" && request.extra == ["k": "v"])
        #expect(try JSONDecoder().decode(ReachRequest.self, from: JSONEncoder().encode(request)) == request)

        let config = ReachConfiguration()
        #expect(config.timeout == 15 && config.githubToken == nil && config.groqAPIKey == nil)
        #expect(config.enableJinaReaderFallback && config.enableExaMCPFallback && !config.enableLocalCLIFallback)
        let custom = ReachConfiguration(timeout: 2, githubToken: "g", groqAPIKey: "q", enableJinaReaderFallback: false, enableExaMCPFallback: false, enableLocalCLIFallback: true)
        #expect(try JSONDecoder().decode(ReachConfiguration.self, from: JSONEncoder().encode(custom)) == custom)
        #expect(custom != config)

        let date = Date(timeIntervalSince1970: 100)
        let comment = ReachComment(id: "c", author: "a", text: "t", publishedAt: date, score: 4, parentID: "p")
        #expect(comment.id == "c" && comment.author == "a" && comment.publishedAt == date && comment.score == 4 && comment.parentID == "p")
        #expect(ReachComment(text: "t").id != ReachComment(text: "t").id)
        let item = ReachItem(id: "i", title: "T", url: URL(string: "https://x.com/a")!, publishedAt: date, text: "body",
                             channel: .twitter, backend: "twitter-public", metadata: ["likes": "3"], comments: [comment])
        #expect(item.metadata == ["likes": "3"] && item.comments == [comment] && item.author == nil)

        let success = ReachResult.success(channel: .twitter, action: .read, backend: "twitter-public", items: [item])
        #expect(success.ok && success.backend == "twitter-public" && success.items == [item] && success.error == nil)
        #expect(success.attemptedBackends == ["twitter-public"])
        #expect(ReachResult.success(channel: .twitter, action: .read, backend: "b", items: [], attemptedBackends: ["a", "b"]).attemptedBackends == ["a", "b"])
        let failure = ReachResult.failure(channel: .web, action: .search, error: ReachError(code: .timeout, message: "m"), attemptedBackends: ["x"])
        #expect(!failure.ok && failure.backend == nil && failure.items.isEmpty && failure.error?.code == .timeout && failure.attemptedBackends == ["x"])
        #expect(try JSONDecoder().decode(ReachResult.self, from: JSONEncoder().encode(success)) == success)
        let manual = ReachResult(ok: true, channel: .web, action: .read)
        #expect(manual.backend == nil && manual.items.isEmpty && manual.error == nil && manual.attemptedBackends.isEmpty)
    }
}

@Suite("Verification: AgentReachClient routing")
struct VerificationReachClientTests {
    @Test("read(url:) resolves the channel and uses the first backend that returns items")
    func readRoutesByDomain() async {
        let backend = StubReachBackend(name: "github-api", items: [reachItem("swift")])
        let client = AgentReachClient(customBackends: [backend])
        #expect(client.channels().map(\.channel) == ReachChannel.allCases)
        #expect(await client.configuration == ReachConfiguration())
        let result = await client.read(url: URL(string: "https://github.com/apple/swift")!)
        #expect(result.ok && result.channel == .github && result.action == .read && result.backend == "github-api")
        #expect(result.items.map(\.title) == ["swift"] && result.attemptedBackends == ["github-api"])
        let sent = await backend.requests
        #expect(sent.count == 1 && sent[0].limit == 1 && sent[0].target == "https://github.com/apple/swift")
    }

    @Test("Recoverable backend errors fall through; terminal errors stop the pipeline")
    func fallbackPolicy() async {
        let fallback = StubReachBackend(name: "public-web", items: [reachItem("via web", channel: .v2ex, backend: "public-web")])
        for code in [ReachErrorCode.needLogin, .needSetup, .upstreamBroken, .timeout, .notFound] {
            let client = AgentReachClient(customBackends: [StubReachBackend(name: "v2ex-api", error: ReachError(code: code, message: "m")), fallback])
            let result = await client.search(channel: .v2ex, query: "swift", limit: 3)
            #expect(result.ok && result.backend == "public-web" && result.attemptedBackends == ["v2ex-api", "public-web"], "\(code)")
        }
        for code in [ReachErrorCode.badInput, .rateLimited, .platformBlocked, .busy] {
            let client = AgentReachClient(customBackends: [StubReachBackend(name: "v2ex-api", error: ReachError(code: code, message: "stop")), fallback])
            let result = await client.search(channel: .v2ex, query: "swift")
            #expect(!result.ok && result.error?.code == code && result.error?.message == "stop" && result.attemptedBackends == ["v2ex-api"], "\(code)")
        }
        let generic = AgentReachClient(customBackends: [
            StubReachBackend(name: "v2ex-api", error: URLError(.notConnectedToInternet)),
            StubReachBackend(name: "public-web", items: [])
        ])
        let exhausted = await generic.search(channel: .v2ex, query: "swift")
        #expect(!exhausted.ok && exhausted.error?.code == .notFound)
        #expect(exhausted.error?.message == "No items returned by public-web for V2EX.")
        #expect(exhausted.attemptedBackends == ["v2ex-api", "public-web"])
        let onlyGeneric = AgentReachClient(
            configuration: ReachConfiguration(enableExaMCPFallback: false),
            customBackends: [StubReachBackend(name: "public-web", error: URLError(.notConnectedToInternet))])
        #expect(await onlyGeneric.search(channel: .web, query: "q").error?.code == .upstreamBroken)
    }

    @Test("Unsupported actions are rejected with a hint before any backend runs")
    func unsupportedAction() async {
        let backend = StubReachBackend(name: "github-api", items: [reachItem("x")])
        let result = await AgentReachClient(customBackends: [backend]).execute(ReachRequest(channel: .github, action: .hot, target: "x"))
        #expect(!result.ok && result.error?.code == .badInput && result.attemptedBackends.isEmpty)
        #expect(result.error?.message == "Channel 'github' does not support action 'hot'.")
        #expect(result.error?.hint == "Supported actions: search, read.")
        #expect(await backend.requests.isEmpty)
    }

    @Test("preferredBackend selects a custom backend and blank values fall back to the default pipeline")
    func preferredBackend() async {
        let preferred = StubReachBackend(name: "my-backend", items: [reachItem("preferred")])
        let standard = StubReachBackend(name: "github-api", items: [reachItem("standard")])
        let client = AgentReachClient(customBackends: [preferred, standard])
        #expect(await client.search(channel: .github, query: "q", preferredBackend: " my-backend ").backend == "my-backend")
        #expect(await client.search(channel: .github, query: "q", preferredBackend: "   ").backend == "github-api")
        #expect(await client.search(channel: .github, query: "q", preferredBackend: "does-not-exist").backend == "github-api")
        #expect(await client.read(url: URL(string: "https://github.com/a/b")!, preferredBackend: "my-backend").items.first?.title == "preferred")
    }

    @Test("Multi-platform search preserves platform order and defaults to all platforms")
    func multiPlatformSearch() async {
        let web = StubReachBackend(name: "public-web", items: [reachItem("web hit", channel: .web, backend: "public-web")])
        let client = AgentReachClient(configuration: ReachConfiguration(enableJinaReaderFallback: false), customBackends: [
            web, StubReachBackend(name: "github-api", items: [reachItem("gh")]),
            StubReachBackend(name: "reddit-json", error: ReachError(code: .rateLimited, message: "slow down")),
            StubReachBackend(name: "youtube-native", items: []), StubReachBackend(name: "bilibili-api", items: []),
            StubReachBackend(name: "v2ex-api", items: [])
        ])
        let results = await client.search(platforms: [.reddit, .github, .linkedin], query: "swift", limit: 2)
        #expect(results.map(\.channel) == [.reddit, .github, .linkedin])
        #expect(results.map(\.ok) == [false, true, true])
        #expect(results[0].error?.code == .rateLimited && results[1].backend == "github-api" && results[2].backend == "public-web")
        let all = await client.search(platforms: [], query: "swift")
        #expect(all.map(\.channel) == SocialPlatform.allCases.map(ReachChannel.init(socialPlatform:)))
        #expect(all.allSatisfy { $0.action == .search })
    }

    @Test("A cancelled task reports TIMEOUT without calling a backend")
    func cancellation() async {
        let backend = StubReachBackend(name: "github-api", items: [reachItem("x")])
        let client = AgentReachClient(customBackends: [backend])
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return await client.search(channel: .github, query: "q")
        }
        task.cancel()
        let result = await task.value
        #expect(!result.ok && result.error?.code == .timeout && result.error?.message == "Request was cancelled.")
        #expect(await backend.requests.isEmpty)
    }

    @Test("Facade reach entry points validate input and fail closed under Zero Cloud Mode")
    func facades() async {
        let engine = ArchonSearch()
        let client = ArchonSearchClient()
        #expect(client.reachChannels().map(\.channel) == ReachChannel.allCases)
        let bad = ReachRequest(channel: .linkedin, action: .hot, target: "x")
        #expect(await engine.reach(bad).error?.code == .badInput)
        #expect(await client.reach(bad).error?.code == .badInput)
        let url = URL(string: "https://github.com/apple/swift")!
        let offline = ReachConfiguration(timeout: 1, enableJinaReaderFallback: false, enableExaMCPFallback: false)
        await ArchonNetworkSecurity.withZeroCloud {
            for result in [await engine.reach(url: url, configuration: offline), await client.reach(url: url, configuration: offline),
                           await engine.reachSearch(channel: .github, query: "swift", limit: 1, configuration: offline),
                           await client.reachSearch(channel: .github, query: "swift", limit: 1, configuration: offline)] {
                #expect(!result.ok && result.items.isEmpty && result.error != nil)
                #expect(result.channel == .github && result.attemptedBackends.first == "github-api")
            }
        }
    }
}

@Suite("Verification: agent tools")
struct VerificationAgentToolTests {
    @Test("WebSearchTool formats, clamps the result limit and validates JSON arguments")
    func webSearchTool() async throws {
        let results = (1...25).map { verificationResult("p\($0)", title: "Title \($0)", snippet: "Snippet \($0)") }
        let tool = WebSearchTool(client: VerificationStubEngine(results: results))
        #expect(tool.name == "web_search" && tool.description.contains("web searches"))
        let defaultOutput = try await tool.execute(query: "q")
        #expect(defaultOutput.components(separatedBy: "\n\n").count == 5)
        #expect(defaultOutput.hasPrefix("[1] Title 1\nURL: https://example.com/p1\nSnippet: Snippet 1"))
        #expect(try await tool.execute(query: "q", maxResults: 0).components(separatedBy: "\n\n").count == 1)
        #expect(try await tool.execute(query: "q", maxResults: -7).components(separatedBy: "\n\n").count == 1)
        #expect(try await tool.execute(query: "q", maxResults: 99).components(separatedBy: "\n\n").count == 20)
        #expect(try await tool.call(argumentsJSON: #"{"query":"q","maxResults":2}"#).components(separatedBy: "\n\n").count == 2)
        #expect(try await WebSearchTool(client: VerificationStubEngine()).execute(query: "nothing") == "No search results found for 'nothing'.")
        for bad in ["", "not json", "[]", #"{"maxResults":2}"#, #"{"query":7}"#] {
            await #expect(throws: SearchError.extraction(reason: "web_search requires a 'query' string parameter.")) {
                _ = try await tool.call(argumentsJSON: bad)
            }
        }
        await #expect(throws: SearchError.offline) { _ = try await WebSearchTool(client: VerificationStubEngine(error: SearchError.offline)).execute(query: "q") }
        #expect(WebSearchTool().client is DuckDuckGoSearchEngine)
        #expect(WebSearchTool(endpoint: nil).client is DuckDuckGoSearchEngine)
        #expect(WebSearchTool(endpoint: URL(string: "http://localhost:8080")).client is SearXNGClient)
    }

    @Test("ReadWebPageTool renders the routed document and rejects invalid input")
    func readWebPageTool() async throws {
        let host = "tool-crawl.verification.test"
        VerificationURLProtocol.register(host: host) { request in
            if request.url?.path != "/crawl" { return (200, [:], Data()) }
            return (200, [:], (try? JSONSerialization.data(withJSONObject: [
                "url": "https://docs.example/page", "success": true, "markdown": "## Body", "metadata": ["title": "Doc"]])) ?? Data())
        }
        let crawl = Crawl4AIClient(endpoint: URL(string: "https://\(host)")!, session: VerificationURLProtocol.session())
        let tool = ReadWebPageTool(crawlClient: crawl)
        #expect(tool.name == "read_web_page" && tool.description.contains("readable text"))
        #expect(try await tool.execute(urlString: "https://docs.example/page") == "# Doc\nURL: https://docs.example/page\n\n## Body")
        #expect(try await tool.call(argumentsJSON: #"{"url":"https://docs.example/page"}"#).hasPrefix("# Doc\n"))
        #expect(try await ReadWebPageTool(router: tool.router).execute(urlString: "https://docs.example/page").hasSuffix("## Body"))
        await #expect(throws: SearchError.invalidURL(urlString: "")) { _ = try await tool.execute(urlString: "") }
        await #expect(throws: SearchError.invalidURL(urlString: "file:///etc/passwd")) { _ = try await tool.execute(urlString: "file:///etc/passwd") }
        await #expect(throws: SearchError.extraction(reason: "read_web_page requires a 'url' string parameter.")) {
            _ = try await tool.call(argumentsJSON: #"{"link":"https://docs.example"}"#)
        }
    }

    @Test("AgentReachTool resolves channel/action, formats results and reports errors")
    func agentReachTool() async throws {
        let github = StubReachBackend(name: "github-api", items: [reachItem("swift")])
        let web = StubReachBackend(name: "public-web", items: [ReachItem(id: "w", title: "Web", url: URL(string: "https://example.com")!, text: "", channel: .web, backend: "public-web")])
        let tool = AgentReachTool(client: AgentReachClient(customBackends: [github, web]))
        #expect(tool.name == "agent_reach" && tool.description.contains("Read-only"))
        let output = try await tool.execute(target: "https://github.com/apple/swift")
        #expect(output == """
        # GitHub (read) via github-api

        [1] swift
        URL: https://github.com/apple/swift
        Author: octo
        body of swift
        Comments (2):
        - anonymous: nice
        - ann: agreed
        """)
        #expect(try await tool.execute(channel: "  ", action: "search", target: "plain words") == "# Web (search) via public-web\n\n[1] Web\nURL: https://example.com")
        #expect(try await tool.execute(channel: "gh", action: "SEARCH", target: "swift", limit: 9, language: "en").hasPrefix("# GitHub (search)"))
        #expect(await github.requests.last?.limit == 9)
        #expect(await github.requests.last?.language == "en")
        let unsupported = try await tool.execute(channel: "github", action: "hot", target: "x")
        #expect(unsupported == "Channel: GitHub (hot)\nStatus: ERROR [BAD_INPUT]\nMessage: Channel 'github' does not support action 'hot'.\nHint: Supported actions: search, read.")
        await #expect(throws: SearchError.extraction(reason: "Unknown channel 'myspace'.")) { _ = try await tool.execute(channel: "myspace", target: "x") }
        await #expect(throws: SearchError.extraction(reason: "Unknown action 'explode'.")) { _ = try await tool.execute(action: "explode", target: "x") }

        #expect(try await tool.call(argumentsJSON: #"{"url":"https://github.com/apple/swift"}"#).hasPrefix("# GitHub (read)"))
        #expect(try await tool.call(argumentsJSON: #"{"query":"plain words"}"#).hasPrefix("# Web (search)"))
        #expect(try await tool.call(argumentsJSON: #"{"target":"swift","channel":"github","action":"search","limit":2}"#).hasPrefix("# GitHub (search)"))
        await #expect(throws: SearchError.extraction(reason: "agent_reach requires a 'target' (URL, query, or ID) parameter.")) {
            _ = try await tool.call(argumentsJSON: #"{"channel":"github"}"#)
        }
        #expect(await AgentReachTool(configuration: ReachConfiguration(timeout: 3)).client.configuration.timeout == 3)
        #expect(AgentReachTool.formatResult(.failure(channel: .web, action: .read, error: ReachError(code: .timeout, message: "slow")))
            == "Channel: Web (read)\nStatus: ERROR [TIMEOUT]\nMessage: slow")
        #expect(AgentReachTool.formatResult(ReachResult(ok: true, channel: .web, action: .read)) == "# Web (read) via unknown")
    }

    @Test("Tool protocol exposes every bundled tool polymorphically with unique names")
    func toolProtocol() {
        let tools: [any VerificationSearchTool] = [WebSearchTool(client: VerificationStubEngine()), ReadWebPageTool(), ResearchTool(searchEngine: VerificationStubEngine()), AgentReachTool()]
        #expect(tools.map(\.name) == ["web_search", "read_web_page", "deep_research", "agent_reach"])
        #expect(tools.allSatisfy { !$0.description.isEmpty })
    }

    @Test("Tool argument structs store values and round-trip through Codable")
    func argumentModels() throws {
        let search = try JSONDecoder().decode(WebSearchArguments.self, from: JSONEncoder().encode(WebSearchArguments(query: "q", maxResults: 3)))
        #expect(search.query == "q" && search.maxResults == 3 && WebSearchArguments(query: "q").maxResults == nil)
        let read = try JSONDecoder().decode(ReadWebPageArguments.self, from: JSONEncoder().encode(ReadWebPageArguments(url: "https://a.example")))
        #expect(read.url == "https://a.example")
        let research = try JSONDecoder().decode(ResearchArguments.self, from: JSONEncoder().encode(ResearchArguments(topic: "t", maxRounds: 2, maxDocuments: 4)))
        #expect(research.topic == "t" && research.maxRounds == 2 && research.maxDocuments == 4)
        #expect(ResearchArguments(topic: "t").maxRounds == nil && ResearchArguments(topic: "t").maxDocuments == nil)
        let reach = try JSONDecoder().decode(AgentReachArguments.self, from: JSONEncoder().encode(
            AgentReachArguments(channel: "github", action: "search", target: "swift", limit: 2, language: "en")))
        #expect(reach.channel == "github" && reach.action == "search" && reach.target == "swift" && reach.limit == 2 && reach.language == "en")
        let defaults = AgentReachArguments(target: "x")
        #expect(defaults.channel == nil && defaults.action == "read" && defaults.limit == nil && defaults.language == nil)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WebSearchArguments.self, from: Data("{}".utf8)) }
    }

    #if canImport(FoundationModels)
    @Test("FoundationModels Generable arguments round-trip through GeneratedContent and drive Tool.call(arguments:)")
    func foundationModelsBridge() async throws {
        let search = try WebSearchArguments(WebSearchArguments(query: "q", maxResults: 2).generatedContent)
        #expect(search.query == "q" && search.maxResults == 2)
        let read = try ReadWebPageArguments(ReadWebPageArguments(url: "https://a.example").generatedContent)
        #expect(read.url == "https://a.example")
        let research = try ResearchArguments(ResearchArguments(topic: "t", maxRounds: 1, maxDocuments: 2).generatedContent)
        #expect(research.topic == "t" && research.maxRounds == 1 && research.maxDocuments == 2)
        let reach = try AgentReachArguments(AgentReachArguments(channel: "github", action: "search", target: "swift", limit: 2, language: "en").generatedContent)
        #expect(reach.channel == "github" && reach.action == "search" && reach.target == "swift" && reach.limit == 2 && reach.language == "en")
        #expect(!String(describing: WebSearchArguments.generationSchema).isEmpty)
        #expect(!String(describing: ReadWebPageArguments.generationSchema).isEmpty)
        #expect(!String(describing: ResearchArguments.generationSchema).isEmpty)
        #expect(!String(describing: AgentReachArguments.generationSchema).isEmpty)

        let partialSearch = try WebSearchArguments.PartiallyGenerated(WebSearchArguments(query: "partial").generatedContent)
        #expect(partialSearch.query == "partial" && partialSearch.maxResults == nil)
        let partialRead = try ReadWebPageArguments.PartiallyGenerated(ReadWebPageArguments(url: "u").generatedContent)
        #expect(partialRead.url == "u")
        let partialResearch = try ResearchArguments.PartiallyGenerated(ResearchArguments(topic: "t", maxRounds: 3).generatedContent)
        #expect(partialResearch.topic == "t" && partialResearch.maxRounds == 3 && partialResearch.maxDocuments == nil)
        let partialReach = try AgentReachArguments.PartiallyGenerated(AgentReachArguments(channel: "web", target: "x", limit: 1).generatedContent)
        #expect(partialReach.channel == "web" && partialReach.action == "read" && partialReach.target == "x" && partialReach.limit == 1 && partialReach.language == nil)

        let searchTool = WebSearchTool(client: VerificationStubEngine(results: [verificationResult("a"), verificationResult("b")]))
        let searchOutput: WebSearchTool.Output = try await searchTool.call(arguments: WebSearchTool.Arguments(query: "q", maxResults: 1))
        #expect(searchOutput == "[1] Title\nURL: https://example.com/a\nSnippet: snippet")
        let reachTool = AgentReachTool(client: AgentReachClient(customBackends: [StubReachBackend(name: "github-api", items: [reachItem("swift")])]))
        let reachOutput: AgentReachTool.Output = try await reachTool.call(arguments: AgentReachTool.Arguments(channel: "github", action: "search", target: "swift"))
        #expect(reachOutput.hasPrefix("# GitHub (search) via github-api"))
        await #expect(throws: SearchError.invalidURL(urlString: "")) {
            let _: ReadWebPageTool.Output = try await ReadWebPageTool().call(arguments: ReadWebPageTool.Arguments(url: ""))
        }
        let researchTool = ResearchTool(searchEngine: VerificationStubEngine(), options: .fast)
        let researchOutput: ResearchTool.Output = try await researchTool.call(arguments: ResearchTool.Arguments(topic: "empty topic"))
        #expect(researchOutput.hasPrefix("# Research Report: empty topic\n\n## Summary\nNo sources retrieved."))
    }
    #endif
}
