# ArchonSearch verification report

- Product / target: `ArchonSearch` (tests: `ArchonSearchTests`)
- Base commit: `4b24fe25ff85d85d7c2a944bd361dc5407a48301`
- Branch: `devin/verification-archonsearch-4b24fe25`
- Toolchain: `/Applications/Xcode-27.0-RC.app/Contents/Developer`; host macOS 26.6.2 (25G83); tests executed on the iOS 27 Simulator (iPhone 17).

## Purpose of the product

`ArchonSearch` is the retrieval layer of ArchonKit: on-device and remote web search (local index, SearXNG, Crawl4AI, composite engine registry), page reading and article extraction, crawling (frontier queue, robots rules, stealth scraper), ranking and context packing (reranker, passage chunker, citation graph, AI context packer), multi-round research, monitors, Agent Reach channels, model-facing tools, and SwiftUI components. All networked paths are gated by the ArchonCore network policy (Zero Cloud Mode, public-URL checks).

## Result summary

| Item | Value |
|---|---|
| Public symbols inventoried (symbol graph, non-synthesized) | 1,136 |
| Symbols mapped to at least one asserting test | 1,120 |
| Symbols not covered (listed below with reasons) | 16 |
| Tests added | 125 (`@Test` functions in 7 new files, plus 1 support file) |
| Tests in target after this audit | 289 executed on iOS Simulator (164 before) |
| Final run | 288 passed, 1 failed (pre-existing, environment-dependent; see limitations) |
| Product bugs fixed | 11 |

Status is **partial**, not exhaustive: 16 symbols have no behavioural test, the symbol-to-test mapping is partly heuristic (see methodology), and one pre-existing test is non-deterministic on this simulator.

## Methodology

### Inventory

1. Built the target, then extracted the symbol graph with `swift symbolgraph-extract -module-name ArchonSearch -minimum-access-level public` against the debug build products (an extra `-Xcc -fmodule-map-file=.build/checkouts/GRDB.swift/Sources/CSQLite/module.modulemap` was required for GRDB's `CSQLite`).
2. Kept every symbol with a source location inside `Sources/ArchonSearch`, dropping compiler-synthesized members (e.g. derived `==`, `hash(into:)`, `Codable` witnesses without source). Result: 1,136 symbols (types, protocols, initializers, methods, properties, enum cases, type aliases).
3. Source scan: a regex over `Sources/ArchonSearch` finds 1,045 lines starting with a `public` declaration. The symbol graph is larger because enum cases and protocol requirements carry no `public` keyword. The two were compared in aggregate only, not reconciled symbol by symbol; the symbol graph is the inventory of record.

### Mapping

A script matched each symbol to test functions in `Tests/ArchonSearchTests` whose body references the symbol (member name for properties/cases, base name plus argument labels for functions/initializers, type name for types), scoped to tests that also reference the owning type. Six symbols (marked `*` in the appendix) are mapped by hand because they are asserted only through whole-value equality or encoding.

Honest limits of this mapping:

- It proves a test *references* the symbol inside a test containing `#expect`/`#require` assertions; it does not prove mechanically that each individual reference is the subject of an assertion. The 125 new tests were written so each referenced value is compared to a concrete expected value, but the 164 pre-existing tests were not re-audited line by line.
- Name-based matching can over-count common member names (`id`, `url`, `title`) when a test uses two types sharing a member name.

### External I/O replaced in tests

Only I/O outside the product is replaced; every ArchonSearch type runs its real implementation.

| Test double | Replaces | Defined in |
|---|---|---|
| `VerificationURLProtocol` | HTTP transport (`URLSession` protocol class, keyed by host) | `VerificationSupport.swift` |
| `VerificationStubEngine` | A third-party search backend behind the public `SearchEngine` protocol | `VerificationSupport.swift` |
| `StubReachBackend` | A remote platform behind the public Agent Reach backend protocol | `VerificationReachAndToolsTests.swift` |
| `LengthSimilarity` | The embedding model behind the public `SemanticSimilarity` protocol | `VerificationGapCoverageTests.swift` |

## Commands and evidence

All commands were run in this session with `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer`.

| Command | Result |
|---|---|
| `swift build --target ArchonSearch` | `Build complete!` |
| `swift build --target ArchonSearchTests` | `Build complete!` |
| Direct execution of the macOS `ArchonSearchTests` `.xctest` bundle | Cannot load: `Symbol not found: _$s16FoundationModels9GenerablePAAE20promptRepresentationAA6PromptVvg` (host is macOS 26, bundle targets macOS 27) |
| `xcodebuild test -skipMacroValidation -scheme ArchonSearchScratch -destination 'platform=iOS Simulator,id=<iPhone 17, iOS 27>'` | see runs below |

The simulator run uses a scratch Swift package outside the repository whose `Sources/ArchonCore`, `Sources/ArchonSearch` and `Tests/ArchonSearchTests` are symlinks to this checkout and which pins GRDB 6.29.3. It compiles the same sources with the same `StrictConcurrency` setting; nothing from it is committed. This is not the repository's own `Package.swift`, so target-level settings other than those are not exercised.

| Run | Tests | Outcome |
|---|---|---|
| Baseline (base commit, existing tests only) | 164 in 29 suites | 1 failure: `EmbeddingRerankTests.languageCodeRegions()` |
| New tests against unfixed sources | 280 in 48 suites | 16 issues in 7 tests (6 new tests exposing the bugs below, plus `languageCodeRegions()`) |
| After fixes | 280 in 48 suites | all passed |
| Final (after gap-coverage tests) | 289 in 49 suites | 288 passed; 1 issue: `EmbeddingRerankTests.languageCodeRegions()` |

## Bugs fixed

Six fixes have a recorded failing expectation from the "unfixed sources" run. The other four (marked "by inspection") guard traps or a non-terminating loop; their pre-fix behaviour was established from the source, and I did not keep a pre-fix crash log for them.

| # | File | Reproducing test | Expected | Actual before fix | Fix |
|---|---|---|---|---|---|
| 1 | `Tools/AgentReachTool.swift` | `VerificationReachAndToolsTests` "AgentReachTool resolves channel/action, formats results and reports errors" | Tool output lists comment text | Comment lines rendered as `GRDB.SQL(elements: ...)` because the interpolation closure was inferred as GRDB's `SQL` | Annotate the closure `-> String` |
| 2 | `Router/RetrievalRouter.swift` (by inspection) | covered by router read tests | Same as 1 | Same closure pattern as 1 | Same annotation |
| 3 | `SearchEngine/SearchEngineRegistry.swift` | `VerificationSearchProviderTests.dedupe` | `dedupe(limit: 0)` and negative limits return `[]` | Returned one result | `guard limit > 0 else { return [] }` |
| 4 | `SearXNG/SearXNGClient.swift` | `VerificationNetworkedPipelineTests.zeroCloud` | No request under Zero Cloud Mode; `checkHealth()` is `false` | Health probe sent requests to the remote host | Call `ensureNetworkAllowed()` first |
| 5 | `Crawl4AI/Crawl4AIClient.swift` | `VerificationNetworkedPipelineTests.health` (Crawl4AI suite) | Same as 4 | Same as 4 | Same as 4 |
| 6 | `Tools/ResearchTool.swift` | `VerificationOrchestrationTests.researchTool` | `maxRounds` / `maxDocuments` arguments change the run | Arguments were ignored | Build per-call options, clamped to 1...10 and 1...50 |
| 7 | `Search/ArchonSearch+Search.swift` | `VerificationSchedulerAndContextTests.snippetBound` | Snippet length <= `maxSnippetCharacters` | Long first paragraphs exceeded the bound | Truncate with `prefix` on both the native and Crawl4AI paths |
| 8 | `FrontierScheduler/FrontierQueueActor.swift` | `VerificationSchedulerAndContextTests.legacyDequeueDrainsLargeQueue` | Every pending node is eventually dequeued | Only the first 50 fetched nodes were scanned, so later pending nodes starved | Fetch by pending-status predicate, no fetch limit |
| 9 | `Search/LocalSearchIndex.swift` (by inspection) | `VerificationSearchProviderTests.localIndexRebuildDuplicateIDs` | Last document wins for a duplicate id | `Dictionary(uniqueKeysWithValues:)` traps on duplicate keys | `Dictionary(_:uniquingKeysWith:)` |
| 10 | `Research/ResearchCoordinator.swift`, `Search/PassageChunker.swift` (by inspection) | `VerificationOrchestrationTests.researchZeroRounds`, `VerificationSchedulerAndContextTests.passageChunkerDegenerateLimit` | A public mutable limit set below 1 behaves as 1 | `1...maxRounds` is an invalid range; chunking with a non-positive size cannot advance | Clamp the effective value with `max(1, ...)` |
| 11 | `StealthScraper/StealthWebView.swift` | ArchonVision/macOS 27 OCR evidence and source inspection | Web-page OCR works on macOS 27 | The same legacy accurate revision-3 `VNRecognizeTextRequest` regression could return zero text | Try accurate OCR on macOS with fast fallback; use accurate modern OCR elsewhere |

Note on fix 8: the predicate fetch loads all pending nodes instead of 50. That is correct but costs more per dequeue on very large queues; a sorted, limited fetch would be a follow-up optimisation.

## Edge cases proven

- **Boundary / limits**: zero and negative limits (dedupe, local index search, passage size, research rounds), clamped option ranges (embedding rerank weights, tool overrides), snippet bounds, queues larger than one fetch batch, empty inputs to packer, chunker and citation graph.
- **Invalid input / errors**: every `SearchError` case, blank queries, non-public and malformed URLs, HTTP error statuses and undecodable bodies for SearXNG and Crawl4AI, unknown Agent Reach channels/actions, robots.txt fetch failure (fails closed).
- **State / lifecycle**: local index add/remove/rebuild/persistence, frontier node status, priority and retry transitions, robots rule caching, monitor start/stop, registry registration and fallback order.
- **Concurrency / cancellation**: per-read timeout in `RetrievalRouter`, actor-isolated queue and registry access from concurrent tasks. Task cancellation is asserted (`CancellationError`) in `VerificationCoreModelsTests`, `VerificationNetworkedPipelineTests` and `VerificationOrchestrationTests`; cancellation in the middle of a real network transfer is not covered because transport is stubbed.
- **Policy / cross-product (ArchonCore)**: Zero Cloud Mode blocks search, health, reading, scraping, research and reach facades before any request is recorded by the URL protocol.

## Limitations

1. **macOS execution is not possible on this VM.** The package targets macOS 27; the host is macOS 26.6.2 and the test bundle fails to load on a missing `FoundationModels` symbol. All runtime evidence is from the iOS 27 Simulator. macOS-only branches (`NSImage`, AppKit paths) are compiled but not executed.
2. **`EmbeddingRerankTests.languageCodeRegions()` (pre-existing) is non-deterministic here.** It compares `NaturalLanguageSimilarity(languageCode: "en-US").isAvailable` with the default instance. A temporary probe (not committed) showed the first `NLEmbedding` availability query in a process can return `false` and later ones `true`. It failed in the baseline run and the final run and passed in the intermediate run. It was left unchanged: this is simulator asset loading, not product logic I could verify as wrong.
3. **WebKit-driven paths.** `StealthScraper` and `ReadabilityWebKitBridge` are tested up to the policy boundary (URL validation, Zero Cloud Mode, configuration, output limits). Their `WKNavigationDelegate` callbacks and `PlatformImage` snapshots need a live WebKit content process and real page loads, and are not covered.
4. **SwiftUI views.** `ArchonChatView`, `CitationBadgeView` and `SearchComposerView` are constructed and their stored configuration asserted; `body` is not evaluated in a UI host.
5. **FoundationModels bridges** are tested for their schema/argument contracts only; no on-device model generation is run.
6. **No live network.** SearXNG, Crawl4AI, DuckDuckGo discovery and Agent Reach platforms are exercised against recorded-style stub responses, so real server compatibility is not proven.
7. **SwiftData macro members** (`persistentBackingData`, `init(backingData:)`) are covered only indirectly through in-memory `ModelContainer` tests.

## API coverage matrix

### Coverage matrix by source file

| Source file | Public symbols | Mapped to asserting tests | Test files |
|---|---:|---:|---|
| `Agent/ArchonSearch+Agent.swift` | 1 | 1 | ArchonSearchFeaturesTests |
| `Agent/ArchonSearchAgentTools.swift` | 3 | 3 | AgentSearchToolsTests, AgentReachTests |
| `Agent/ListBuildingOutput.swift` | 5 | 5 | VerificationCoreModelsTests |
| `ArchonSemanticCore/ArchonSemanticCore.swift` | 14 | 14 | VerificationCoreModelsTests, ArchonSearchTests, VerificationGapCoverageTests |
| `Contents/ArchonSearch+Contents.swift` | 2 | 2 | ArchonSearchFeaturesTests |
| `Contents/CleanArticle.swift` | 18 | 18 | VerificationSchedulerAndContextTests, ArticleExtractionTests, VerificationNetworkedPipelineTests, Group4SearchHardeningTests |
| `Contents/ContentsResult.swift` | 8 | 8 | VerificationCoreModelsTests, VerificationGapCoverageTests, ExtendedSearchTests |
| `Core/ArchonSearchConfiguration.swift` | 16 | 16 | VerificationCoreModelsTests, Group4SearchHardeningTests, ArchonSearchEdgeCasesTests, CoreModelsPersistenceTests |
| `Core/ArchonSearchSettings.swift` | 26 | 26 | VerificationGapCoverageTests |
| `Core/SearchDiagnostics.swift` | 15 | 15 | VerificationCoreModelsTests, CoreModelsPersistenceTests, ArchonSearchEdgeCasesTests |
| `Core/SearchError.swift` | 19 | 19 | VerificationCoreModelsTests, VerificationReachAndToolsTests, ArchonSearchEdgeCasesTests, VerificationSearchProviderTests |
| `Crawl4AI/Crawl4AIClient.swift` | 6 | 6 | VerificationNetworkedPipelineTests, Crawl4AIAdapterTests, VerificationReachAndToolsTests, VerificationOrchestrationTests |
| `Crawl4AI/Crawl4AIRequest.swift` | 10 | 10 | VerificationNetworkedPipelineTests, Crawl4AIAdapterTests |
| `Crawl4AI/Crawl4AIResponse.swift` | 15 | 15 | VerificationNetworkedPipelineTests |
| `Crawl4AI/CrawlOptions.swift` | 8 | 8 | VerificationNetworkedPipelineTests, Crawl4AIAdapterTests |
| `DeepSearch/ArchonSearch+DeepSearch.swift` | 1 | 1 | ArchonSearchFeaturesTests |
| `DeepSearch/DeepResearchStep.swift` | 5 | 5 | VerificationCoreModelsTests |
| `DeepSearch/DeepSearchOutput.swift` | 7 | 7 | VerificationCoreModelsTests |
| `DiscoveryEngine/DiscoveryEngine.swift` | 9 | 9 | VerificationSearchProviderTests, VerificationSchedulerAndContextTests, ArchonSearchFeaturesTests, ArchonSearchTests |
| `DiscoveryEngine/SocialPlatform.swift` | 15 | 15 | SocialDiscoveryTests, AgentReachTests, VerificationReachAndToolsTests, VerificationSchedulerAndContextTests |
| `Facade/ArchonSearchClient.swift` | 20 | 20 | VerificationOrchestrationTests, VerificationReachAndToolsTests, ArchonSearchClientTests, OnDeviceSearchTests |
| `FeatureSupport/LivecrawlPolicy.swift` | 3 | 3 | ExtendedSearchTests, VerificationSchedulerAndContextTests |
| `FrontierScheduler/CrawlNode.swift` | 23 | 21 | VerificationSchedulerAndContextTests, CrawlScheduleTests, ArchonSearchTests, FrontierRobotsTests |
| `FrontierScheduler/CrawlScheduleOptions.swift` | 24 | 24 | VerificationSchedulerAndContextTests, CrawlScheduleTests |
| `FrontierScheduler/FrontierQueueActor+Persistence.swift` | 4 | 4 | ArchonSearchTests, CrawlScheduleTests, VerificationSchedulerAndContextTests |
| `FrontierScheduler/FrontierQueueActor.swift` | 11 | 11 | CrawlScheduleTests, ArchonSearchTests, VerificationSchedulerAndContextTests, FrontierRobotsTests |
| `FrontierScheduler/MinHashDeduplicator.swift` | 3 | 3 | ArchonSearchEdgeCasesTests, ArchonSearchTests |
| `FrontierScheduler/QueueNodeInfo.swift` | 10 | 10 | VerificationSchedulerAndContextTests |
| `FrontierScheduler/RobotsParser.swift` | 9 | 9 | FrontierRobotsTests, VerificationGapCoverageTests, VerificationSchedulerAndContextTests, ArchonSearchTests |
| `FrontierScheduler/ScrapedPage.swift` | 11 | 9 | VerificationSchedulerAndContextTests, ArchonSearchTests, CrawlScheduleTests, VerificationGapCoverageTests |
| `Grounding/AIContextPack.swift` | 24 | 24 | VerificationSchedulerAndContextTests, AIContextQualityTests, VerificationOrchestrationTests |
| `Grounding/CitationGraph.swift` | 13 | 13 | GroundingAndResearchTests, AIContextQualityTests, VerificationGapCoverageTests, Group4SearchHardeningTests |
| `Grounding/ContextBuilder.swift` | 9 | 9 | GroundingAndResearchTests, AnswerQualityEvalTests, VerificationGapCoverageTests, AIContextQualityTests |
| `Models/Citation.swift` | 14 | 14 | VerificationSchedulerAndContextTests, VerificationCoreModelsTests, VerificationOrchestrationTests, CoreModelsPersistenceTests |
| `Models/ResearchOutput.swift` | 11 | 11 | VerificationCoreModelsTests |
| `Models/ResearchReport.swift` | 14 | 14 | VerificationCoreModelsTests, VerificationGapCoverageTests, CoreModelsPersistenceTests |
| `Models/ScrapedPageData.swift` | 4 | 4 | VerificationCoreModelsTests, ArchonSearchTests |
| `Models/SearchResult.swift` | 17 | 17 | VerificationCoreModelsTests, OnDeviceSearchEngineTests, AIContextQualityTests, VerificationSearchProviderTests |
| `Models/Source.swift` | 14 | 14 | VerificationSchedulerAndContextTests, AIContextQualityTests, VerificationCoreModelsTests, VerificationOrchestrationTests |
| `Models/SourcePassage.swift` | 7 | 7 | VerificationSchedulerAndContextTests, AIContextQualityTests, VerificationCoreModelsTests, CoreModelsPersistenceTests |
| `Models/WebDocument.swift` | 9 | 9 | VerificationSchedulerAndContextTests, VerificationCoreModelsTests, Crawl4AIAdapterTests, CoreModelsPersistenceTests |
| `Monitor/ArchonSearch+Monitor.swift` | 1 | 1 | VerificationOrchestrationTests, ArchonSearchFeaturesTests |
| `Monitor/ArchonSearchMonitor.swift` | 18 | 18 | VerificationOrchestrationTests, ArchonSearchFeaturesTests, VerificationCoreModelsTests, ExtendedSearchTests |
| `NativeReader/ExtractedArticle.swift` | 9 | 9 | VerificationSchedulerAndContextTests |
| `NativeReader/NativeReader.swift` | 4 | 4 | VerificationNetworkedPipelineTests, NativeReaderAndRouterTests, Group4SearchHardeningTests |
| `NativeReader/ReadabilityWebKitBridge.swift` | 5 | 2 | VerificationNetworkedPipelineTests |
| `NativeReader/SwiftSoupArticleExtractor.swift` | 4 | 4 | NativeReaderAndRouterTests, VerificationSchedulerAndContextTests |
| `Orchestrator/ArchonSearch+Crawl.swift` | 1 | 1 | VerificationOrchestrationTests, ArchonSearchTests |
| `Orchestrator/ArchonSearch.swift` | 2 | 2 | AgentSearchToolsTests, VerificationOrchestrationTests, ArchonSearchTests, ExtendedSearchTests |
| `Persistence/SearchDatabase.swift` | 7 | 7 | VerificationSchedulerAndContextTests, VerificationOrchestrationTests, CoreModelsPersistenceTests |
| `Persistence/SearchRecords.swift` | 52 | 52 | VerificationSchedulerAndContextTests, VerificationGapCoverageTests |
| `Persistence/SearchRepositories.swift` | 31 | 31 | VerificationSchedulerAndContextTests, CoreModelsPersistenceTests |
| `Reach/AgentReach+ArchonSearch.swift` | 7 | 7 | VerificationReachAndToolsTests |
| `Reach/AgentReachClient.swift` | 16 | 16 | VerificationReachAndToolsTests, AgentReachTests |
| `Reach/ReachChannel.swift` | 47 | 47 | VerificationReachAndToolsTests, AgentReachTests |
| `Reach/ReachModels.swift` | 68 | 68 | VerificationReachAndToolsTests, AgentReachTests, LocalCLIBridgeProcessTests, VerificationGapCoverageTests |
| `Research/ResearchCoordinator.swift` | 8 | 8 | VerificationOrchestrationTests |
| `Research/ResearchOptions.swift` | 10 | 10 | VerificationCoreModelsTests, GroundingAndResearchTests, VerificationOrchestrationTests |
| `Router/ReaderOptions.swift` | 6 | 6 | NativeReaderAndRouterTests, VerificationCoreModelsTests, VerificationNetworkedPipelineTests, VerificationOrchestrationTests |
| `Router/RetrievalHealthReport.swift` | 8 | 8 | NativeReaderAndRouterTests, VerificationCoreModelsTests |
| `Router/RetrievalRouter.swift` | 5 | 5 | VerificationNetworkedPipelineTests, NativeReaderAndRouterTests, VerificationOrchestrationTests |
| `SearXNG/SearXNGClient.swift` | 6 | 6 | VerificationReachAndToolsTests, VerificationNetworkedPipelineTests, VerificationOrchestrationTests, SearXNGAdapterTests |
| `SearXNG/SearXNGRequest.swift` | 10 | 10 | VerificationGapCoverageTests, VerificationNetworkedPipelineTests, SearXNGAdapterTests |
| `SearXNG/SearXNGResponse.swift` | 22 | 22 | VerificationNetworkedPipelineTests, SearXNGAdapterTests |
| `Search/AnswerQualityEval.swift` | 22 | 21 | AnswerQualityEvalTests, VerificationGapCoverageTests |
| `Search/ArchonSearch+Search.swift` | 2 | 2 | VerificationSearchProviderTests, ArchonSearchEdgeCasesTests, VerificationReachAndToolsTests, ArchonSearchFeaturesTests |
| `Search/EmbeddingRerankOptions.swift` | 8 | 8 | EmbeddingRerankTests, VerificationGapCoverageTests |
| `Search/LocalSearchIndex.swift` | 29 | 29 | VerificationSearchProviderTests, ArchonSearchEdgeCasesTests, ArchonSearchFeaturesTests, VerificationGapCoverageTests |
| `Search/PassageChunker.swift` | 12 | 12 | VerificationSchedulerAndContextTests, AIContextQualityTests, VerificationGapCoverageTests |
| `Search/ResultReranker.swift` | 7 | 7 | EmbeddingRerankTests, SearchRankingTests, VerificationGapCoverageTests, VerificationSchedulerAndContextTests |
| `Search/SearchHostAuthority.swift` | 10 | 10 | VerificationGapCoverageTests, AIContextQualityTests, VerificationCoreModelsTests |
| `Search/SearchProvider.swift` | 30 | 30 | VerificationSearchProviderTests, ArchonSearchFeaturesTests, Group4SearchHardeningTests, VerificationGapCoverageTests |
| `Search/SearchQueryRewriter.swift` | 3 | 3 | SearchRankingTests |
| `Search/SearchRankingOptions.swift` | 9 | 9 | VerificationSchedulerAndContextTests, VerificationOrchestrationTests, EmbeddingRerankTests, SearchRankingTests |
| `Search/SemanticSimilarity.swift` | 7 | 7 | EmbeddingRerankTests, SearchRankingTests, VerificationGapCoverageTests |
| `SearchEngine/CompositeSearchEngine.swift` | 6 | 6 | VerificationSearchProviderTests, OnDeviceSearchEngineTests, OnDeviceSearchTests, VerificationGapCoverageTests |
| `SearchEngine/DuckDuckGoSearchEngine.swift` | 4 | 4 | OnDeviceSearchEngineTests, VerificationReachAndToolsTests, OnDeviceSearchTests |
| `SearchEngine/SearchEngine.swift` | 4 | 4 | VerificationSearchProviderTests, OnDeviceSearchEngineTests, VerificationNetworkedPipelineTests, OnDeviceSearchTests |
| `SearchEngine/SearchEngineRegistry.swift` | 7 | 7 | VerificationSearchProviderTests, SearchRankingTests |
| `StealthScraper/StealthHeaders.swift` | 3 | 3 | ExtendedSearchTests, ArchonSearchTests |
| `StealthScraper/StealthWebView.swift` | 31 | 26 | VerificationSchedulerAndContextTests, ArchonSearchTests, ArchonSearchFeaturesTests, ExtendedSearchTests |
| `Tools/AgentReachTool.swift` | 28 | 28 | VerificationReachAndToolsTests, AgentReachTests, LocalCLIBridgeProcessTests |
| `Tools/ReadWebPageTool.swift` | 20 | 20 | VerificationReachAndToolsTests, GroundingAndResearchTests, LocalCLIBridgeProcessTests |
| `Tools/ResearchTool.swift` | 25 | 25 | VerificationReachAndToolsTests, VerificationOrchestrationTests, OnDeviceSearchTests, LocalCLIBridgeProcessTests |
| `Tools/Tool.swift` | 4 | 4 | VerificationReachAndToolsTests, GroundingAndResearchTests |
| `Tools/WebSearchTool.swift` | 23 | 23 | VerificationReachAndToolsTests, GroundingAndResearchTests, OnDeviceSearchTests, LocalCLIBridgeProcessTests |
| `UI/ArchonChatMessage.swift` | 10 | 10 | VerificationOrchestrationTests, ArchonSearchClientTests |
| `UI/ArchonChatView.swift` | 5 | 4 | VerificationOrchestrationTests |
| `UI/ArchonChatViewModel.swift` | 8 | 8 | VerificationOrchestrationTests, ArchonSearchClientTests |
| `UI/CitationBadgeView.swift` | 4 | 3 | VerificationOrchestrationTests |
| `UI/SearchComposerView.swift` | 11 | 10 | VerificationOrchestrationTests, ArchonSearchClientTests |
| **Total** | **1136** | **1120** | |

### Symbols without a mapped behavioural test

| Kind | Symbol | Source | Reason |
|---|---|---|---|
| property | `CrawlNode.persistentBackingData` | `FrontierScheduler/CrawlNode.swift:14` | Generated by the SwiftData `@Model` macro; exercised only indirectly through the in-memory `ModelContainer` queue tests. |
| init | `CrawlNode.init(backingData:)` | `FrontierScheduler/CrawlNode.swift:14` | Generated by the SwiftData `@Model` macro; exercised only indirectly through the in-memory `ModelContainer` queue tests. |
| property | `ScrapedPage.persistentBackingData` | `FrontierScheduler/ScrapedPage.swift:7` | Generated by the SwiftData `@Model` macro; exercised only indirectly through the in-memory `ModelContainer` queue tests. |
| init | `ScrapedPage.init(backingData:)` | `FrontierScheduler/ScrapedPage.swift:7` | Generated by the SwiftData `@Model` macro; exercised only indirectly through the in-memory `ModelContainer` queue tests. |
| method | `ReadabilityWebKitBridge.webView(_:didFinish:)` | `NativeReader/ReadabilityWebKitBridge.swift:79` | `WKNavigationDelegate` callback invoked by WebKit during a live page load; needs a WebKit content process and network (see limitations). |
| method | `ReadabilityWebKitBridge.webView(_:didFail:withError:)` | `NativeReader/ReadabilityWebKitBridge.swift:86` | `WKNavigationDelegate` callback invoked by WebKit during a live page load; needs a WebKit content process and network (see limitations). |
| method | `ReadabilityWebKitBridge.webView(_:didFailProvisionalNavigation:withError:)` | `NativeReader/ReadabilityWebKitBridge.swift:93` | `WKNavigationDelegate` callback invoked by WebKit during a live page load; needs a WebKit content process and network (see limitations). |
| property | `AnswerQualityEval.ranker` | `Search/AnswerQualityEval.swift:75` | Trivial stored property; not asserted. |
| typealias | `PlatformImage` | `StealthScraper/StealthWebView.swift:8` | Platform typealias (`UIImage`/`NSImage`); only reachable through a live WebKit snapshot. |
| method | `StealthScraper.webView(_:decidePolicyFor:decisionHandler:)` | `StealthScraper/StealthWebView.swift:282` | `WKNavigationDelegate` callback invoked by WebKit during a live page load; needs a WebKit content process and network (see limitations). |
| method | `StealthScraper.webView(_:didFinish:)` | `StealthScraper/StealthWebView.swift:296` | `WKNavigationDelegate` callback invoked by WebKit during a live page load; needs a WebKit content process and network (see limitations). |
| method | `StealthScraper.webView(_:didFail:withError:)` | `StealthScraper/StealthWebView.swift:302` | `WKNavigationDelegate` callback invoked by WebKit during a live page load; needs a WebKit content process and network (see limitations). |
| method | `StealthScraper.webView(_:didFailProvisionalNavigation:withError:)` | `StealthScraper/StealthWebView.swift:308` | `WKNavigationDelegate` callback invoked by WebKit during a live page load; needs a WebKit content process and network (see limitations). |
| property | `ArchonChatView.body` | `UI/ArchonChatView.swift:16` | SwiftUI `body`; no view-tree introspection is available without a UI host. |
| property | `CitationBadgeView.body` | `UI/CitationBadgeView.swift:13` | SwiftUI `body`; no view-tree introspection is available without a UI host. |
| property | `SearchComposerView.body` | `UI/SearchComposerView.swift:31` | SwiftUI `body`; no view-tree introspection is available without a UI host. |

### Tests added in this audit

| File | Function | Display name |
|---|---|---|
| `VerificationCoreModelsTests.swift` | `defaultConfiguration` | Default configuration is native-only with documented defaults |
| `VerificationCoreModelsTests.swift` | `onDeviceFactory` | onDevice factory never configures remote backends |
| `VerificationCoreModelsTests.swift` | `companionFactories` | localFirst and dockerCompanion honour custom and nil endpoints |
| `VerificationCoreModelsTests.swift` | `routingModeCases` | RoutingMode exposes exactly five stable raw values |
| `VerificationCoreModelsTests.swift` | `configurationCodable` | Configuration round-trips through Codable with every option customised |
| `VerificationCoreModelsTests.swift` | `configurationRejectsUnknownRoutingMode` | Decoding a configuration with an unknown routing mode fails |
| `VerificationCoreModelsTests.swift` | `readerOptions` | ReaderOptions defaults, mutation, Codable and Hashable |
| `VerificationCoreModelsTests.swift` | `researchOptionsClamping` | ResearchOptions clamps every bounded option |
| `VerificationCoreModelsTests.swift` | `everyCase` | Every SearchError case has a distinct prefixed description and round-trips |
| `VerificationCoreModelsTests.swift` | `associatedValues` | Associated values are surfaced in descriptions and affect equality |
| `VerificationCoreModelsTests.swift` | `diagnostics` | SearchDiagnostics defaults, legacy decoding and mutation counters |
| `VerificationCoreModelsTests.swift` | `semanticCoreError` | ArchonSemanticCoreError is described and thrown when no handler is injected |
| `VerificationCoreModelsTests.swift` | `searchResult` | SearchResult initialisers agree and derived properties prefer canonical/modified values |
| `VerificationCoreModelsTests.swift` | `source` | Source derives authority/domain, decodes legacy payloads and round-trips |
| `VerificationCoreModelsTests.swift` | `simpleModels` | SourcePassage, WebDocument, ScrapedPageData and ContentsResult store and round-trip fields |
| `VerificationCoreModelsTests.swift` | `citation` | Citation index parsing, legacy initialiser and optional metadata |
| `VerificationCoreModelsTests.swift` | `researchReport` | ResearchReport and Section defaults, identity and Codable |
| `VerificationCoreModelsTests.swift` | `genericOutputs` | Generic research outputs carry typed payloads through Codable |
| `VerificationCoreModelsTests.swift` | `healthReport` | RetrievalHealthReport health is the OR of both backends |
| `VerificationCoreModelsTests.swift` | `foundationEmbeddingSimilarity` | FoundationEmbedding cosine similarity handles identical, orthogonal and degenerate vectors |
| `VerificationCoreModelsTests.swift` | `structuredExtractionHandlerContract` | StructuredExtractionHandler receives source text, query and reflected type name |
| `VerificationCoreModelsTests.swift` | `matchCitations` | matchCitations cites only fields found in scraped pages, skipping short values |
| `VerificationCoreModelsTests.swift` | `extractRelevantContextBoundaries` | extractRelevantContext falls back to the source text and honours cancellation |
| `VerificationGapCoverageTests.swift` | `settingsStructs` | Nested settings structs expose documented defaults, store overrides and round-trip |
| `VerificationGapCoverageTests.swift` | `hostAuthority` | SearchHostAuthority tiers, weights and host classification |
| `VerificationGapCoverageTests.swift` | `embeddingOptions` | EmbeddingRerankOptions stores values, clamps weight and character budget |
| `VerificationGapCoverageTests.swift` | `rankWithSimilarity` | rankWithSimilarity reports semantic use and lets the scorer reorder keyword ties |
| `VerificationGapCoverageTests.swift` | `answerQuality` | AnswerQualityEval stores configuration, clamps maxFixtures and scores fixtures |
| `VerificationGapCoverageTests.swift` | `robotsRules` | RobotsParser.rules fetches, parses and caches robots.txt; failures fail closed |
| `VerificationGapCoverageTests.swift` | `foundationEmbeddingVector` | FoundationEmbedding.vector yields a comparable vector or the documented NSError |
| `VerificationGapCoverageTests.swift` | `remainingProperties` | Value models expose the remaining stored properties |
| `VerificationGapCoverageTests.swift` | `swiftDataSurface` | FrontierQueueActor exposes the injected container and SwiftData schema metadata |
| `VerificationNetworkedPipelineTests.swift` | `responseDecoding` | SearXNGResponse tolerates missing arrays and decodes infoboxes |
| `VerificationNetworkedPipelineTests.swift` | `requestURL` | SearXNGRequest clamps the page and builds the documented query string |
| `VerificationNetworkedPipelineTests.swift` | `clientSearch` | SearXNGClient maps results, drops malformed URLs and surfaces HTTP failures |
| `VerificationNetworkedPipelineTests.swift` | `health` | SearXNG health: /healthz, root fallback and total failure |
| `VerificationNetworkedPipelineTests.swift` | `zeroCloud` | Zero Cloud Mode blocks remote SearXNG search and health probes before any request |
| `VerificationNetworkedPipelineTests.swift` | `models` | Crawl4AIMarkdown decodes object and bare-string forms; response uses snake_case keys |
| `VerificationNetworkedPipelineTests.swift` | `requestModels` | CrawlOptions defaults flow into Crawl4AIRequest; explicit urls initialiser |
| `VerificationNetworkedPipelineTests.swift` | `crawlPayloadShapes` | crawl sends an authenticated JSON POST and maps single, array and envelope payloads |
| `VerificationNetworkedPipelineTests.swift` | `health` | Crawl4AI health probes /healthz then /schema, omits blank tokens, and obeys Zero Cloud Mode |
| `VerificationNetworkedPipelineTests.swift` | `nativeReaderStatic` | NativeReader returns the static extraction when the body is long enough |
| `VerificationNetworkedPipelineTests.swift` | `nativeReaderRealExtractor` | NativeReader extracts a real HTML article with the bundled extractor |
| `VerificationNetworkedPipelineTests.swift` | `readerPolicy` | NativeReader and the WebKit bridge reject non-public URLs and Zero Cloud Mode without I/O |
| `VerificationNetworkedPipelineTests.swift` | `routingModes` | RetrievalRouter dispatches each routing mode to the documented backend |
| `VerificationNetworkedPipelineTests.swift` | `routerTimeout` | RetrievalRouter enforces the per-read timeout and ignores non-positive timeouts |
| `VerificationNetworkedPipelineTests.swift` | `routerHealth` | RetrievalRouter health report reflects crawler availability |
| `VerificationNetworkedPipelineTests.swift` | `routerCancellation` | RetrievalRouter read honours cancellation |
| `VerificationOrchestrationTests.swift` | `researchHappyPath` | research gathers sources, builds sections and verified citations, and records diagnostics |
| `VerificationOrchestrationTests.swift` | `researchLimits` | research respects maxDocuments, per-call options and multiple rounds |
| `VerificationOrchestrationTests.swift` | `researchFailures` | research survives search and fetch failures and reports them in diagnostics |
| `VerificationOrchestrationTests.swift` | `researchZeroRounds` | research does not trap when maxRounds is forced below one after construction |
| `VerificationOrchestrationTests.swift` | `researchCancellation` | research stops promptly when its task is cancelled |
| `VerificationOrchestrationTests.swift` | `convenienceInitialisers` | Convenience initialisers wire the SearXNG client and router into the coordinator |
| `VerificationOrchestrationTests.swift` | `researchTool` | ResearchTool renders the report and honours maxRounds/maxDocuments overrides |
| `VerificationOrchestrationTests.swift` | `defaults` | Default client is on-device and reports health without touching the network |
| `VerificationOrchestrationTests.swift` | `zeroCloudFacade` | Every networked facade call fails closed under Zero Cloud Mode |
| `VerificationOrchestrationTests.swift` | `compositeUnderZeroCloud` | A SearXNG-configured client composes SearXNG with the DuckDuckGo fallback and keeps both blocked |
| `VerificationOrchestrationTests.swift` | `searchAnswer` | SearchAnswer stores every field and defaults the optional ones |
| `VerificationOrchestrationTests.swift` | `configurationSanitised` | Configuration is sanitised: cadence, result limit and webhook URL |
| `VerificationOrchestrationTests.swift` | `lifecycle` | Monitor emits only new results, then finishes its stream on stop |
| `VerificationOrchestrationTests.swift` | `failureEvents` | Monitor reports search failures as empty events and Event round-trips |
| `VerificationOrchestrationTests.swift` | `composerMode` | SearchComposerMode cases, raw values and identity |
| `VerificationOrchestrationTests.swift` | `chatMessage` | ArchonChatMessage defaults, roles and hashing |
| `VerificationOrchestrationTests.swift` | `viewModelBlankInput` | View model ignores blank input and starts idle |
| `VerificationOrchestrationTests.swift` | `viewModelStandardFailure` | Standard mode surfaces a search failure as an assistant error message |
| `VerificationOrchestrationTests.swift` | `viewModelDeepResearch` | Deep research mode appends the report summary and clears earlier errors |
| `VerificationOrchestrationTests.swift` | `viewsRender` | SwiftUI views build and lay out inside a hosting controller |
| `VerificationReachAndToolsTests.swift` | `channelMetadata` | ReachChannel metadata is complete and internally consistent for all 14 channels |
| `VerificationReachAndToolsTests.swift` | `identifiers` | Channel and action identifiers accept aliases and reject unknown input |
| `VerificationReachAndToolsTests.swift` | `errors` | ReachErrorCode wire values and ReachError descriptions |
| `VerificationReachAndToolsTests.swift` | `requestsAndResults` | ReachRequest clamps limit; configuration defaults; results and items round-trip |
| `VerificationReachAndToolsTests.swift` | `readRoutesByDomain` | read(url:) resolves the channel and uses the first backend that returns items |
| `VerificationReachAndToolsTests.swift` | `fallbackPolicy` | Recoverable backend errors fall through; terminal errors stop the pipeline |
| `VerificationReachAndToolsTests.swift` | `unsupportedAction` | Unsupported actions are rejected with a hint before any backend runs |
| `VerificationReachAndToolsTests.swift` | `preferredBackend` | preferredBackend selects a custom backend and blank values fall back to the default pipeline |
| `VerificationReachAndToolsTests.swift` | `multiPlatformSearch` | Multi-platform search preserves platform order and defaults to all platforms |
| `VerificationReachAndToolsTests.swift` | `cancellation` | A cancelled task reports TIMEOUT without calling a backend |
| `VerificationReachAndToolsTests.swift` | `facades` | Facade reach entry points validate input and fail closed under Zero Cloud Mode |
| `VerificationReachAndToolsTests.swift` | `webSearchTool` | WebSearchTool formats, clamps the result limit and validates JSON arguments |
| `VerificationReachAndToolsTests.swift` | `readWebPageTool` | ReadWebPageTool renders the routed document and rejects invalid input |
| `VerificationReachAndToolsTests.swift` | `agentReachTool` | AgentReachTool resolves channel/action, formats results and reports errors |
| `VerificationReachAndToolsTests.swift` | `toolProtocol` | Tool protocol exposes every bundled tool polymorphically with unique names |
| `VerificationReachAndToolsTests.swift` | `argumentModels` | Tool argument structs store values and round-trip through Codable |
| `VerificationReachAndToolsTests.swift` | `foundationModelsBridge` | FoundationModels Generable arguments round-trip through GeneratedContent and drive Tool.call(arguments:) |
| `VerificationSchedulerAndContextTests.swift` | `scheduleOptions` | CrawlScheduleOptions defaults and clamped accessors |
| `VerificationSchedulerAndContextTests.swift` | `exponentialDelay` | exponentialDelay doubles per failure and saturates at maxDelay and backoffCap |
| `VerificationSchedulerAndContextTests.swift` | `outcomes` | CrawlHostOutcome and CrawlStatus values |
| `VerificationSchedulerAndContextTests.swift` | `crawlModels` | CrawlNode and ScrapedPage store their fields; unknown status degrades to pending |
| `VerificationSchedulerAndContextTests.swift` | `queueNodeInfo` | QueueNodeInfo and RobotsRules defaults and Codable |
| `VerificationSchedulerAndContextTests.swift` | `legacyDequeueDrainsLargeQueue` | Legacy dequeue drains every pending node even when the queue exceeds one fetch batch |
| `VerificationSchedulerAndContextTests.swift` | `legacyPriorityAndState` | Legacy dequeue serves the highest priority first and fetchAllNodes mirrors node state |
| `VerificationSchedulerAndContextTests.swift` | `configuration` | ScrapeConfiguration defaults, action cap and Codable for every action |
| `VerificationSchedulerAndContextTests.swift` | `outputLimits` | ScrapeOutputLimits publish the documented bounds |
| `VerificationSchedulerAndContextTests.swift` | `scrapePolicy` | scrape rejects non-public URLs, unauthorised files and Zero Cloud Mode before creating a web view |
| `VerificationSchedulerAndContextTests.swift` | `records` | Record types use stable table names and default identifiers |
| `VerificationSchedulerAndContextTests.swift` | `databaseOnDisk` | SearchDatabase persists records on disk across instances and exposes read/write |
| `VerificationSchedulerAndContextTests.swift` | `conversationRepository` | Conversation repository upserts conversations and returns messages chronologically |
| `VerificationSchedulerAndContextTests.swift` | `sourceRepository` | Source repository round-trips sources, passages and citations by session and source |
| `VerificationSchedulerAndContextTests.swift` | `cacheRepository` | Cache repository honours TTL, overwrites entries and evicts expired rows |
| `VerificationSchedulerAndContextTests.swift` | `qualityOptions` | ContextQualityOptions defaults, clamps and Codable; stats defaults |
| `VerificationSchedulerAndContextTests.swift` | `packerStats` | AIContextPacker reports exact statistics for kept, truncated and dropped passages |
| `VerificationSchedulerAndContextTests.swift` | `resolveCitations` | CitationGraph.resolveCitations separates verified citations from hallucinated references |
| `VerificationSchedulerAndContextTests.swift` | `passageChunker` | PassageChunker clamps configuration, tracks headings and splits long passages |
| `VerificationSchedulerAndContextTests.swift` | `passageChunkerDegenerateLimit` | PassageChunker terminates when maxCharsPerPassage is forced non-positive after construction |
| `VerificationSchedulerAndContextTests.swift` | `rankingOptions` | SearchRankingOptions defaults and Codable |
| `VerificationSchedulerAndContextTests.swift` | `articleModels` | Article models cap headings and expose extraction metadata |
| `VerificationSchedulerAndContextTests.swift` | `discoverySource` | DiscoverySource cases are distinct, Codable, and allSocialMedia covers every platform |
| `VerificationSchedulerAndContextTests.swift` | `snippetBound` | Search snippets never exceed maxSnippetCharacters |
| `VerificationSearchProviderTests.swift` | `requestDefaults` | SearchNetworkPolicy raw values and SearchRequest defaults |
| `VerificationSearchProviderTests.swift` | `response` | SearchResponse stores fields and round-trips |
| `VerificationSearchProviderTests.swift` | `capabilities` | Provider capabilities: protocol default vs. bundled providers |
| `VerificationSearchProviderTests.swift` | `archonProviderPolicy` | ArchonSearchProvider rejects network and WebKit use under localOnly before doing any work |
| `VerificationSearchProviderTests.swift` | `archonProviderLocalWorkspace` | ArchonSearchProvider searches a local workspace offline and reports no network use |
| `VerificationSearchProviderTests.swift` | `archonProviderCancellation` | ArchonSearchProvider honours task cancellation |
| `VerificationSearchProviderTests.swift` | `localIndexSearch` | LocalSearchIndex ranks, limits, snippets and validates limits |
| `VerificationSearchProviderTests.swift` | `localIndexPersistence` | LocalSearchIndex upsert/remove lifecycle persists across instances |
| `VerificationSearchProviderTests.swift` | `localIndexRebuildDuplicateIDs` | LocalSearchIndex.rebuild keeps the last document when identifiers collide |
| `VerificationSearchProviderTests.swift` | `localIndexConcurrency` | LocalSearchIndex survives concurrent upserts |
| `VerificationSearchProviderTests.swift` | `localIndexProvider` | LocalSearchIndexProvider enforces localOnly and clamps the limit |
| `VerificationSearchProviderTests.swift` | `registryLifecycle` | Registry replaces same-name engines, removes, and reports names in order |
| `VerificationSearchProviderTests.swift` | `registryForwardsArguments` | Registry forwards query arguments to every engine |
| `VerificationSearchProviderTests.swift` | `dedupe` | dedupe ignores query, fragment and case; respects limit boundaries |
| `VerificationSearchProviderTests.swift` | `searchEngineDefaultOverload` | SearchEngine protocol extension defaults to nil categories and page 1 |
| `VerificationSearchProviderTests.swift` | `compositeFallback` | Composite engine falls back on primary error or empty results and propagates fallback errors |

## Appendix: full public API inventory

One row per symbol-graph symbol. "Tests" lists up to three test functions (`File.function`) that reference the symbol; `(+n)` counts further ones; `*` marks a symbol asserted only through whole-value equality or encoding.

| Kind | Symbol | Source | Tests |
|---|---|---|---|
| method | `ArchonSearch.buildList(query:itemType:targetCount:maxPages:source:scrapeConfig:timeout:)` | `Agent/ArchonSearch+Agent.swift:8` | `ArchonSearchFeaturesTests.buildListFromLocalWorkspace` |
| struct | `ArchonSearchAgentTools` | `Agent/ArchonSearchAgentTools.swift:5` | `AgentReachTests.agentToolsSchemaAndExecution`, `AgentSearchToolsTests.testSearchToolsSchema`, `AgentSearchToolsTests.testLocalSearchExecution` (+2) |
| type.method | `ArchonSearchAgentTools.toolsJSONSchemaString()` | `Agent/ArchonSearchAgentTools.swift:8` | `AgentReachTests.agentToolsSchemaAndExecution`, `AgentSearchToolsTests.testSearchToolsSchema` |
| type.method | `ArchonSearchAgentTools.handleToolCall(search:toolName:argumentsJSON:)` | `Agent/ArchonSearchAgentTools.swift:94` | `AgentReachTests.agentToolsSchemaAndExecution`, `AgentSearchToolsTests.testLocalSearchExecution`, `AgentSearchToolsTests.testLocalDeepResearchEvidenceCollection` (+1) |
| struct | `ListBuildingOutput` | `Agent/ListBuildingOutput.swift:4` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ListBuildingOutput.query` | `Agent/ListBuildingOutput.swift:5` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ListBuildingOutput.items` | `Agent/ListBuildingOutput.swift:6` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ListBuildingOutput.citations` | `Agent/ListBuildingOutput.swift:7` | `VerificationCoreModelsTests.researchReport`, `VerificationCoreModelsTests.genericOutputs` |
| init | `ListBuildingOutput.init(query:items:citations:)` | `Agent/ListBuildingOutput.swift:9` | `VerificationCoreModelsTests.genericOutputs` |
| protocol | `ArchonGenerable` | `ArchonSemanticCore/ArchonSemanticCore.swift:5` | `ArchonSearchTests.jaccardSimilarity` |
| enum | `ArchonSemanticCoreError` | `ArchonSemanticCore/ArchonSemanticCore.swift:7` | `VerificationCoreModelsTests.semanticCoreError` |
| enum.case | `ArchonSemanticCoreError.structuredExtractionUnavailable` | `ArchonSemanticCore/ArchonSemanticCore.swift:8` | `VerificationCoreModelsTests.semanticCoreError` |
| property | `ArchonSemanticCoreError.errorDescription` | `ArchonSemanticCore/ArchonSemanticCore.swift:10` | `VerificationCoreModelsTests.everyCase`, `VerificationCoreModelsTests.semanticCoreError` |
| typealias | `StructuredExtractionHandler` | `ArchonSemanticCore/ArchonSemanticCore.swift:21` | `VerificationCoreModelsTests.structuredExtractionHandlerContract` |
| struct | `FoundationEmbedding` | `ArchonSemanticCore/ArchonSemanticCore.swift:28` | `VerificationCoreModelsTests.foundationEmbeddingSimilarity`, `VerificationGapCoverageTests.foundationEmbeddingVector` |
| init | `FoundationEmbedding.init()` | `ArchonSemanticCore/ArchonSemanticCore.swift:29` | `VerificationCoreModelsTests.foundationEmbeddingSimilarity`, `VerificationGapCoverageTests.foundationEmbeddingVector` |
| method | `FoundationEmbedding.vector(for:)` | `ArchonSemanticCore/ArchonSemanticCore.swift:32` | `VerificationGapCoverageTests.foundationEmbeddingVector` |
| method | `FoundationEmbedding.similarity(_:_:)` | `ArchonSemanticCore/ArchonSemanticCore.swift:45` | `VerificationCoreModelsTests.foundationEmbeddingSimilarity`, `VerificationGapCoverageTests.foundationEmbeddingVector` |
| struct | `ArchonSemanticCore` | `ArchonSemanticCore/ArchonSemanticCore.swift:58` | `ArchonSearchTests.vectorRanking`, `ArchonSearchTests.termOverlapFallback`, `ArchonSearchTests.guidedExtractionFallback` (+5) |
| init | `ArchonSemanticCore.init(structuredExtractionHandler:)` | `ArchonSemanticCore/ArchonSemanticCore.swift:62` | `ArchonSearchTests.vectorRanking`, `ArchonSearchTests.citationMatching`, `VerificationCoreModelsTests.semanticCoreError` (+3) |
| method | `ArchonSemanticCore.extractRelevantContext(from:query:maxCharacters:)` | `ArchonSemanticCore/ArchonSemanticCore.swift:67` | `ArchonSearchTests.vectorRanking`, `VerificationCoreModelsTests.extractRelevantContextBoundaries` |
| method | `ArchonSemanticCore.extract(from:query:as:)` | `ArchonSemanticCore/ArchonSemanticCore.swift:118` | `ArchonSearchTests.guidedExtractionFallback`, `VerificationCoreModelsTests.semanticCoreError`, `VerificationCoreModelsTests.structuredExtractionHandlerContract` |
| method | `ArchonSemanticCore.matchCitations(for:scrapedPages:)` | `ArchonSemanticCore/ArchonSemanticCore.swift:127` | `ArchonSearchTests.citationMatching`, `VerificationCoreModelsTests.matchCitations` |
| method | `ArchonSearch.contents(query:source:maxPages:livecrawl:maxHighlights:maxHighlightCharacters:timeout:)` | `Contents/ArchonSearch+Contents.swift:6` | `ArchonSearchFeaturesTests.contentsLocalWorkspace`, `ArchonSearchFeaturesTests.expiredLatencyBudgetReturnsWithoutEnrichment` |
| method | `ArchonSearch.contents(for:query:livecrawl:maxHighlights:maxHighlightCharacters:timeout:)` | `Contents/ArchonSearch+Contents.swift:30` | `ArchonSearchFeaturesTests.contentsLocalWorkspace`, `ArchonSearchFeaturesTests.expiredLatencyBudgetReturnsWithoutEnrichment` |
| enum | `ArticleExtractionMethod` | `Contents/CleanArticle.swift:4` | `VerificationSchedulerAndContextTests.articleModels` |
| enum.case | `ArticleExtractionMethod.staticFetch` | `Contents/CleanArticle.swift:6` | `VerificationSchedulerAndContextTests.articleModels` |
| enum.case | `ArticleExtractionMethod.escalatedRender` | `Contents/CleanArticle.swift:9` | `VerificationSchedulerAndContextTests.articleModels` |
| struct | `CleanArticle` | `Contents/CleanArticle.swift:18` | `ArticleExtractionTests.jsShellIsThin`, `Group4SearchHardeningTests.extractorSeamIsInjectable`, `VerificationSchedulerAndContextTests.articleModels` |
| property | `CleanArticle.url` | `Contents/CleanArticle.swift:19` | `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.health`, `VerificationNetworkedPipelineTests.models` (+7) |
| property | `CleanArticle.title` | `Contents/CleanArticle.swift:20` | `ArticleExtractionTests.stripsBoilerplate`, `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.crawlPayloadShapes` (+12) |
| property | `CleanArticle.author` | `Contents/CleanArticle.swift:21` | `ArticleExtractionTests.readsMetadata`, `VerificationSchedulerAndContextTests.articleModels` |
| property | `CleanArticle.publishedAt` | `Contents/CleanArticle.swift:22` | `ArticleExtractionTests.readsMetadata`, `VerificationNetworkedPipelineTests.crawlPayloadShapes`, `VerificationNetworkedPipelineTests.nativeReaderStatic` (+2) |
| property | `CleanArticle.text` | `Contents/CleanArticle.swift:23` | `ArticleExtractionTests.stripsBoilerplate`, `ArticleExtractionTests.stripsScriptsAndStyles`, `ArticleExtractionTests.jsShellIsThin` (+12) |
| property | `CleanArticle.headings` | `Contents/CleanArticle.swift:24` | `ArticleExtractionTests.stripsBoilerplate`, `VerificationSchedulerAndContextTests.articleModels` |
| property | `CleanArticle.method` | `Contents/CleanArticle.swift:25` | `ArticleExtractionTests.stripsBoilerplate`, `VerificationSchedulerAndContextTests.articleModels` |
| init | `CleanArticle.init(url:title:author:publishedAt:text:headings:method:)` | `Contents/CleanArticle.swift:27` | `Group4SearchHardeningTests.extractorSeamIsInjectable`, `VerificationSchedulerAndContextTests.articleModels` |
| type.property | `CleanArticle.minimumBodyCharacters` | `Contents/CleanArticle.swift:47` | `ArticleExtractionTests.jsShellIsThin`, `VerificationSchedulerAndContextTests.articleModels` |
| protocol | `ArticleExtractor` | `Contents/CleanArticle.swift:55` | `VerificationSchedulerAndContextTests.articleModels` |
| method | `ArticleExtractor.extractArticle(from:url:)` | `Contents/CleanArticle.swift:56` | `VerificationSchedulerAndContextTests.articleModels` |
| struct | `HeuristicArticleExtractor` | `Contents/CleanArticle.swift:71` | `VerificationSchedulerAndContextTests.articleModels` |
| init | `HeuristicArticleExtractor.init()` | `Contents/CleanArticle.swift:72` | `VerificationSchedulerAndContextTests.articleModels` |
| method | `HeuristicArticleExtractor.extractArticle(from:url:)` | `Contents/CleanArticle.swift:74` | `ArticleExtractionTests.stripsBoilerplate`, `ArticleExtractionTests.stripsScriptsAndStyles`, `ArticleExtractionTests.readsMetadata` (+5) |
| struct | `ContentsResult` | `Contents/ContentsResult.swift:4` | `ExtendedSearchTests.testResultCodables`, `VerificationCoreModelsTests.simpleModels`, `VerificationGapCoverageTests.remainingProperties` |
| property | `ContentsResult.id` | `Contents/ContentsResult.swift:5` | `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.researchReport` |
| property | `ContentsResult.url` | `Contents/ContentsResult.swift:6` | `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation`, `VerificationGapCoverageTests.rankWithSimilarity` (+1) |
| property | `ContentsResult.title` | `Contents/ContentsResult.swift:7` | `ExtendedSearchTests.testResultCodables`, `VerificationCoreModelsTests.citation`, `VerificationGapCoverageTests.remainingProperties` |
| property | `ContentsResult.markdown` | `Contents/ContentsResult.swift:8` | `VerificationCoreModelsTests.simpleModels`, `VerificationGapCoverageTests.remainingProperties` |
| property | `ContentsResult.html` | `Contents/ContentsResult.swift:9` | `VerificationGapCoverageTests.remainingProperties` |
| property | `ContentsResult.highlights` | `Contents/ContentsResult.swift:10` | `ExtendedSearchTests.testHTMLContentExtraction`, `ExtendedSearchTests.testResultCodables`, `VerificationCoreModelsTests.searchResult` (+1) |
| init | `ContentsResult.init(id:url:title:markdown:html:highlights:)` | `Contents/ContentsResult.swift:12` | `ExtendedSearchTests.testResultCodables`, `VerificationCoreModelsTests.simpleModels`, `VerificationGapCoverageTests.remainingProperties` |
| struct | `ArchonSearchConfiguration` | `Core/ArchonSearchConfiguration.swift:4` | `ArchonSearchClientTests.clientInitialization`, `ArchonSearchEdgeCasesTests.configFactories`, `CoreModelsPersistenceTests.testConfigurationDefaults` (+10) |
| enum | `ArchonSearchConfiguration.RoutingMode` | `Core/ArchonSearchConfiguration.swift:6` | `ArchonSearchEdgeCasesTests.configFactories`, `VerificationCoreModelsTests.routingModeCases` |
| enum.case | `ArchonSearchConfiguration.RoutingMode.automatic` | `Core/ArchonSearchConfiguration.swift:7` | `VerificationCoreModelsTests.routingModeCases`, `VerificationCoreModelsTests.readerOptions` |
| enum.case | `ArchonSearchConfiguration.RoutingMode.preferCrawler` | `Core/ArchonSearchConfiguration.swift:7` | `ArchonSearchEdgeCasesTests.configFactories`, `VerificationCoreModelsTests.companionFactories` |
| enum.case | `ArchonSearchConfiguration.RoutingMode.preferNative` | `Core/ArchonSearchConfiguration.swift:7` | `VerificationCoreModelsTests.routingModeCases`, `VerificationCoreModelsTests.readerOptions` |
| enum.case | `ArchonSearchConfiguration.RoutingMode.nativeOnly` | `Core/ArchonSearchConfiguration.swift:7` | `ArchonSearchEdgeCasesTests.configFactories`, `VerificationCoreModelsTests.defaultConfiguration`, `VerificationCoreModelsTests.onDeviceFactory` |
| enum.case | `ArchonSearchConfiguration.RoutingMode.crawlerOnly` | `Core/ArchonSearchConfiguration.swift:7` | `VerificationCoreModelsTests.routingModeCases`, `VerificationCoreModelsTests.configurationCodable` |
| property | `ArchonSearchConfiguration.routingMode` | `Core/ArchonSearchConfiguration.swift:11` | `ArchonSearchClientTests.clientInitialization`, `ArchonSearchEdgeCasesTests.configFactories`, `CoreModelsPersistenceTests.testConfigurationDefaults` (+5) |
| property | `ArchonSearchConfiguration.searchEngine` | `Core/ArchonSearchConfiguration.swift:12` | `ArchonSearchClientTests.clientInitialization`, `CoreModelsPersistenceTests.testConfigurationDefaults`, `Group4SearchHardeningTests.defaultIsLocalOnly` (+6) |
| property | `ArchonSearchConfiguration.crawler` | `Core/ArchonSearchConfiguration.swift:13` | `ArchonSearchClientTests.clientInitialization`, `CoreModelsPersistenceTests.testConfigurationDefaults`, `Group4SearchHardeningTests.defaultIsLocalOnly` (+4) |
| property | `ArchonSearchConfiguration.timeouts` | `Core/ArchonSearchConfiguration.swift:14` | `CoreModelsPersistenceTests.testConfigurationDefaults`, `VerificationCoreModelsTests.defaultConfiguration`, `VerificationCoreModelsTests.onDeviceFactory` (+1) |
| property | `ArchonSearchConfiguration.limits` | `Core/ArchonSearchConfiguration.swift:15` | `CoreModelsPersistenceTests.testConfigurationDefaults`, `VerificationCoreModelsTests.defaultConfiguration`, `VerificationCoreModelsTests.onDeviceFactory` (+1) |
| init | `ArchonSearchConfiguration.init(routingMode:searchEngine:crawler:timeouts:limits:)` | `Core/ArchonSearchConfiguration.swift:17` | `Group4SearchHardeningTests.defaultIsLocalOnly`, `VerificationCoreModelsTests.defaultConfiguration`, `VerificationCoreModelsTests.configurationCodable` (+1) |
| type.method | `ArchonSearchConfiguration.onDevice()` | `Core/ArchonSearchConfiguration.swift:32` | `ArchonSearchEdgeCasesTests.configFactories`, `Group4SearchHardeningTests.defaultIsLocalOnly`, `Group4SearchHardeningTests.explicitNetworkPath` (+1) |
| type.method | `ArchonSearchConfiguration.localFirst(searxngURL:crawl4aiURL:)` | `Core/ArchonSearchConfiguration.swift:43` | `ArchonSearchClientTests.clientInitialization`, `ArchonSearchEdgeCasesTests.configFactories`, `CoreModelsPersistenceTests.testConfigurationDefaults` (+3) |
| type.method | `ArchonSearchConfiguration.dockerCompanion(searxngURL:crawl4aiURL:)` | `Core/ArchonSearchConfiguration.swift:57` | `ArchonSearchEdgeCasesTests.configFactories`, `VerificationCoreModelsTests.companionFactories` |
| struct | `ArchonSearchConfiguration.SearchEngineSettings` | `Core/ArchonSearchSettings.swift:5` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.SearchEngineSettings.searxngURL` | `Core/ArchonSearchSettings.swift:6` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.SearchEngineSettings.enabledEngines` | `Core/ArchonSearchSettings.swift:7` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.SearchEngineSettings.categories` | `Core/ArchonSearchSettings.swift:8` | `VerificationGapCoverageTests.settingsStructs`, `VerificationGapCoverageTests.remainingProperties` |
| property | `ArchonSearchConfiguration.SearchEngineSettings.language` | `Core/ArchonSearchSettings.swift:9` | `VerificationGapCoverageTests.settingsStructs`, `VerificationGapCoverageTests.embeddingOptions` |
| property | `ArchonSearchConfiguration.SearchEngineSettings.safeSearch` | `Core/ArchonSearchSettings.swift:10` | `VerificationGapCoverageTests.settingsStructs`, `VerificationGapCoverageTests.remainingProperties` |
| init | `ArchonSearchConfiguration.SearchEngineSettings.init(searxngURL:enabledEngines:categories:language:safeSearch:)` | `Core/ArchonSearchSettings.swift:12` | `VerificationGapCoverageTests.settingsStructs` |
| struct | `ArchonSearchConfiguration.CrawlerSettings` | `Core/ArchonSearchSettings.swift:28` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.CrawlerSettings.crawl4aiURL` | `Core/ArchonSearchSettings.swift:29` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.CrawlerSettings.maxDepth` | `Core/ArchonSearchSettings.swift:30` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.CrawlerSettings.maxConcurrentFetches` | `Core/ArchonSearchSettings.swift:31` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.CrawlerSettings.userAgent` | `Core/ArchonSearchSettings.swift:32` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.CrawlerSettings.respectRobotsTxt` | `Core/ArchonSearchSettings.swift:33` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.CrawlerSettings.renderJavaScript` | `Core/ArchonSearchSettings.swift:34` | `VerificationGapCoverageTests.settingsStructs` |
| init | `ArchonSearchConfiguration.CrawlerSettings.init(crawl4aiURL:maxDepth:maxConcurrentFetches:userAgent:respectRobotsTxt:renderJavaScript:)` | `Core/ArchonSearchSettings.swift:36` | `VerificationGapCoverageTests.settingsStructs` |
| struct | `ArchonSearchConfiguration.TimeoutSettings` | `Core/ArchonSearchSettings.swift:54` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.TimeoutSettings.searchTimeout` | `Core/ArchonSearchSettings.swift:55` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.TimeoutSettings.fetchTimeout` | `Core/ArchonSearchSettings.swift:56` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.TimeoutSettings.totalLatencyBudget` | `Core/ArchonSearchSettings.swift:57` | `VerificationGapCoverageTests.settingsStructs` |
| init | `ArchonSearchConfiguration.TimeoutSettings.init(searchTimeout:fetchTimeout:totalLatencyBudget:)` | `Core/ArchonSearchSettings.swift:59` | `VerificationGapCoverageTests.settingsStructs` |
| struct | `ArchonSearchConfiguration.LimitSettings` | `Core/ArchonSearchSettings.swift:71` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.LimitSettings.maxResults` | `Core/ArchonSearchSettings.swift:72` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.LimitSettings.maxPagesToScrape` | `Core/ArchonSearchSettings.swift:73` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.LimitSettings.maxSnippetCharacters` | `Core/ArchonSearchSettings.swift:74` | `VerificationGapCoverageTests.settingsStructs` |
| property | `ArchonSearchConfiguration.LimitSettings.maxHighlights` | `Core/ArchonSearchSettings.swift:75` | `VerificationGapCoverageTests.settingsStructs` |
| init | `ArchonSearchConfiguration.LimitSettings.init(maxResults:maxPagesToScrape:maxSnippetCharacters:maxHighlights:)` | `Core/ArchonSearchSettings.swift:77` | `VerificationGapCoverageTests.settingsStructs` |
| struct | `SearchDiagnostics` | `Core/SearchDiagnostics.swift:4` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` (+1) |
| property | `SearchDiagnostics.searchDuration` | `Core/SearchDiagnostics.swift:5` | `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.engineResults` | `Core/SearchDiagnostics.swift:6` | `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.urlFetchCount` | `Core/SearchDiagnostics.swift:7` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.cacheHits` | `Core/SearchDiagnostics.swift:8` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.extractionMethod` | `Core/SearchDiagnostics.swift:9` | `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.characterEstimate` | `Core/SearchDiagnostics.swift:10` | `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.tokenEstimate` | `Core/SearchDiagnostics.swift:11` | `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.errors` | `Core/SearchDiagnostics.swift:12` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` |
| property | `SearchDiagnostics.usedSemanticRerank` | `Core/SearchDiagnostics.swift:14` | `VerificationCoreModelsTests.diagnostics` |
| init | `SearchDiagnostics.init(searchDuration:engineResults:urlFetchCount:cacheHits:extractionMethod:characterEstimate:tokenEstimate:errors:usedSemanticRerank:)` | `Core/SearchDiagnostics.swift:16` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` (+1) |
| init | `SearchDiagnostics.init(from:)` | `Core/SearchDiagnostics.swift:44` | `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics`, `VerificationCoreModelsTests.researchReport` |
| method | `SearchDiagnostics.recordError(_:)` | `Core/SearchDiagnostics.swift:58` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` |
| method | `SearchDiagnostics.recordCacheHit()` | `Core/SearchDiagnostics.swift:63` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` |
| method | `SearchDiagnostics.recordFetch()` | `Core/SearchDiagnostics.swift:68` | `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics`, `VerificationCoreModelsTests.diagnostics` |
| enum | `SearchError` | `Core/SearchError.swift:4` | `AnswerQualityEvalTests.emptyThrows`, `ArchonSearchEdgeCasesTests.persistenceRoundTrip`, `ArchonSearchEdgeCasesTests.searchErrorCases` (+33) |
| enum.case | `SearchError.offline` | `Core/SearchError.swift:5` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `ArchonSearchEdgeCasesTests.diagnostics`, `CoreModelsPersistenceTests.testDiagnostics` (+6) |
| enum.case | `SearchError.timeout(reason:)` | `Core/SearchError.swift:6` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `GroundingAndResearchTests.testResearchOptionsClamping`, `NativeReaderAndRouterTests.testModelsCodable` (+9) |
| enum.case | `SearchError.networkPolicy(reason:)` | `Core/SearchError.swift:7` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationSearchProviderTests.requestDefaults` (+3) |
| enum.case | `SearchError.searxng(reason:)` | `Core/SearchError.swift:8` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `CoreModelsPersistenceTests.testSearchErrorDescriptions`, `VerificationCoreModelsTests.researchOptionsClamping` |
| enum.case | `SearchError.crawl4ai(reason:)` | `Core/SearchError.swift:9` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `CoreModelsPersistenceTests.testSearchErrorDescriptions`, `VerificationCoreModelsTests.researchOptionsClamping` (+1) |
| enum.case | `SearchError.extraction(reason:)` | `Core/SearchError.swift:10` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationCoreModelsTests.associatedValues` (+4) |
| enum.case | `SearchError.invalidURL(urlString:)` | `Core/SearchError.swift:11` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationCoreModelsTests.associatedValues` (+5) |
| enum.case | `SearchError.localOnlyRequiresLocalSource` | `Core/SearchError.swift:12` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `ArchonSearchFeaturesTests.providerNetworkPolicy`, `Group4SearchHardeningTests.localOnlyRejectsNetworkSource` (+3) |
| enum.case | `SearchError.localOnlyRequiresStaticLocalCrawl` | `Core/SearchError.swift:13` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `ArchonSearchFeaturesTests.providerNetworkPolicy`, `Group4SearchHardeningTests.localOnlyRejectsNetworkSource` (+2) |
| enum.case | `SearchError.robotsDisallowed(urlString:)` | `Core/SearchError.swift:14` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping` |
| enum.case | `SearchError.rateLimited(urlString:retryAfter:)` | `Core/SearchError.swift:15` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationCoreModelsTests.associatedValues` (+4) |
| enum.case | `SearchError.extractionFailed(reason:)` | `Core/SearchError.swift:16` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationCoreModelsTests.associatedValues` (+3) |
| enum.case | `SearchError.networkFailure(urlString:statusCode:)` | `Core/SearchError.swift:17` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationCoreModelsTests.associatedValues` (+1) |
| enum.case | `SearchError.initializationFailed(reason:)` | `Core/SearchError.swift:18` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationCoreModelsTests.researchOptionsClamping` |
| enum.case | `SearchError.timeoutBudgetExceeded` | `Core/SearchError.swift:19` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `ArchonSearchTests.orchestratorBudgets`, `VerificationCoreModelsTests.researchOptionsClamping` |
| enum.case | `SearchError.noResultsFound` | `Core/SearchError.swift:20` | `AnswerQualityEvalTests.emptyThrows`, `ArchonSearchEdgeCasesTests.searchErrorCases`, `ArchonSearchTests.orchestratorBudgets` (+4) |
| property | `SearchError.errorDescription` | `Core/SearchError.swift:22` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `CoreModelsPersistenceTests.testSearchErrorDescriptions`, `VerificationCoreModelsTests.everyCase` (+3) |
| property | `SearchError.description` | `Core/SearchError.swift:26` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `GroundingAndResearchTests.testToolImplementations`, `VerificationCoreModelsTests.everyCase` (+8) |
| class | `Crawl4AIClient` | `Crawl4AI/Crawl4AIClient.swift:10` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `Crawl4AIAdapterTests.clientCrawlFailure`, `VerificationNetworkedPipelineTests.health` (+2) |
| property | `Crawl4AIClient.endpoint` | `Crawl4AI/Crawl4AIClient.swift:11` | `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.health` |
| property | `Crawl4AIClient.apiToken` | `Crawl4AI/Crawl4AIClient.swift:12` | `VerificationNetworkedPipelineTests.crawlPayloadShapes` |
| init | `Crawl4AIClient.init(endpoint:apiToken:session:)` | `Crawl4AI/Crawl4AIClient.swift:15` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `Crawl4AIAdapterTests.clientCrawlFailure`, `VerificationNetworkedPipelineTests.health` (+2) |
| method | `Crawl4AIClient.crawl(url:options:)` | `Crawl4AI/Crawl4AIClient.swift:32` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `Crawl4AIAdapterTests.clientCrawlFailure`, `VerificationNetworkedPipelineTests.health` (+1) |
| method | `Crawl4AIClient.checkHealth()` | `Crawl4AI/Crawl4AIClient.swift:83` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `VerificationNetworkedPipelineTests.health`, `VerificationNetworkedPipelineTests.zeroCloud` (+1) |
| struct | `Crawl4AIRequest` | `Crawl4AI/Crawl4AIRequest.swift:4` | `Crawl4AIAdapterTests.requestEncoding`, `VerificationNetworkedPipelineTests.requestModels` |
| property | `Crawl4AIRequest.urls` | `Crawl4AI/Crawl4AIRequest.swift:5` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `Crawl4AIRequest.priority` | `Crawl4AI/Crawl4AIRequest.swift:6` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `Crawl4AIRequest.wordCountThreshold` | `Crawl4AI/Crawl4AIRequest.swift:7` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `Crawl4AIRequest.cssSelector` | `Crawl4AI/Crawl4AIRequest.swift:8` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `Crawl4AIRequest.magic` | `Crawl4AI/Crawl4AIRequest.swift:9` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `Crawl4AIRequest.simulateUser` | `Crawl4AI/Crawl4AIRequest.swift:10` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `Crawl4AIRequest.extractionStrategy` | `Crawl4AI/Crawl4AIRequest.swift:11` | `VerificationNetworkedPipelineTests.requestModels` |
| init | `Crawl4AIRequest.init(urls:priority:wordCountThreshold:cssSelector:magic:simulateUser:extractionStrategy:)` | `Crawl4AI/Crawl4AIRequest.swift:23` | `Crawl4AIAdapterTests.requestEncoding`, `VerificationNetworkedPipelineTests.requestModels` |
| init | `Crawl4AIRequest.init(url:options:)` | `Crawl4AI/Crawl4AIRequest.swift:41` | `Crawl4AIAdapterTests.requestEncoding`, `VerificationNetworkedPipelineTests.requestModels` |
| struct | `Crawl4AIMarkdown` | `Crawl4AI/Crawl4AIResponse.swift:4` | `VerificationNetworkedPipelineTests.models` |
| property | `Crawl4AIMarkdown.rawMarkdown` | `Crawl4AI/Crawl4AIResponse.swift:5` | `VerificationNetworkedPipelineTests.models` |
| property | `Crawl4AIMarkdown.fitMarkdown` | `Crawl4AI/Crawl4AIResponse.swift:6` | `VerificationNetworkedPipelineTests.models` |
| init | `Crawl4AIMarkdown.init(rawMarkdown:fitMarkdown:)` | `Crawl4AI/Crawl4AIResponse.swift:13` | `VerificationNetworkedPipelineTests.models` |
| init | `Crawl4AIMarkdown.init(from:)` | `Crawl4AI/Crawl4AIResponse.swift:18` | `VerificationNetworkedPipelineTests.models` |
| struct | `Crawl4AIResponse` | `Crawl4AI/Crawl4AIResponse.swift:33` | `VerificationNetworkedPipelineTests.models` |
| property | `Crawl4AIResponse.url` | `Crawl4AI/Crawl4AIResponse.swift:34` | `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.health`, `VerificationNetworkedPipelineTests.models` (+2) |
| property | `Crawl4AIResponse.success` | `Crawl4AI/Crawl4AIResponse.swift:35` | `VerificationNetworkedPipelineTests.models` |
| property | `Crawl4AIResponse.statusCode` | `Crawl4AI/Crawl4AIResponse.swift:36` | `VerificationNetworkedPipelineTests.models` |
| property | `Crawl4AIResponse.html` | `Crawl4AI/Crawl4AIResponse.swift:37` | `VerificationNetworkedPipelineTests.models` |
| property | `Crawl4AIResponse.fitHtml` | `Crawl4AI/Crawl4AIResponse.swift:38` | `VerificationNetworkedPipelineTests.models` |
| property | `Crawl4AIResponse.markdown` | `Crawl4AI/Crawl4AIResponse.swift:39` | `VerificationNetworkedPipelineTests.models`, `VerificationNetworkedPipelineTests.crawlPayloadShapes`, `VerificationNetworkedPipelineTests.nativeReaderStatic` (+1) |
| property | `Crawl4AIResponse.metadata` | `Crawl4AI/Crawl4AIResponse.swift:40` | `VerificationNetworkedPipelineTests.models`, `VerificationNetworkedPipelineTests.crawlPayloadShapes`, `VerificationNetworkedPipelineTests.nativeReaderStatic` |
| property | `Crawl4AIResponse.errorMessage` | `Crawl4AI/Crawl4AIResponse.swift:41` | `VerificationNetworkedPipelineTests.models` |
| init | `Crawl4AIResponse.init(url:success:statusCode:html:fitHtml:markdown:metadata:errorMessage:)` | `Crawl4AI/Crawl4AIResponse.swift:54` | `VerificationNetworkedPipelineTests.models` |
| struct | `CrawlOptions` | `Crawl4AI/CrawlOptions.swift:4` | `Crawl4AIAdapterTests.requestEncoding`, `VerificationNetworkedPipelineTests.requestModels`, `VerificationNetworkedPipelineTests.crawlPayloadShapes` |
| property | `CrawlOptions.priority` | `Crawl4AI/CrawlOptions.swift:5` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `CrawlOptions.wordCountThreshold` | `Crawl4AI/CrawlOptions.swift:6` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `CrawlOptions.cssSelector` | `Crawl4AI/CrawlOptions.swift:7` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `CrawlOptions.magic` | `Crawl4AI/CrawlOptions.swift:8` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `CrawlOptions.simulateUser` | `Crawl4AI/CrawlOptions.swift:9` | `VerificationNetworkedPipelineTests.requestModels` |
| property | `CrawlOptions.extractionStrategy` | `Crawl4AI/CrawlOptions.swift:10` | `VerificationNetworkedPipelineTests.requestModels` |
| init | `CrawlOptions.init(priority:wordCountThreshold:cssSelector:magic:simulateUser:extractionStrategy:)` | `Crawl4AI/CrawlOptions.swift:12` | `Crawl4AIAdapterTests.requestEncoding`, `VerificationNetworkedPipelineTests.requestModels`, `VerificationNetworkedPipelineTests.crawlPayloadShapes` |
| method | `ArchonSearch.deepSearch(query:subQueries:extracting:maxPagesPerStep:source:scrapeConfig:timeout:)` | `DeepSearch/ArchonSearch+DeepSearch.swift:10` | `ArchonSearchFeaturesTests.deepSearchMultiStep` |
| struct | `DeepResearchStep` | `DeepSearch/DeepResearchStep.swift:4` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepResearchStep.iteration` | `DeepSearch/DeepResearchStep.swift:5` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepResearchStep.subQuery` | `DeepSearch/DeepResearchStep.swift:6` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepResearchStep.output` | `DeepSearch/DeepResearchStep.swift:7` | `VerificationCoreModelsTests.genericOutputs` |
| init | `DeepResearchStep.init(iteration:subQuery:output:)` | `DeepSearch/DeepResearchStep.swift:9` | `VerificationCoreModelsTests.genericOutputs` |
| struct | `DeepSearchOutput` | `DeepSearch/DeepSearchOutput.swift:4` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepSearchOutput.originalQuery` | `DeepSearch/DeepSearchOutput.swift:5` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepSearchOutput.finalAnswer` | `DeepSearch/DeepSearchOutput.swift:6` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepSearchOutput.steps` | `DeepSearch/DeepSearchOutput.swift:7` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepSearchOutput.allCitations` | `DeepSearch/DeepSearchOutput.swift:8` | `VerificationCoreModelsTests.genericOutputs` |
| property | `DeepSearchOutput.allSearchPathNodes` | `DeepSearch/DeepSearchOutput.swift:9` | `VerificationCoreModelsTests.genericOutputs` |
| init | `DeepSearchOutput.init(originalQuery:finalAnswer:steps:allCitations:allSearchPathNodes:)` | `DeepSearch/DeepSearchOutput.swift:11` | `VerificationCoreModelsTests.genericOutputs` |
| enum | `DiscoverySource` | `DiscoveryEngine/DiscoveryEngine.swift:8` | `SocialDiscoveryTests.socialMediaDiscoverySource`, `VerificationSchedulerAndContextTests.discoverySource`, `VerificationSchedulerAndContextTests.snippetBound` (+1) |
| enum.case | `DiscoverySource.duckDuckGo` | `DiscoveryEngine/DiscoveryEngine.swift:9` | `VerificationSchedulerAndContextTests.discoverySource`, `VerificationSearchProviderTests.requestDefaults`, `VerificationSearchProviderTests.archonProviderPolicy` (+1) |
| enum.case | `DiscoverySource.wikipedia` | `DiscoveryEngine/DiscoveryEngine.swift:10` | `VerificationSchedulerAndContextTests.discoverySource`, `VerificationSearchProviderTests.requestDefaults`, `VerificationSearchProviderTests.archonProviderPolicy` |
| enum.case | `DiscoverySource.localWorkspace(directoryPath:)` | `DiscoveryEngine/DiscoveryEngine.swift:11` | `VerificationSchedulerAndContextTests.discoverySource`, `VerificationSchedulerAndContextTests.snippetBound`, `VerificationSearchProviderTests.requestDefaults` (+3) |
| enum.case | `DiscoverySource.socialMedia(platforms:)` | `DiscoveryEngine/DiscoveryEngine.swift:12` | `SocialDiscoveryTests.socialMediaDiscoverySource`, `VerificationSchedulerAndContextTests.discoverySource` |
| type.property | `DiscoverySource.allSocialMedia` | `DiscoveryEngine/DiscoveryEngine.swift:15` | `VerificationSchedulerAndContextTests.discoverySource` |
| struct | `DiscoveryEngine` | `DiscoveryEngine/DiscoveryEngine.swift:20` | `ArchonSearchFeaturesTests.localWorkspaceSearchCancellation`, `ArchonSearchTests.linkParsing`, `ArchonSearchTests.localWorkspaceSearch` (+2) |
| init | `DiscoveryEngine.init(session:localWorkspaceRoots:)` | `DiscoveryEngine/DiscoveryEngine.swift:24` | `ArchonSearchFeaturesTests.localWorkspaceSearchCancellation`, `ArchonSearchTests.linkParsing`, `ArchonSearchTests.localWorkspaceSearch` (+1) |
| method | `DiscoveryEngine.search(query:source:)` | `DiscoveryEngine/DiscoveryEngine.swift:36` | `ArchonSearchFeaturesTests.searchLocalWorkspace`, `ArchonSearchFeaturesTests.providerNetworkPolicy`, `ArchonSearchFeaturesTests.localCorpusSearch` (+5) |
| enum | `SocialPlatform` | `DiscoveryEngine/SocialPlatform.swift:8` | `AgentReachTests.channelInventoryAndBridging`, `SocialDiscoveryTests.socialPlatformCasesAndConformances`, `SocialDiscoveryTests.socialPlatformIdentifiers` (+5) |
| enum.case | `SocialPlatform.twitter` | `DiscoveryEngine/SocialPlatform.swift:9` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `SocialDiscoveryTests.socialPlatformCasesAndConformances` (+6) |
| enum.case | `SocialPlatform.reddit` | `DiscoveryEngine/SocialPlatform.swift:10` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+8) |
| enum.case | `SocialPlatform.youtube` | `DiscoveryEngine/SocialPlatform.swift:11` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+6) |
| enum.case | `SocialPlatform.github` | `DiscoveryEngine/SocialPlatform.swift:12` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.orderedFallbackAndTerminalErrors` (+12) |
| enum.case | `SocialPlatform.bilibili` | `DiscoveryEngine/SocialPlatform.swift:13` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+4) |
| enum.case | `SocialPlatform.facebook` | `DiscoveryEngine/SocialPlatform.swift:14` | `AgentReachTests.channelInventoryAndBridging`, `SocialDiscoveryTests.socialPlatformCasesAndConformances`, `SocialDiscoveryTests.socialPlatformIdentifiers` |
| enum.case | `SocialPlatform.instagram` | `DiscoveryEngine/SocialPlatform.swift:15` | `AgentReachTests.channelInventoryAndBridging`, `SocialDiscoveryTests.socialPlatformCasesAndConformances`, `SocialDiscoveryTests.socialPlatformIdentifiers` |
| enum.case | `SocialPlatform.linkedin` | `DiscoveryEngine/SocialPlatform.swift:16` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.antiBotAndLoginWallDetection`, `SocialDiscoveryTests.socialPlatformCasesAndConformances` (+3) |
| enum.case | `SocialPlatform.xiaohongshu` | `DiscoveryEngine/SocialPlatform.swift:17` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `SocialDiscoveryTests.socialPlatformCasesAndConformances` (+2) |
| enum.case | `SocialPlatform.v2ex` | `DiscoveryEngine/SocialPlatform.swift:18` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+5) |
| property | `SocialPlatform.displayName` | `DiscoveryEngine/SocialPlatform.swift:21` | `SocialDiscoveryTests.socialPlatformCasesAndConformances`, `VerificationReachAndToolsTests.channelMetadata` |
| property | `SocialPlatform.searchDomains` | `DiscoveryEngine/SocialPlatform.swift:37` | `SocialDiscoveryTests.socialPlatformCasesAndConformances`, `SocialDiscoveryTests.socialSearchQueries` |
| init | `SocialPlatform.init(identifier:)` | `DiscoveryEngine/SocialPlatform.swift:53` | `SocialDiscoveryTests.socialPlatformIdentifiers` |
| type.method | `SocialPlatform.platform(for:)` | `DiscoveryEngine/SocialPlatform.swift:78` | `SocialDiscoveryTests.socialPlatformHostMatching` |
| class | `ArchonSearchClient` | `Facade/ArchonSearchClient.swift:7` | `ArchonSearchClientTests.clientInitialization`, `ArchonSearchClientTests.viewModelInitialization`, `OnDeviceSearchTests.testArchonSearchClientOnDeviceDefaults` (+9) |
| property | `ArchonSearchClient.configuration` | `Facade/ArchonSearchClient.swift:8` | `ArchonSearchClientTests.clientInitialization`, `OnDeviceSearchTests.testArchonSearchClientOnDeviceDefaults`, `VerificationOrchestrationTests.defaults` (+4) |
| init | `ArchonSearchClient.init(configuration:database:)` | `Facade/ArchonSearchClient.swift:14` | `ArchonSearchClientTests.clientInitialization`, `ArchonSearchClientTests.viewModelInitialization`, `OnDeviceSearchTests.testArchonSearchClientOnDeviceDefaults` (+8) |
| method | `ArchonSearchClient.search(_:categories:page:)` | `Facade/ArchonSearchClient.swift:40` | `OnDeviceSearchTests.testDuckDuckGoHTMLParsing`, `OnDeviceSearchTests.testCompositeSearchEngineFallback`, `VerificationOrchestrationTests.zeroCloudFacade` (+8) |
| method | `ArchonSearchClient.rankedSearch(_:categories:page:options:similarity:semanticWeight:embedding:)` | `Facade/ArchonSearchClient.swift:49` | `VerificationOrchestrationTests.zeroCloudFacade` |
| method | `ArchonSearchClient.rankedSearchWithDiagnostics(_:categories:page:options:similarity:semanticWeight:embedding:)` | `Facade/ArchonSearchClient.swift:67` | `VerificationOrchestrationTests.zeroCloudFacade` |
| method | `ArchonSearchClient.read(url:options:)` | `Facade/ArchonSearchClient.swift:105` | `VerificationOrchestrationTests.zeroCloudFacade`, `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` (+4) |
| method | `ArchonSearchClient.research(topic:options:)` | `Facade/ArchonSearchClient.swift:110` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits`, `VerificationOrchestrationTests.researchFailures` (+3) |
| method | `ArchonSearchClient.ask(query:)` | `Facade/ArchonSearchClient.swift:120` | `VerificationOrchestrationTests.zeroCloudFacade` |
| method | `ArchonSearchClient.ask(_:)` | `Facade/ArchonSearchClient.swift:127` | `VerificationOrchestrationTests.zeroCloudFacade` |
| method | `ArchonSearchClient.ask(query:options:)` | `Facade/ArchonSearchClient.swift:138` | `VerificationOrchestrationTests.zeroCloudFacade` |
| method | `ArchonSearchClient.checkHealth()` | `Facade/ArchonSearchClient.swift:231` | `VerificationOrchestrationTests.defaults` |
| struct | `SearchAnswer` | `Facade/ArchonSearchClient.swift:239` | `VerificationOrchestrationTests.searchAnswer` |
| property | `SearchAnswer.text` | `Facade/ArchonSearchClient.swift:240` | `VerificationOrchestrationTests.searchAnswer`, `VerificationOrchestrationTests.viewsRender` |
| property | `SearchAnswer.context` | `Facade/ArchonSearchClient.swift:241` | `VerificationOrchestrationTests.searchAnswer` |
| property | `SearchAnswer.sources` | `Facade/ArchonSearchClient.swift:242` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits`, `VerificationOrchestrationTests.researchFailures` (+3) |
| property | `SearchAnswer.citations` | `Facade/ArchonSearchClient.swift:243` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchFailures`, `VerificationOrchestrationTests.searchAnswer` (+2) |
| property | `SearchAnswer.directAnswer` | `Facade/ArchonSearchClient.swift:247` | `VerificationOrchestrationTests.searchAnswer` |
| property | `SearchAnswer.qualityStats` | `Facade/ArchonSearchClient.swift:249` | `VerificationOrchestrationTests.searchAnswer` |
| init | `SearchAnswer.init(text:context:sources:citations:directAnswer:qualityStats:)` | `Facade/ArchonSearchClient.swift:251` | `VerificationOrchestrationTests.searchAnswer` |
| enum | `LivecrawlPolicy` | `FeatureSupport/LivecrawlPolicy.swift:4` | `ExtendedSearchTests.testLivecrawlPolicies`, `VerificationSchedulerAndContextTests.configuration` |
| enum.case | `LivecrawlPolicy.fast` | `FeatureSupport/LivecrawlPolicy.swift:7` | `ExtendedSearchTests.testLivecrawlPolicies`, `VerificationSchedulerAndContextTests.configuration` |
| enum.case | `LivecrawlPolicy.full(scrapeConfig:)` | `FeatureSupport/LivecrawlPolicy.swift:10` | `ExtendedSearchTests.testLivecrawlPolicies`, `VerificationSchedulerAndContextTests.configuration` |
| enum | `CrawlStatus` | `FrontierScheduler/CrawlNode.swift:6` | `CrawlScheduleTests.rateLimitedBackoff`, `CrawlScheduleTests.maxRetriesFailed`, `CrawlScheduleTests.cancellationRecoverable` (+2) |
| enum.case | `CrawlStatus.pending` | `FrontierScheduler/CrawlNode.swift:7` | `CrawlScheduleTests.rateLimitedBackoff`, `CrawlScheduleTests.maxRetriesFailed`, `CrawlScheduleTests.cancellationRecoverable` (+2) |
| enum.case | `CrawlStatus.crawling` | `FrontierScheduler/CrawlNode.swift:8` | `VerificationSchedulerAndContextTests.outcomes`, `VerificationSchedulerAndContextTests.crawlModels` |
| enum.case | `CrawlStatus.completed` | `FrontierScheduler/CrawlNode.swift:9` | `VerificationSchedulerAndContextTests.outcomes`, `VerificationSchedulerAndContextTests.crawlModels` |
| enum.case | `CrawlStatus.failed` | `FrontierScheduler/CrawlNode.swift:10` | `CrawlScheduleTests.maxRetriesFailed`, `FrontierRobotsTests.testFrontierSkipsDeniedURLs`, `VerificationSchedulerAndContextTests.outcomes` |
| property | `CrawlNode.persistentBackingData` | `FrontierScheduler/CrawlNode.swift:14` | — not covered |
| type.property | `CrawlNode.schemaMetadata` | `FrontierScheduler/CrawlNode.swift:14` | `VerificationGapCoverageTests.swiftDataSurface` |
| init | `CrawlNode.init(backingData:)` | `FrontierScheduler/CrawlNode.swift:14` | — not covered |
| class | `CrawlNode` | `FrontierScheduler/CrawlNode.swift:15` | `ArchonSearchTests.queueOperations`, `ArchonSearchTests.crawlPathAncestry`, `ArchonSearchTests.queueBackoff` (+5) |
| property | `CrawlNode.urlString` | `FrontierScheduler/CrawlNode.swift:17` | `ArchonSearchTests.crawlPathAncestry`, `CrawlScheduleTests.priorityDefaults`, `CrawlScheduleTests.rateLimitedBackoff` (+7) |
| property | `CrawlNode.statusValue` | `FrontierScheduler/CrawlNode.swift:19` | `VerificationSchedulerAndContextTests.crawlModels` |
| property | `CrawlNode.priority` | `FrontierScheduler/CrawlNode.swift:20` | `CrawlScheduleTests.priorityDefaults`, `CrawlScheduleTests.perHostBound`, `VerificationSchedulerAndContextTests.crawlModels` (+1) |
| property | `CrawlNode.retryCount` | `FrontierScheduler/CrawlNode.swift:21` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` |
| property | `CrawlNode.lastAttemptedAt` | `FrontierScheduler/CrawlNode.swift:22` | `VerificationSchedulerAndContextTests.crawlModels` |
| property | `CrawlNode.domain` | `FrontierScheduler/CrawlNode.swift:23` | `VerificationGapCoverageTests.foundationEmbeddingVector`, `VerificationSchedulerAndContextTests.crawlModels` |
| property | `CrawlNode.addedAt` | `FrontierScheduler/CrawlNode.swift:24` | `VerificationSchedulerAndContextTests.crawlModels` |
| property | `CrawlNode.robotsChecked` | `FrontierScheduler/CrawlNode.swift:25` | `VerificationSchedulerAndContextTests.crawlModels` |
| property | `CrawlNode.parentURLString` | `FrontierScheduler/CrawlNode.swift:26` | `ArchonSearchTests.crawlPathAncestry`, `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo` (+1) |
| property | `CrawlNode.backoffUntil` | `FrontierScheduler/CrawlNode.swift:27` | `ArchonSearchTests.backoffProgression`, `CrawlScheduleTests.rateLimitedBackoff`, `CrawlScheduleTests.exponentialBackoff` (+4) |
| property | `CrawlNode.depth` | `FrontierScheduler/CrawlNode.swift:29` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` |
| property | `CrawlNode.failureCount` | `FrontierScheduler/CrawlNode.swift:31` | `CrawlScheduleTests.successClears`, `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo` |
| init | `CrawlNode.init(urlString:status:priority:retryCount:lastAttemptedAt:domain:addedAt:robotsChecked:parentURLString:backoffUntil:depth:failureCount:)` | `FrontierScheduler/CrawlNode.swift:33` | `CrawlScheduleTests.effectiveScoreMath`, `VerificationSchedulerAndContextTests.crawlModels` |
| property | `CrawlNode.status` | `FrontierScheduler/CrawlNode.swift:61` | `ArchonSearchTests.backoffProgression`, `CrawlScheduleTests.rateLimitedBackoff`, `CrawlScheduleTests.maxRetriesFailed` (+6) |
| struct | `CrawlScheduleOptions` | `FrontierScheduler/CrawlScheduleOptions.swift:9` | `CrawlScheduleTests.roundRobin`, `CrawlScheduleTests.depthOrdering`, `CrawlScheduleTests.priorityDefaults` (+11) |
| property | `CrawlScheduleOptions.maxQueuedPerHost` | `FrontierScheduler/CrawlScheduleOptions.swift:12` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.maxHostsInFlight` | `FrontierScheduler/CrawlScheduleOptions.swift:15` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.maxRetries` | `FrontierScheduler/CrawlScheduleOptions.swift:17` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.baseDelay` | `FrontierScheduler/CrawlScheduleOptions.swift:19` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.maxDelay` | `FrontierScheduler/CrawlScheduleOptions.swift:21` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.backoffCap` | `FrontierScheduler/CrawlScheduleOptions.swift:24` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.depthPenalty` | `FrontierScheduler/CrawlScheduleOptions.swift:26` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.failurePenalty` | `FrontierScheduler/CrawlScheduleOptions.swift:28` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| init | `CrawlScheduleOptions.init(maxQueuedPerHost:maxHostsInFlight:maxRetries:baseDelay:maxDelay:backoffCap:depthPenalty:failurePenalty:)` | `FrontierScheduler/CrawlScheduleOptions.swift:30` | `CrawlScheduleTests.roundRobin`, `CrawlScheduleTests.depthOrdering`, `CrawlScheduleTests.priorityDefaults` (+11) |
| property | `CrawlScheduleOptions.clampedMaxQueuedPerHost` | `FrontierScheduler/CrawlScheduleOptions.swift:50` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.clampedMaxHostsInFlight` | `FrontierScheduler/CrawlScheduleOptions.swift:51` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.clampedMaxRetries` | `FrontierScheduler/CrawlScheduleOptions.swift:52` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.clampedBaseDelay` | `FrontierScheduler/CrawlScheduleOptions.swift:53` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.clampedMaxDelay` | `FrontierScheduler/CrawlScheduleOptions.swift:54` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.clampedBackoffCap` | `FrontierScheduler/CrawlScheduleOptions.swift:55` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.clampedDepthPenalty` | `FrontierScheduler/CrawlScheduleOptions.swift:56` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| property | `CrawlScheduleOptions.clampedFailurePenalty` | `FrontierScheduler/CrawlScheduleOptions.swift:57` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| method | `CrawlScheduleOptions.clampedDelay(_:)` | `FrontierScheduler/CrawlScheduleOptions.swift:60` | `VerificationSchedulerAndContextTests.scheduleOptions` |
| method | `CrawlScheduleOptions.exponentialDelay(failures:)` | `FrontierScheduler/CrawlScheduleOptions.swift:68` | `VerificationSchedulerAndContextTests.scheduleOptions`, `VerificationSchedulerAndContextTests.exponentialDelay` |
| enum | `CrawlHostOutcome` | `FrontierScheduler/CrawlScheduleOptions.swift:76` | `VerificationSchedulerAndContextTests.outcomes` |
| enum.case | `CrawlHostOutcome.success` | `FrontierScheduler/CrawlScheduleOptions.swift:78` | `VerificationSchedulerAndContextTests.outcomes` |
| enum.case | `CrawlHostOutcome.rateLimited(retryAfter:)` | `FrontierScheduler/CrawlScheduleOptions.swift:81` | `VerificationSchedulerAndContextTests.outcomes` |
| enum.case | `CrawlHostOutcome.serverError` | `FrontierScheduler/CrawlScheduleOptions.swift:83` | `VerificationSchedulerAndContextTests.outcomes` |
| method | `FrontierQueueActor.markCompleted(urlString:)` | `FrontierScheduler/FrontierQueueActor+Persistence.swift:6` | `ArchonSearchTests.queueOperations`, `CrawlScheduleTests.hostsInFlightCap`, `VerificationSchedulerAndContextTests.legacyDequeueDrainsLargeQueue` |
| method | `FrontierQueueActor.markFailed(urlString:retryAfter:)` | `FrontierScheduler/FrontierQueueActor+Persistence.swift:16` | `ArchonSearchTests.queueBackoff`, `ArchonSearchTests.backoffProgression`, `CrawlScheduleTests.maxRetriesFailed` (+1) |
| method | `FrontierQueueActor.savePage(urlString:html:text:title:signature:)` | `FrontierScheduler/FrontierQueueActor+Persistence.swift:42` | `ArchonSearchTests.queueOperations` |
| method | `FrontierQueueActor.isDuplicate(signature:threshold:)` | `FrontierScheduler/FrontierQueueActor+Persistence.swift:49` | `ArchonSearchTests.queueOperations` |
| property | `FrontierQueueActor.modelExecutor` | `FrontierScheduler/FrontierQueueActor.swift:8` | `VerificationGapCoverageTests.swiftDataSurface` |
| property | `FrontierQueueActor.modelContainer` | `FrontierScheduler/FrontierQueueActor.swift:8` | `VerificationGapCoverageTests.swiftDataSurface` |
| init | `FrontierQueueActor.init(modelContainer:)` | `FrontierScheduler/FrontierQueueActor.swift:8` | `ArchonSearchTests.queueOperations`, `ArchonSearchTests.crawlPathAncestry`, `ArchonSearchTests.queueBackoff` (+3) |
| class | `FrontierQueueActor` | `FrontierScheduler/FrontierQueueActor.swift:9` | `ArchonSearchTests.queueOperations`, `ArchonSearchTests.crawlPathAncestry`, `ArchonSearchTests.queueBackoff` (+4) |
| method | `FrontierQueueActor.setRobotsSession(_:)` | `FrontierScheduler/FrontierQueueActor.swift:24` | `ArchonSearchTests.queueOperations`, `CrawlScheduleTests.roundRobin`, `CrawlScheduleTests.depthOrdering` (+11) |
| method | `FrontierQueueActor.configureScheduling(_:)` | `FrontierScheduler/FrontierQueueActor.swift:32` | `CrawlScheduleTests.roundRobin`, `CrawlScheduleTests.depthOrdering`, `CrawlScheduleTests.priorityDefaults` (+8) |
| method | `FrontierQueueActor.enqueue(urls:priority:parentURLString:localWorkspaceRoots:)` | `FrontierScheduler/FrontierQueueActor.swift:37` | `ArchonSearchTests.queueOperations`, `ArchonSearchTests.crawlPathAncestry`, `ArchonSearchTests.queueBackoff` (+16) |
| method | `FrontierQueueActor.enqueue(urls:priorities:parentURLString:depth:localWorkspaceRoots:)` | `FrontierScheduler/FrontierQueueActor.swift:61` | `ArchonSearchTests.queueOperations`, `ArchonSearchTests.crawlPathAncestry`, `ArchonSearchTests.queueBackoff` (+16) |
| method | `FrontierQueueActor.reportHostOutcome(host:outcome:)` | `FrontierScheduler/FrontierQueueActor.swift:85` | `CrawlScheduleTests.rateLimitedBackoff`, `CrawlScheduleTests.exponentialBackoff`, `CrawlScheduleTests.successClears` (+1) |
| method | `FrontierQueueActor.fetchAllNodes()` | `FrontierScheduler/FrontierQueueActor.swift:203` | `ArchonSearchTests.crawlPathAncestry`, `ArchonSearchTests.backoffProgression`, `CrawlScheduleTests.priorityDefaults` (+9) |
| method | `FrontierQueueActor.dequeueNext(localWorkspaceRoots:)` | `FrontierScheduler/FrontierQueueActor.swift:224` | `ArchonSearchTests.queueOperations`, `ArchonSearchTests.queueBackoff`, `ArchonSearchTests.backoffProgression` (+12) |
| struct | `MinHashDeduplicator` | `FrontierScheduler/MinHashDeduplicator.swift:3` | `ArchonSearchEdgeCasesTests.minHashCommon`, `ArchonSearchEdgeCasesTests.minHashEdges`, `ArchonSearchTests.jaccardSimilarity` (+1) |
| type.method | `MinHashDeduplicator.generateSignature(from:)` | `FrontierScheduler/MinHashDeduplicator.swift:32` | `ArchonSearchEdgeCasesTests.minHashCommon`, `ArchonSearchEdgeCasesTests.minHashEdges`, `ArchonSearchTests.jaccardSimilarity` (+1) |
| type.method | `MinHashDeduplicator.jaccardSimilarity(sig1:sig2:)` | `FrontierScheduler/MinHashDeduplicator.swift:61` | `ArchonSearchEdgeCasesTests.minHashCommon`, `ArchonSearchEdgeCasesTests.minHashEdges`, `ArchonSearchTests.jaccardSimilarity` |
| struct | `QueueNodeInfo` | `FrontierScheduler/QueueNodeInfo.swift:4` | `VerificationSchedulerAndContextTests.queueNodeInfo` |
| property | `QueueNodeInfo.urlString` | `FrontierScheduler/QueueNodeInfo.swift:5` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` (+1) |
| property | `QueueNodeInfo.status` | `FrontierScheduler/QueueNodeInfo.swift:6` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyDequeueDrainsLargeQueue` (+1) |
| property | `QueueNodeInfo.priority` | `FrontierScheduler/QueueNodeInfo.swift:7` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo` |
| property | `QueueNodeInfo.parentURLString` | `FrontierScheduler/QueueNodeInfo.swift:8` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` |
| property | `QueueNodeInfo.backoffUntil` | `FrontierScheduler/QueueNodeInfo.swift:9` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` |
| property | `QueueNodeInfo.depth` | `FrontierScheduler/QueueNodeInfo.swift:10` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` |
| property | `QueueNodeInfo.failureCount` | `FrontierScheduler/QueueNodeInfo.swift:11` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo` |
| property | `QueueNodeInfo.retryCount` | `FrontierScheduler/QueueNodeInfo.swift:12` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` |
| init | `QueueNodeInfo.init(urlString:status:priority:parentURLString:backoffUntil:depth:failureCount:retryCount:)` | `FrontierScheduler/QueueNodeInfo.swift:14` | `VerificationSchedulerAndContextTests.queueNodeInfo` |
| struct | `RobotsRules` | `FrontierScheduler/RobotsParser.swift:7` | `VerificationSchedulerAndContextTests.queueNodeInfo` |
| property | `RobotsRules.disallowPaths` | `FrontierScheduler/RobotsParser.swift:8` | `VerificationSchedulerAndContextTests.queueNodeInfo` |
| property | `RobotsRules.crawlDelay` | `FrontierScheduler/RobotsParser.swift:9` | `VerificationSchedulerAndContextTests.queueNodeInfo` |
| init | `RobotsRules.init(disallowPaths:crawlDelay:)` | `FrontierScheduler/RobotsParser.swift:11` | `VerificationSchedulerAndContextTests.queueNodeInfo` |
| class | `RobotsParser` | `FrontierScheduler/RobotsParser.swift:17` | `ArchonSearchTests.robotsParsing`, `FrontierRobotsTests.testCrawlDelayClamp`, `FrontierRobotsTests.testCanCrawlFailClosed` (+1) |
| init | `RobotsParser.init(session:)` | `FrontierScheduler/RobotsParser.swift:22` | `ArchonSearchTests.robotsParsing`, `FrontierRobotsTests.testCrawlDelayClamp`, `FrontierRobotsTests.testCanCrawlFailClosed` (+1) |
| method | `RobotsParser.rules(for:)` | `FrontierScheduler/RobotsParser.swift:28` | `VerificationGapCoverageTests.robotsRules` |
| method | `RobotsParser.canCrawl(_:)` | `FrontierScheduler/RobotsParser.swift:82` | `FrontierRobotsTests.testCanCrawlFailClosed`, `VerificationGapCoverageTests.robotsRules` |
| method | `RobotsParser.crawlDelay(for:)` | `FrontierScheduler/RobotsParser.swift:116` | `ArchonSearchTests.robotsParsing`, `FrontierRobotsTests.testCrawlDelayClamp`, `VerificationGapCoverageTests.robotsRules` |
| property | `ScrapedPage.persistentBackingData` | `FrontierScheduler/ScrapedPage.swift:7` | — not covered |
| type.property | `ScrapedPage.schemaMetadata` | `FrontierScheduler/ScrapedPage.swift:7` | `VerificationGapCoverageTests.swiftDataSurface` |
| init | `ScrapedPage.init(backingData:)` | `FrontierScheduler/ScrapedPage.swift:7` | — not covered |
| class | `ScrapedPage` | `FrontierScheduler/ScrapedPage.swift:8` | `ArchonSearchTests.queueOperations`, `ArchonSearchTests.crawlPathAncestry`, `ArchonSearchTests.queueBackoff` (+4) |
| property | `ScrapedPage.urlString` | `FrontierScheduler/ScrapedPage.swift:10` | `ArchonSearchTests.crawlPathAncestry`, `CrawlScheduleTests.priorityDefaults`, `CrawlScheduleTests.rateLimitedBackoff` (+7) |
| property | `ScrapedPage.rawHTML` | `FrontierScheduler/ScrapedPage.swift:11` | `VerificationSchedulerAndContextTests.crawlModels` |
| property | `ScrapedPage.scrapedText` | `FrontierScheduler/ScrapedPage.swift:12` | `VerificationSchedulerAndContextTests.crawlModels` |
| property | `ScrapedPage.title` | `FrontierScheduler/ScrapedPage.swift:13` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.outputLimits` (+6) |
| property | `ScrapedPage.minHashSignature` | `FrontierScheduler/ScrapedPage.swift:14` | `VerificationSchedulerAndContextTests.crawlModels` |
| property | `ScrapedPage.scrapedAt` | `FrontierScheduler/ScrapedPage.swift:15` | `VerificationSchedulerAndContextTests.crawlModels` |
| init | `ScrapedPage.init(urlString:rawHTML:scrapedText:title:minHashSignature:scrapedAt:)` | `FrontierScheduler/ScrapedPage.swift:17` | `VerificationSchedulerAndContextTests.crawlModels` |
| struct | `ContextQualityOptions` | `Grounding/AIContextPack.swift:8` | `AIContextQualityTests.packerBudgetsAndStats`, `VerificationOrchestrationTests.zeroCloudFacade`, `VerificationSchedulerAndContextTests.qualityOptions` (+1) |
| property | `ContextQualityOptions.maxCharacters` | `Grounding/AIContextPack.swift:10` | `VerificationSchedulerAndContextTests.qualityOptions` |
| property | `ContextQualityOptions.charsPerToken` | `Grounding/AIContextPack.swift:12` | `VerificationSchedulerAndContextTests.qualityOptions` |
| property | `ContextQualityOptions.maxCharsPerSource` | `Grounding/AIContextPack.swift:14` | `VerificationSchedulerAndContextTests.qualityOptions`, `VerificationSchedulerAndContextTests.packerStats` |
| property | `ContextQualityOptions.relevanceThreshold` | `Grounding/AIContextPack.swift:16` | `VerificationSchedulerAndContextTests.qualityOptions`, `VerificationSchedulerAndContextTests.passageChunker` |
| property | `ContextQualityOptions.maxPassagesPerSource` | `Grounding/AIContextPack.swift:18` | `VerificationSchedulerAndContextTests.qualityOptions` |
| property | `ContextQualityOptions.useSemanticRerank` | `Grounding/AIContextPack.swift:20` | `VerificationSchedulerAndContextTests.qualityOptions` |
| property | `ContextQualityOptions.includeDirectAnswer` | `Grounding/AIContextPack.swift:22` | `VerificationSchedulerAndContextTests.qualityOptions` |
| init | `ContextQualityOptions.init(maxCharacters:charsPerToken:maxCharsPerSource:relevanceThreshold:maxPassagesPerSource:useSemanticRerank:includeDirectAnswer:)` | `Grounding/AIContextPack.swift:24` | `AIContextQualityTests.packerBudgetsAndStats`, `VerificationOrchestrationTests.zeroCloudFacade`, `VerificationSchedulerAndContextTests.qualityOptions` (+1) |
| struct | `ContextQualityStats` | `Grounding/AIContextPack.swift:44` | `VerificationOrchestrationTests.searchAnswer`, `VerificationSchedulerAndContextTests.qualityOptions`, `VerificationSchedulerAndContextTests.packerStats` |
| property | `ContextQualityStats.sourcesUsed` | `Grounding/AIContextPack.swift:46` | `VerificationSchedulerAndContextTests.packerStats` |
| property | `ContextQualityStats.passagesKept` | `Grounding/AIContextPack.swift:48` | `VerificationSchedulerAndContextTests.qualityOptions` |
| property | `ContextQualityStats.passagesDropped` | `Grounding/AIContextPack.swift:50` | `VerificationSchedulerAndContextTests.packerStats` * |
| property | `ContextQualityStats.rawCharacters` | `Grounding/AIContextPack.swift:52` | `VerificationSchedulerAndContextTests.packerStats` * |
| property | `ContextQualityStats.packedCharacters` | `Grounding/AIContextPack.swift:54` | `VerificationSchedulerAndContextTests.packerStats` * |
| property | `ContextQualityStats.estimatedTokens` | `Grounding/AIContextPack.swift:56` | `VerificationSchedulerAndContextTests.qualityOptions` |
| property | `ContextQualityStats.signalToTokenRatio` | `Grounding/AIContextPack.swift:58` | `VerificationSchedulerAndContextTests.packerStats` * |
| property | `ContextQualityStats.usedSemanticRerank` | `Grounding/AIContextPack.swift:60` | `VerificationSchedulerAndContextTests.packerStats` * |
| init | `ContextQualityStats.init(sourcesUsed:passagesKept:passagesDropped:rawCharacters:packedCharacters:estimatedTokens:signalToTokenRatio:usedSemanticRerank:)` | `Grounding/AIContextPack.swift:62` | `VerificationOrchestrationTests.searchAnswer`, `VerificationSchedulerAndContextTests.qualityOptions`, `VerificationSchedulerAndContextTests.packerStats` |
| struct | `AIContextPacker` | `Grounding/AIContextPack.swift:89` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `AIContextQualityTests.directAnswerExtractive` (+2) |
| property | `AIContextPacker.options` | `Grounding/AIContextPack.swift:90` | `VerificationSchedulerAndContextTests.packerStats` |
| init | `AIContextPacker.init(options:)` | `Grounding/AIContextPack.swift:92` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `AIContextQualityTests.directAnswerExtractive` (+2) |
| method | `AIContextPacker.pack(sources:)` | `Grounding/AIContextPack.swift:102` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `AIContextQualityTests.packedContextRoundTrip` (+1) |
| method | `AIContextPacker.directAnswer(from:maxSentences:)` | `Grounding/AIContextPack.swift:181` | `AIContextQualityTests.directAnswerExtractive`, `VerificationSchedulerAndContextTests.packerStats` |
| struct | `CitationGraph` | `Grounding/CitationGraph.swift:4` | `AIContextQualityTests.citationsCarryGroundingSignals`, `AIContextQualityTests.packedContextRoundTrip`, `GroundingAndResearchTests.testCitationGraphParsing` (+4) |
| init | `CitationGraph.init(sources:)` | `Grounding/CitationGraph.swift:8` | `AIContextQualityTests.citationsCarryGroundingSignals`, `AIContextQualityTests.packedContextRoundTrip`, `GroundingAndResearchTests.testCitationGraphParsing` (+3) |
| method | `CitationGraph.register(source:index:)` | `Grounding/CitationGraph.swift:15` | `AIContextQualityTests.citationsCarryGroundingSignals`, `VerificationGapCoverageTests.robotsRules` |
| type.method | `CitationGraph.tag(sourceIndex:passageIndex:)` | `Grounding/CitationGraph.swift:24` | `GroundingAndResearchTests.testCitationGraphParsing` |
| struct | `CitationGraph.CitationReference` | `Grounding/CitationGraph.swift:29` | `GroundingAndResearchTests.testCitationGraphHallucinationDetection`, `Group4SearchHardeningTests.citationVerifyFailsClosedOnPassage`, `VerificationGapCoverageTests.remainingProperties` (+1) |
| property | `CitationGraph.CitationReference.rawToken` | `Grounding/CitationGraph.swift:30` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.resolveCitations` |
| property | `CitationGraph.CitationReference.sourceIndex` | `Grounding/CitationGraph.swift:31` | `GroundingAndResearchTests.testCitationGraphParsing`, `VerificationGapCoverageTests.remainingProperties` |
| property | `CitationGraph.CitationReference.passageIndex` | `Grounding/CitationGraph.swift:32` | `VerificationGapCoverageTests.remainingProperties` |
| init | `CitationGraph.CitationReference.init(rawToken:sourceIndex:passageIndex:)` | `Grounding/CitationGraph.swift:34` | `GroundingAndResearchTests.testCitationGraphHallucinationDetection`, `Group4SearchHardeningTests.citationVerifyFailsClosedOnPassage`, `VerificationGapCoverageTests.remainingProperties` (+1) |
| method | `CitationGraph.parseCitations(from:)` | `Grounding/CitationGraph.swift:42` | `AIContextQualityTests.citationsCarryGroundingSignals`, `AIContextQualityTests.packedContextRoundTrip`, `GroundingAndResearchTests.testCitationGraphParsing` |
| method | `CitationGraph.verify(citations:)` | `Grounding/CitationGraph.swift:82` | `AIContextQualityTests.packedContextRoundTrip`, `GroundingAndResearchTests.testCitationGraphParsing`, `GroundingAndResearchTests.testCitationGraphHallucinationDetection` (+1) |
| method | `CitationGraph.resolve(citations:)` | `Grounding/CitationGraph.swift:101` | `AIContextQualityTests.citationsCarryGroundingSignals`, `GroundingAndResearchTests.testCitationGraphParsing`, `Group4SearchHardeningTests.citationVerifyFailsClosedOnPassage` |
| method | `CitationGraph.resolveCitations(in:)` | `Grounding/CitationGraph.swift:137` | `VerificationSchedulerAndContextTests.resolveCitations` |
| struct | `ContextBuilder` | `Grounding/ContextBuilder.swift:5` | `AIContextQualityTests.packedContextRoundTrip`, `AnswerQualityEvalTests.injectionNeutralized`, `AnswerQualityEvalTests.truncationDeterministic` (+4) |
| property | `ContextBuilder.maxTokens` | `Grounding/ContextBuilder.swift:6` | `VerificationGapCoverageTests.answerQuality` |
| property | `ContextBuilder.charsPerToken` | `Grounding/ContextBuilder.swift:7` | `VerificationGapCoverageTests.answerQuality` |
| init | `ContextBuilder.init(maxTokens:charsPerToken:)` | `Grounding/ContextBuilder.swift:9` | `AIContextQualityTests.packedContextRoundTrip`, `AnswerQualityEvalTests.injectionNeutralized`, `GroundingAndResearchTests.testContextBuilderPromptInjectionDefense` (+3) |
| init | `ContextBuilder.init(maxCharacters:)` | `Grounding/ContextBuilder.swift:14` | `AnswerQualityEvalTests.injectionNeutralized`, `AnswerQualityEvalTests.truncationDeterministic`, `VerificationGapCoverageTests.answerQuality` |
| method | `ContextBuilder.buildContext(from:query:)` | `Grounding/ContextBuilder.swift:20` | `AIContextQualityTests.packedContextRoundTrip`, `GroundingAndResearchTests.testContextBuilderPromptInjectionDefense`, `GroundingAndResearchTests.testContextBuilderTokenBudget` |
| method | `ContextBuilder.buildContext(from:)` | `Grounding/ContextBuilder.swift:49` | `AIContextQualityTests.packedContextRoundTrip`, `GroundingAndResearchTests.testContextBuilderPromptInjectionDefense`, `GroundingAndResearchTests.testContextBuilderTokenBudget` |
| method | `ContextBuilder.wrapInReferenceData(_:)` | `Grounding/ContextBuilder.swift:79` | `Group4SearchHardeningTests.groundingSanitizes` |
| method | `ContextBuilder.sanitizeText(_:)` | `Grounding/ContextBuilder.swift:90` | `AnswerQualityEvalTests.injectionNeutralized`, `Group4SearchHardeningTests.groundingSanitizes` |
| struct | `Citation` | `Models/Citation.swift:4` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.keyNormalization`, `ArchonSearchClientTests.chatMessageSemantics` (+10) |
| property | `Citation.id` | `Models/Citation.swift:5` | `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.researchReport` (+6) |
| property | `Citation.label` | `Models/Citation.swift:6` | `ArchonSearchClientTests.chatMessageSemantics`, `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationCoreModelsTests.citation` (+5) |
| property | `Citation.sourceID` | `Models/Citation.swift:7` | `VerificationCoreModelsTests.simpleModels`, `VerificationOrchestrationTests.researchHappyPath`, `VerificationSchedulerAndContextTests.resolveCitations` |
| property | `Citation.passageID` | `Models/Citation.swift:8` | `CoreModelsPersistenceTests.testModels`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation` (+1) |
| property | `Citation.url` | `Models/Citation.swift:9` | `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation`, `VerificationOrchestrationTests.researchHappyPath` (+7) |
| property | `Citation.title` | `Models/Citation.swift:10` | `CoreModelsPersistenceTests.testModels`, `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationCoreModelsTests.citation` (+9) |
| property | `Citation.snippet` | `Models/Citation.swift:11` | `VerificationCoreModelsTests.citation`, `VerificationCoreModelsTests.matchCitations`, `VerificationOrchestrationTests.researchHappyPath` (+4) |
| property | `Citation.publishedAt` | `Models/Citation.swift:13` | `VerificationCoreModelsTests.source`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation` (+2) |
| property | `Citation.authority` | `Models/Citation.swift:15` | `VerificationCoreModelsTests.source`, `VerificationCoreModelsTests.citation`, `VerificationSchedulerAndContextTests.resolveCitations` |
| init | `Citation.init(id:label:sourceID:passageID:url:title:snippet:publishedAt:authority:)` | `Models/Citation.swift:17` | `ArchonSearchClientTests.chatMessageSemantics`, `CoreModelsPersistenceTests.testModels`, `CoreModelsPersistenceTests.testDatabaseAndRepositories` (+6) |
| init | `Citation.init(index:sourceURLString:snippet:)` | `Models/Citation.swift:40` | `CoreModelsPersistenceTests.testModels`, `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationCoreModelsTests.citation` (+2) |
| property | `Citation.index` | `Models/Citation.swift:53` | `CoreModelsPersistenceTests.testModels`, `VerificationCoreModelsTests.citation` |
| property | `Citation.sourceURLString` | `Models/Citation.swift:59` | `ArchonSearchTests.citationMatching`, `VerificationCoreModelsTests.citation`, `VerificationCoreModelsTests.matchCitations` |
| struct | `ResearchOutput` | `Models/ResearchOutput.swift:4` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchOutput.data` | `Models/ResearchOutput.swift:5` | `VerificationCoreModelsTests.configurationRejectsUnknownRoutingMode`, `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchOutput.citations` | `Models/ResearchOutput.swift:6` | `VerificationCoreModelsTests.researchReport`, `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchOutput.searchPathNodes` | `Models/ResearchOutput.swift:7` | `VerificationCoreModelsTests.genericOutputs` |
| init | `ResearchOutput.init(data:citations:searchPathNodes:)` | `Models/ResearchOutput.swift:9` | `VerificationCoreModelsTests.genericOutputs` |
| struct | `ResearchNode` | `Models/ResearchOutput.swift:17` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchNode.urlString` | `Models/ResearchOutput.swift:18` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchNode.status` | `Models/ResearchOutput.swift:19` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchNode.priority` | `Models/ResearchOutput.swift:20` | `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchNode.parentURLString` | `Models/ResearchOutput.swift:21` | `VerificationCoreModelsTests.genericOutputs` |
| init | `ResearchNode.init(urlString:status:priority:parentURLString:)` | `Models/ResearchOutput.swift:23` | `VerificationCoreModelsTests.genericOutputs` |
| struct | `ResearchReport` | `Models/ResearchReport.swift:4` | `CoreModelsPersistenceTests.testModels`, `VerificationCoreModelsTests.researchReport`, `VerificationGapCoverageTests.remainingProperties` |
| struct | `ResearchReport.Section` | `Models/ResearchReport.swift:7` | `VerificationCoreModelsTests.researchReport` |
| property | `ResearchReport.Section.id` | `Models/ResearchReport.swift:8` | `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.researchReport` |
| property | `ResearchReport.Section.heading` | `Models/ResearchReport.swift:9` | `VerificationCoreModelsTests.researchReport` |
| property | `ResearchReport.Section.content` | `Models/ResearchReport.swift:10` | `VerificationCoreModelsTests.researchReport` |
| property | `ResearchReport.Section.citations` | `Models/ResearchReport.swift:11` | `VerificationCoreModelsTests.researchReport`, `VerificationCoreModelsTests.genericOutputs` |
| init | `ResearchReport.Section.init(id:heading:content:citations:)` | `Models/ResearchReport.swift:13` | `VerificationCoreModelsTests.researchReport` |
| property | `ResearchReport.query` | `Models/ResearchReport.swift:26` | `CoreModelsPersistenceTests.testModels`, `VerificationCoreModelsTests.genericOutputs`, `VerificationGapCoverageTests.answerQuality` (+1) |
| property | `ResearchReport.summary` | `Models/ResearchReport.swift:27` | `VerificationGapCoverageTests.remainingProperties` |
| property | `ResearchReport.sections` | `Models/ResearchReport.swift:28` | `VerificationCoreModelsTests.researchReport` |
| property | `ResearchReport.sources` | `Models/ResearchReport.swift:29` | `VerificationCoreModelsTests.researchReport` |
| property | `ResearchReport.citations` | `Models/ResearchReport.swift:30` | `VerificationCoreModelsTests.researchReport`, `VerificationCoreModelsTests.genericOutputs` |
| property | `ResearchReport.diagnostics` | `Models/ResearchReport.swift:31` | `VerificationCoreModelsTests.researchReport` |
| init | `ResearchReport.init(query:summary:sections:sources:citations:diagnostics:)` | `Models/ResearchReport.swift:33` | `CoreModelsPersistenceTests.testModels`, `VerificationCoreModelsTests.researchReport`, `VerificationGapCoverageTests.remainingProperties` |
| struct | `ScrapedPageData` | `Models/ScrapedPageData.swift:4` | `ArchonSearchTests.citationMatching`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.matchCitations` |
| property | `ScrapedPageData.url` | `Models/ScrapedPageData.swift:5` | `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation` |
| property | `ScrapedPageData.text` | `Models/ScrapedPageData.swift:6` | `ArchonSearchTests.scraperSelectorFiltering`, `ArchonSearchTests.scraperSelectorEdgeCases`, `VerificationCoreModelsTests.simpleModels` |
| init | `ScrapedPageData.init(url:text:)` | `Models/ScrapedPageData.swift:8` | `ArchonSearchTests.citationMatching`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.matchCitations` |
| struct | `SearchResult` | `Models/SearchResult.swift:4` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.resultEffectiveDate`, `ArchonSearchEdgeCasesTests.cancellation` (+15) |
| property | `SearchResult.id` | `Models/SearchResult.swift:5` | `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.removeAndRebuild`, `VerificationCoreModelsTests.searchResult` (+8) |
| property | `SearchResult.title` | `Models/SearchResult.swift:6` | `ExtendedSearchTests.testResultCodables`, `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchEngineTests.compositeFallbackOnFailure` (+11) |
| property | `SearchResult.url` | `Models/SearchResult.swift:7` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilParity`, `EmbeddingRerankTests.nilSimilarityParity` (+20) |
| property | `SearchResult.snippet` | `Models/SearchResult.swift:8` | `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchTests.testDuckDuckGoHTMLParsing`, `SearXNGAdapterTests.clientSearchMapping` (+4) |
| property | `SearchResult.publishedAt` | `Models/SearchResult.swift:9` | `AIContextQualityTests.citationsCarryGroundingSignals`, `SearchRankingTests.filters`, `VerificationCoreModelsTests.source` (+2) |
| property | `SearchResult.lastModified` | `Models/SearchResult.swift:12` | `VerificationCoreModelsTests.source` |
| property | `SearchResult.canonicalURL` | `Models/SearchResult.swift:14` | `VerificationCoreModelsTests.searchResult` |
| property | `SearchResult.score` | `Models/SearchResult.swift:15` | `AIContextQualityTests.chunkerRanksAnswerAboveBoilerplate`, `AIContextQualityTests.chunkerBlendsSemanticScore`, `AIContextQualityTests.hostAuthorityTiers` (+13) |
| property | `SearchResult.engine` | `Models/SearchResult.swift:16` | `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchEngineTests.compositeFallbackOnFailure`, `OnDeviceSearchEngineTests.compositePrimarySuccess` (+3) |
| property | `SearchResult.highlights` | `Models/SearchResult.swift:17` | `ArchonSearchEdgeCasesTests.highlightPolicy`, `ExtendedSearchTests.testHTMLContentExtraction`, `ExtendedSearchTests.testResultCodables` (+3) |
| property | `SearchResult.effectiveDate` | `Models/SearchResult.swift:20` | `AIContextQualityTests.resultEffectiveDate`, `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.source` |
| property | `SearchResult.domain` | `Models/SearchResult.swift:22` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.citationsCarryGroundingSignals`, `AIContextQualityTests.sourceDecodingIsMigrationSafe` (+2) |
| property | `SearchResult.hostAuthority` | `Models/SearchResult.swift:25` | `AIContextQualityTests.hostAuthorityTiers`, `VerificationCoreModelsTests.searchResult` |
| property | `SearchResult.effectiveURL` | `Models/SearchResult.swift:27` | `AIContextQualityTests.hostAuthorityTiers`, `VerificationCoreModelsTests.searchResult` |
| init | `SearchResult.init(id:title:url:snippet:publishedAt:lastModified:canonicalURL:score:engine:highlights:)` | `Models/SearchResult.swift:29` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.resultEffectiveDate`, `EmbeddingRerankTests.charBound` (+12) |
| init | `SearchResult.init(id:url:title:snippet:highlights:publishedAt:lastModified:canonicalURL:score:engine:)` | `Models/SearchResult.swift:54` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.resultEffectiveDate`, `EmbeddingRerankTests.charBound` (+12) |
| struct | `Source` | `Models/Source.swift:4` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `AIContextQualityTests.directAnswerExtractive` (+17) |
| property | `Source.id` | `Models/Source.swift:5` | `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.researchReport` (+6) |
| property | `Source.url` | `Models/Source.swift:6` | `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation`, `VerificationGapCoverageTests.rankWithSimilarity` (+9) |
| property | `Source.title` | `Models/Source.swift:7` | `AgentReachTests.payloadParsers`, `AgentReachTests.orderedFallbackAndTerminalErrors`, `CoreModelsPersistenceTests.testModels` (+13) |
| property | `Source.passages` | `Models/Source.swift:8` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `CoreModelsPersistenceTests.testModels` (+4) |
| property | `Source.retrievedAt` | `Models/Source.swift:9` | `VerificationSchedulerAndContextTests.sourceRepository` |
| property | `Source.publishedAt` | `Models/Source.swift:11` | `AIContextQualityTests.citationsCarryGroundingSignals`, `AgentReachTests.payloadParsers`, `VerificationCoreModelsTests.source` (+4) |
| property | `Source.lastModified` | `Models/Source.swift:13` | `VerificationCoreModelsTests.source` |
| property | `Source.authority` | `Models/Source.swift:15` | `AIContextQualityTests.citationsCarryGroundingSignals`, `AIContextQualityTests.sourceDecodingIsMigrationSafe`, `VerificationCoreModelsTests.source` (+2) |
| property | `Source.domain` | `Models/Source.swift:17` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.citationsCarryGroundingSignals`, `AIContextQualityTests.sourceDecodingIsMigrationSafe` (+4) |
| init | `Source.init(id:url:title:passages:retrievedAt:publishedAt:lastModified:authority:domain:)` | `Models/Source.swift:19` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `AIContextQualityTests.directAnswerExtractive` (+15) |
| property | `Source.effectiveDate` | `Models/Source.swift:42` | `AIContextQualityTests.resultEffectiveDate`, `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.source` |
| init | `Source.init(from:)` | `Models/Source.swift:49` | `AIContextQualityTests.directAnswerExtractive`, `AIContextQualityTests.citationsCarryGroundingSignals`, `AIContextQualityTests.packedContextRoundTrip` (+5) |
| method | `Source.encode(to:)` | `Models/Source.swift:63` | `VerificationGapCoverageTests.remainingProperties` * |
| struct | `SourcePassage` | `Models/SourcePassage.swift:4` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `AIContextQualityTests.directAnswerExtractive` (+11) |
| property | `SourcePassage.id` | `Models/SourcePassage.swift:5` | `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.researchReport` (+3) |
| property | `SourcePassage.sourceID` | `Models/SourcePassage.swift:6` | `VerificationCoreModelsTests.simpleModels`, `VerificationSchedulerAndContextTests.resolveCitations` |
| property | `SourcePassage.passageID` | `Models/SourcePassage.swift:7` | `CoreModelsPersistenceTests.testModels`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation` (+1) |
| property | `SourcePassage.text` | `Models/SourcePassage.swift:8` | `AIContextQualityTests.chunkerRanksAnswerAboveBoilerplate`, `AIContextQualityTests.chunkerFiltersAndFailsSafe`, `AIContextQualityTests.packerBudgetsAndStats` (+8) |
| property | `SourcePassage.score` | `Models/SourcePassage.swift:9` | `AIContextQualityTests.chunkerRanksAnswerAboveBoilerplate`, `AIContextQualityTests.chunkerBlendsSemanticScore`, `AIContextQualityTests.hostAuthorityTiers` (+5) |
| init | `SourcePassage.init(id:sourceID:passageID:text:score:)` | `Models/SourcePassage.swift:11` | `AIContextQualityTests.packerBudgetsAndStats`, `AIContextQualityTests.packerDropsLowRelevance`, `AIContextQualityTests.directAnswerExtractive` (+11) |
| struct | `WebDocument` | `Models/WebDocument.swift:4` | `CoreModelsPersistenceTests.testModels`, `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `Crawl4AIAdapterTests.clientCrawlSuccess` (+3) |
| property | `WebDocument.id` | `Models/WebDocument.swift:5` | `VerificationCoreModelsTests.searchResult`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.researchReport` (+3) |
| property | `WebDocument.url` | `Models/WebDocument.swift:6` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `Crawl4AIAdapterTests.clientCrawlFailure`, `VerificationCoreModelsTests.simpleModels` (+6) |
| property | `WebDocument.title` | `Models/WebDocument.swift:7` | `CoreModelsPersistenceTests.testModels`, `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `Crawl4AIAdapterTests.clientCrawlSuccess` (+10) |
| property | `WebDocument.text` | `Models/WebDocument.swift:8` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `VerificationCoreModelsTests.simpleModels`, `VerificationSchedulerAndContextTests.outputLimits` (+6) |
| property | `WebDocument.markdown` | `Models/WebDocument.swift:9` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `VerificationCoreModelsTests.simpleModels`, `VerificationSchedulerAndContextTests.records` (+2) |
| property | `WebDocument.publishedAt` | `Models/WebDocument.swift:10` | `VerificationCoreModelsTests.source`, `VerificationCoreModelsTests.simpleModels`, `VerificationCoreModelsTests.citation` (+2) |
| property | `WebDocument.metadata` | `Models/WebDocument.swift:11` | `Crawl4AIAdapterTests.clientCrawlSuccess`, `VerificationCoreModelsTests.simpleModels`, `VerificationSchedulerAndContextTests.cacheRepository` (+1) |
| init | `WebDocument.init(id:url:title:text:markdown:publishedAt:metadata:)` | `Models/WebDocument.swift:13` | `CoreModelsPersistenceTests.testModels`, `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `GroundingAndResearchTests.testContextBuilderTokenBudget` (+2) |
| method | `ArchonSearch.startMonitor(query:cadence:source:maxResults:livecrawl:webhookURL:)` | `Monitor/ArchonSearch+Monitor.swift:7` | `ArchonSearchFeaturesTests.monitorLifecycle`, `VerificationOrchestrationTests.configurationSanitised`, `VerificationOrchestrationTests.failureEvents` |
| class | `ArchonSearchMonitor` | `Monitor/ArchonSearchMonitor.swift:6` | `ArchonSearchFeaturesTests.monitorLifecycle`, `ExtendedSearchTests.monitorWebhookBoundary`, `VerificationOrchestrationTests.searchAnswer` (+3) |
| struct | `ArchonSearchMonitor.Configuration` | `Monitor/ArchonSearchMonitor.swift:7` | `ArchonSearchEdgeCasesTests.minHashEdges`, `ArchonSearchEdgeCasesTests.configFactories`, `VerificationCoreModelsTests.configurationCodable` (+1) |
| property | `ArchonSearchMonitor.Configuration.query` | `Monitor/ArchonSearchMonitor.swift:8` | `VerificationCoreModelsTests.genericOutputs`, `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.configurationSanitised` |
| property | `ArchonSearchMonitor.Configuration.cadence` | `Monitor/ArchonSearchMonitor.swift:9` | `VerificationOrchestrationTests.configurationSanitised` |
| property | `ArchonSearchMonitor.Configuration.source` | `Monitor/ArchonSearchMonitor.swift:10` | `VerificationOrchestrationTests.configurationSanitised` |
| property | `ArchonSearchMonitor.Configuration.maxResults` | `Monitor/ArchonSearchMonitor.swift:11` | `VerificationCoreModelsTests.defaultConfiguration`, `VerificationCoreModelsTests.onDeviceFactory`, `VerificationOrchestrationTests.configurationSanitised` |
| property | `ArchonSearchMonitor.Configuration.livecrawl` | `Monitor/ArchonSearchMonitor.swift:12` | `VerificationOrchestrationTests.configurationSanitised` |
| property | `ArchonSearchMonitor.Configuration.webhookURL` | `Monitor/ArchonSearchMonitor.swift:13` | `VerificationOrchestrationTests.configurationSanitised` |
| init | `ArchonSearchMonitor.Configuration.init(query:cadence:source:maxResults:livecrawl:webhookURL:)` | `Monitor/ArchonSearchMonitor.swift:15` | `VerificationOrchestrationTests.configurationSanitised` |
| struct | `ArchonSearchMonitor.Event` | `Monitor/ArchonSearchMonitor.swift:25` | `ArchonSearchFeaturesTests.monitorLifecycle`, `VerificationOrchestrationTests.failureEvents` |
| property | `ArchonSearchMonitor.Event.timestamp` | `Monitor/ArchonSearchMonitor.swift:26` | `VerificationOrchestrationTests.lifecycle`, `VerificationOrchestrationTests.failureEvents`, `VerificationOrchestrationTests.chatMessage` |
| property | `ArchonSearchMonitor.Event.newResults` | `Monitor/ArchonSearchMonitor.swift:27` | `ArchonSearchFeaturesTests.monitorLifecycle`, `VerificationOrchestrationTests.lifecycle`, `VerificationOrchestrationTests.failureEvents` |
| init | `ArchonSearchMonitor.Event.init(timestamp:newResults:)` | `Monitor/ArchonSearchMonitor.swift:29` | `VerificationOrchestrationTests.failureEvents` |
| property | `ArchonSearchMonitor.configuration` | `Monitor/ArchonSearchMonitor.swift:35` | `ExtendedSearchTests.monitorWebhookBoundary`, `VerificationOrchestrationTests.defaults`, `VerificationOrchestrationTests.compositeUnderZeroCloud` (+1) |
| property | `ArchonSearchMonitor.events` | `Monitor/ArchonSearchMonitor.swift:36` | `ArchonSearchFeaturesTests.monitorLifecycle`, `VerificationOrchestrationTests.lifecycle`, `VerificationOrchestrationTests.failureEvents` |
| init | `ArchonSearchMonitor.init(searchEngine:configuration:)` | `Monitor/ArchonSearchMonitor.swift:41` | `ExtendedSearchTests.monitorWebhookBoundary`, `VerificationOrchestrationTests.lifecycle` |
| method | `ArchonSearchMonitor.start()` | `Monitor/ArchonSearchMonitor.swift:61` | `ArchonSearchFeaturesTests.monitorLifecycle`, `VerificationOrchestrationTests.lifecycle`, `VerificationOrchestrationTests.failureEvents` |
| method | `ArchonSearchMonitor.stop()` | `Monitor/ArchonSearchMonitor.swift:101` | `ArchonSearchFeaturesTests.monitorLifecycle`, `VerificationOrchestrationTests.lifecycle`, `VerificationOrchestrationTests.failureEvents` |
| struct | `ExtractedArticle` | `NativeReader/ExtractedArticle.swift:4` | `VerificationSchedulerAndContextTests.articleModels` |
| property | `ExtractedArticle.title` | `NativeReader/ExtractedArticle.swift:5` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records` (+5) |
| property | `ExtractedArticle.author` | `NativeReader/ExtractedArticle.swift:6` | `VerificationSchedulerAndContextTests.articleModels` |
| property | `ExtractedArticle.publishedAt` | `NativeReader/ExtractedArticle.swift:7` | `VerificationSchedulerAndContextTests.resolveCitations`, `VerificationSchedulerAndContextTests.articleModels` |
| property | `ExtractedArticle.headings` | `NativeReader/ExtractedArticle.swift:8` | `VerificationSchedulerAndContextTests.articleModels` |
| property | `ExtractedArticle.text` | `NativeReader/ExtractedArticle.swift:9` | `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.cacheRepository` (+4) |
| property | `ExtractedArticle.markdown` | `NativeReader/ExtractedArticle.swift:10` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.cacheRepository`, `VerificationSchedulerAndContextTests.articleModels` |
| property | `ExtractedArticle.metadata` | `NativeReader/ExtractedArticle.swift:11` | `VerificationSchedulerAndContextTests.cacheRepository`, `VerificationSchedulerAndContextTests.articleModels` |
| init | `ExtractedArticle.init(title:author:publishedAt:headings:text:markdown:metadata:)` | `NativeReader/ExtractedArticle.swift:13` | `VerificationSchedulerAndContextTests.articleModels` |
| class | `NativeReader` | `NativeReader/NativeReader.swift:5` | `Group4SearchHardeningTests.extractorSeamIsInjectable`, `NativeReaderAndRouterTests.testRouterHealthReport`, `NativeReaderAndRouterTests.testRouterNativeOnlyMode` (+6) |
| type.property | `NativeReader.minimumBodyCharacters` | `NativeReader/NativeReader.swift:6` | `VerificationNetworkedPipelineTests.nativeReaderStatic`, `VerificationNetworkedPipelineTests.nativeReaderRealExtractor` |
| init | `NativeReader.init(session:extractor:timeout:)` | `NativeReader/NativeReader.swift:12` | `Group4SearchHardeningTests.extractorSeamIsInjectable`, `NativeReaderAndRouterTests.testRouterHealthReport`, `NativeReaderAndRouterTests.testRouterNativeOnlyMode` (+5) |
| method | `NativeReader.read(url:)` | `NativeReader/NativeReader.swift:26` | `NativeReaderAndRouterTests.testRouterNativeOnlyMode`, `NativeReaderAndRouterTests.testRouterCrawlerOnlyFailsWithoutClient`, `VerificationNetworkedPipelineTests.nativeReaderStatic` (+5) |
| class | `ReadabilityWebKitBridge` | `NativeReader/ReadabilityWebKitBridge.swift:7` | `VerificationNetworkedPipelineTests.health`, `VerificationNetworkedPipelineTests.readerPolicy` |
| method | `ReadabilityWebKitBridge.extract(url:timeout:)` | `NativeReader/ReadabilityWebKitBridge.swift:20` | `VerificationNetworkedPipelineTests.readerPolicy` |
| method | `ReadabilityWebKitBridge.webView(_:didFinish:)` | `NativeReader/ReadabilityWebKitBridge.swift:79` | — not covered |
| method | `ReadabilityWebKitBridge.webView(_:didFail:withError:)` | `NativeReader/ReadabilityWebKitBridge.swift:86` | — not covered |
| method | `ReadabilityWebKitBridge.webView(_:didFailProvisionalNavigation:withError:)` | `NativeReader/ReadabilityWebKitBridge.swift:93` | — not covered |
| struct | `SwiftSoupArticleExtractor` | `NativeReader/SwiftSoupArticleExtractor.swift:9` | `NativeReaderAndRouterTests.testSwiftSoupArticleExtractor`, `VerificationSchedulerAndContextTests.articleModels` |
| init | `SwiftSoupArticleExtractor.init()` | `NativeReader/SwiftSoupArticleExtractor.swift:10` | `NativeReaderAndRouterTests.testSwiftSoupArticleExtractor`, `VerificationSchedulerAndContextTests.articleModels` |
| method | `SwiftSoupArticleExtractor.extract(html:url:)` | `NativeReader/SwiftSoupArticleExtractor.swift:12` | `NativeReaderAndRouterTests.testSwiftSoupArticleExtractor`, `VerificationSchedulerAndContextTests.articleModels` |
| method | `SwiftSoupArticleExtractor.extractArticle(from:url:)` | `NativeReader/SwiftSoupArticleExtractor.swift:20` | `NativeReaderAndRouterTests.testSwiftSoupArticleExtractor`, `VerificationSchedulerAndContextTests.articleModels` |
| method | `ArchonSearch.research(query:extracting:maxPages:source:scrapeConfig:deepResearchDepth:timeout:)` | `Orchestrator/ArchonSearch+Crawl.swift:8` | `ArchonSearchTests.orchestratorBudgets`, `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits` (+4) |
| class | `ArchonSearch` | `Orchestrator/ArchonSearch.swift:8` | `AgentReachTests.agentToolsSchemaAndExecution`, `AgentSearchToolsTests.testLocalSearchExecution`, `AgentSearchToolsTests.testLocalDeepResearchEvidenceCollection` (+13) |
| init | `ArchonSearch.init(structuredExtractionHandler:localWorkspaceRoots:)` | `Orchestrator/ArchonSearch.swift:21` | `AgentReachTests.agentToolsSchemaAndExecution`, `AgentSearchToolsTests.testLocalSearchExecution`, `AgentSearchToolsTests.testLocalDeepResearchEvidenceCollection` (+11) |
| class | `SearchDatabase` | `Persistence/SearchDatabase.swift:5` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationOrchestrationTests.compositeUnderZeroCloud`, `VerificationSchedulerAndContextTests.databaseOnDisk` (+3) |
| property | `SearchDatabase.dbWriter` | `Persistence/SearchDatabase.swift:6` | `VerificationSchedulerAndContextTests.databaseOnDisk` |
| init | `SearchDatabase.init(databasePath:inMemory:)` | `Persistence/SearchDatabase.swift:8` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationOrchestrationTests.compositeUnderZeroCloud`, `VerificationSchedulerAndContextTests.databaseOnDisk` (+3) |
| init | `SearchDatabase.init(dbWriter:)` | `Persistence/SearchDatabase.swift:31` | `VerificationSchedulerAndContextTests.databaseOnDisk` |
| type.method | `SearchDatabase.setupSchema(_:)` | `Persistence/SearchDatabase.swift:36` | `VerificationSchedulerAndContextTests.databaseOnDisk` |
| method | `SearchDatabase.read(_:)` | `Persistence/SearchDatabase.swift:91` | `VerificationOrchestrationTests.zeroCloudFacade`, `VerificationSchedulerAndContextTests.databaseOnDisk`, `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `SearchDatabase.write(_:)` | `Persistence/SearchDatabase.swift:95` | `VerificationOrchestrationTests.lifecycle`, `VerificationSchedulerAndContextTests.legacyDequeueDrainsLargeQueue`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` (+2) |
| struct | `ConversationRecord` | `Persistence/SearchRecords.swift:4` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| type.property | `ConversationRecord.databaseTableName` | `Persistence/SearchRecords.swift:5` | `VerificationSchedulerAndContextTests.records` |
| property | `ConversationRecord.id` | `Persistence/SearchRecords.swift:7` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.conversationRepository`, `VerificationSchedulerAndContextTests.sourceRepository` |
| property | `ConversationRecord.title` | `Persistence/SearchRecords.swift:8` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records` (+5) |
| property | `ConversationRecord.createdAt` | `Persistence/SearchRecords.swift:9` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| property | `ConversationRecord.updatedAt` | `Persistence/SearchRecords.swift:10` | `VerificationSchedulerAndContextTests.records` |
| init | `ConversationRecord.init(id:title:createdAt:updatedAt:)` | `Persistence/SearchRecords.swift:12` | `VerificationSchedulerAndContextTests.records` |
| struct | `MessageRecord` | `Persistence/SearchRecords.swift:20` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| type.property | `MessageRecord.databaseTableName` | `Persistence/SearchRecords.swift:21` | `VerificationSchedulerAndContextTests.records` |
| property | `MessageRecord.id` | `Persistence/SearchRecords.swift:23` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.conversationRepository`, `VerificationSchedulerAndContextTests.sourceRepository` |
| property | `MessageRecord.conversationId` | `Persistence/SearchRecords.swift:24` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| property | `MessageRecord.role` | `Persistence/SearchRecords.swift:25` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.conversationRepository` |
| property | `MessageRecord.content` | `Persistence/SearchRecords.swift:26` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.conversationRepository` |
| property | `MessageRecord.createdAt` | `Persistence/SearchRecords.swift:27` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| init | `MessageRecord.init(id:conversationId:role:content:createdAt:)` | `Persistence/SearchRecords.swift:29` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| struct | `SearchSessionRecord` | `Persistence/SearchRecords.swift:38` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| type.property | `SearchSessionRecord.databaseTableName` | `Persistence/SearchRecords.swift:39` | `VerificationSchedulerAndContextTests.records` |
| property | `SearchSessionRecord.id` | `Persistence/SearchRecords.swift:41` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.conversationRepository`, `VerificationSchedulerAndContextTests.sourceRepository` |
| property | `SearchSessionRecord.conversationId` | `Persistence/SearchRecords.swift:42` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| property | `SearchSessionRecord.query` | `Persistence/SearchRecords.swift:43` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| property | `SearchSessionRecord.createdAt` | `Persistence/SearchRecords.swift:44` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| property | `SearchSessionRecord.searchDiagnosticsJson` | `Persistence/SearchRecords.swift:45` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| init | `SearchSessionRecord.init(id:conversationId:query:createdAt:searchDiagnosticsJson:)` | `Persistence/SearchRecords.swift:47` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.databaseOnDisk` |
| struct | `SourceRecord` | `Persistence/SearchRecords.swift:56` | `VerificationSchedulerAndContextTests.records` |
| type.property | `SourceRecord.databaseTableName` | `Persistence/SearchRecords.swift:57` | `VerificationSchedulerAndContextTests.records` |
| property | `SourceRecord.id` | `Persistence/SearchRecords.swift:59` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.conversationRepository`, `VerificationSchedulerAndContextTests.sourceRepository` |
| property | `SourceRecord.sessionId` | `Persistence/SearchRecords.swift:60` | `VerificationSchedulerAndContextTests.records` |
| property | `SourceRecord.url` | `Persistence/SearchRecords.swift:61` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.sourceRepository`, `VerificationSchedulerAndContextTests.cacheRepository` (+2) |
| property | `SourceRecord.title` | `Persistence/SearchRecords.swift:62` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records` (+5) |
| property | `SourceRecord.passagesJson` | `Persistence/SearchRecords.swift:63` | `VerificationSchedulerAndContextTests.records` |
| property | `SourceRecord.retrievedAt` | `Persistence/SearchRecords.swift:64` | `VerificationSchedulerAndContextTests.sourceRepository` |
| init | `SourceRecord.init(id:sessionId:url:title:passagesJson:retrievedAt:)` | `Persistence/SearchRecords.swift:66` | `VerificationSchedulerAndContextTests.records` |
| struct | `CitationRecord` | `Persistence/SearchRecords.swift:76` | `VerificationSchedulerAndContextTests.records` |
| type.property | `CitationRecord.databaseTableName` | `Persistence/SearchRecords.swift:77` | `VerificationSchedulerAndContextTests.records` |
| property | `CitationRecord.id` | `Persistence/SearchRecords.swift:79` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.conversationRepository`, `VerificationSchedulerAndContextTests.sourceRepository` |
| property | `CitationRecord.sourceId` | `Persistence/SearchRecords.swift:80` | `VerificationSchedulerAndContextTests.records` |
| property | `CitationRecord.passageId` | `Persistence/SearchRecords.swift:81` | `VerificationSchedulerAndContextTests.records` |
| property | `CitationRecord.label` | `Persistence/SearchRecords.swift:82` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.sourceRepository`, `VerificationSchedulerAndContextTests.resolveCitations` |
| property | `CitationRecord.url` | `Persistence/SearchRecords.swift:83` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.sourceRepository`, `VerificationSchedulerAndContextTests.cacheRepository` (+2) |
| property | `CitationRecord.title` | `Persistence/SearchRecords.swift:84` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records` (+5) |
| property | `CitationRecord.snippet` | `Persistence/SearchRecords.swift:85` | `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.sourceRepository`, `VerificationSchedulerAndContextTests.resolveCitations` (+1) |
| init | `CitationRecord.init(id:sourceId:passageId:label:url:title:snippet:)` | `Persistence/SearchRecords.swift:87` | `VerificationSchedulerAndContextTests.records` |
| struct | `CacheEntryRecord` | `Persistence/SearchRecords.swift:98` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.cacheRepository` |
| type.property | `CacheEntryRecord.databaseTableName` | `Persistence/SearchRecords.swift:99` | `VerificationSchedulerAndContextTests.records` |
| property | `CacheEntryRecord.url` | `Persistence/SearchRecords.swift:101` | `VerificationGapCoverageTests.rankWithSimilarity`, `VerificationGapCoverageTests.robotsRules`, `VerificationSchedulerAndContextTests.records` (+4) |
| property | `CacheEntryRecord.title` | `Persistence/SearchRecords.swift:102` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.outputLimits` (+6) |
| property | `CacheEntryRecord.text` | `Persistence/SearchRecords.swift:103` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records` (+5) |
| property | `CacheEntryRecord.markdown` | `Persistence/SearchRecords.swift:104` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.cacheRepository` (+1) |
| property | `CacheEntryRecord.metadataJson` | `Persistence/SearchRecords.swift:105` | `VerificationSchedulerAndContextTests.records` |
| property | `CacheEntryRecord.cachedAt` | `Persistence/SearchRecords.swift:106` | `VerificationGapCoverageTests.remainingProperties` |
| property | `CacheEntryRecord.expiresAt` | `Persistence/SearchRecords.swift:107` | `VerificationSchedulerAndContextTests.records` |
| init | `CacheEntryRecord.init(url:title:text:markdown:metadataJson:cachedAt:expiresAt:)` | `Persistence/SearchRecords.swift:109` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.records` |
| protocol | `ConversationRepository` | `Persistence/SearchRepositories.swift:4` | `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `ConversationRepository.saveConversation(id:title:)` | `Persistence/SearchRepositories.swift:5` | `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `ConversationRepository.fetchConversation(id:)` | `Persistence/SearchRepositories.swift:6` | `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `ConversationRepository.saveMessage(id:conversationId:role:content:)` | `Persistence/SearchRepositories.swift:7` | `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `ConversationRepository.fetchMessages(conversationId:)` | `Persistence/SearchRepositories.swift:8` | `VerificationSchedulerAndContextTests.conversationRepository` |
| protocol | `SourceRepository` | `Persistence/SearchRepositories.swift:11` | `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `SourceRepository.saveSource(_:sessionId:)` | `Persistence/SearchRepositories.swift:12` | `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `SourceRepository.fetchSources(sessionId:)` | `Persistence/SearchRepositories.swift:13` | `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `SourceRepository.saveCitation(_:)` | `Persistence/SearchRepositories.swift:14` | `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `SourceRepository.fetchCitations(sourceId:)` | `Persistence/SearchRepositories.swift:15` | `VerificationSchedulerAndContextTests.sourceRepository` |
| protocol | `WebPageCacheRepository` | `Persistence/SearchRepositories.swift:18` | `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `WebPageCacheRepository.getCachedDocument(url:)` | `Persistence/SearchRepositories.swift:19` | `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `WebPageCacheRepository.setCachedDocument(_:ttl:)` | `Persistence/SearchRepositories.swift:20` | `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `WebPageCacheRepository.evictExpired()` | `Persistence/SearchRepositories.swift:21` | `VerificationSchedulerAndContextTests.cacheRepository` |
| class | `GRDBConversationRepository` | `Persistence/SearchRepositories.swift:24` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.conversationRepository` |
| init | `GRDBConversationRepository.init(database:)` | `Persistence/SearchRepositories.swift:26` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `GRDBConversationRepository.saveConversation(id:title:)` | `Persistence/SearchRepositories.swift:28` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `GRDBConversationRepository.fetchConversation(id:)` | `Persistence/SearchRepositories.swift:35` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `GRDBConversationRepository.saveMessage(id:conversationId:role:content:)` | `Persistence/SearchRepositories.swift:39` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.conversationRepository` |
| method | `GRDBConversationRepository.fetchMessages(conversationId:)` | `Persistence/SearchRepositories.swift:46` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.conversationRepository` |
| class | `GRDBSourceRepository` | `Persistence/SearchRepositories.swift:55` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.sourceRepository` |
| init | `GRDBSourceRepository.init(database:)` | `Persistence/SearchRepositories.swift:57` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `GRDBSourceRepository.saveSource(_:sessionId:)` | `Persistence/SearchRepositories.swift:59` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `GRDBSourceRepository.fetchSources(sessionId:)` | `Persistence/SearchRepositories.swift:68` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `GRDBSourceRepository.saveCitation(_:)` | `Persistence/SearchRepositories.swift:79` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.sourceRepository` |
| method | `GRDBSourceRepository.fetchCitations(sourceId:)` | `Persistence/SearchRepositories.swift:86` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.sourceRepository` |
| class | `GRDBCacheRepository` | `Persistence/SearchRepositories.swift:98` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.cacheRepository` |
| init | `GRDBCacheRepository.init(database:)` | `Persistence/SearchRepositories.swift:100` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `GRDBCacheRepository.getCachedDocument(url:)` | `Persistence/SearchRepositories.swift:102` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `GRDBCacheRepository.setCachedDocument(_:ttl:)` | `Persistence/SearchRepositories.swift:111` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `GRDBCacheRepository.evictExpired()` | `Persistence/SearchRepositories.swift:121` | `CoreModelsPersistenceTests.testDatabaseAndRepositories`, `VerificationSchedulerAndContextTests.cacheRepository` |
| method | `ArchonSearchClient.reach(_:configuration:)` | `Reach/AgentReach+ArchonSearch.swift:5` | `VerificationReachAndToolsTests.facades` |
| method | `ArchonSearchClient.reach(url:preferredBackend:configuration:)` | `Reach/AgentReach+ArchonSearch.swift:11` | `VerificationReachAndToolsTests.facades` |
| method | `ArchonSearchClient.reachSearch(channel:query:limit:preferredBackend:configuration:)` | `Reach/AgentReach+ArchonSearch.swift:17` | `VerificationReachAndToolsTests.facades` |
| method | `ArchonSearchClient.reachChannels()` | `Reach/AgentReach+ArchonSearch.swift:29` | `VerificationReachAndToolsTests.facades` |
| method | `ArchonSearch.reach(_:configuration:)` | `Reach/AgentReach+ArchonSearch.swift:36` | `VerificationReachAndToolsTests.facades` |
| method | `ArchonSearch.reach(url:preferredBackend:configuration:)` | `Reach/AgentReach+ArchonSearch.swift:42` | `VerificationReachAndToolsTests.facades` |
| method | `ArchonSearch.reachSearch(channel:query:limit:preferredBackend:configuration:)` | `Reach/AgentReach+ArchonSearch.swift:48` | `VerificationReachAndToolsTests.facades` |
| struct | `ReachChannelDescriptor` | `Reach/AgentReachClient.swift:7` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannelDescriptor.channel` | `Reach/AgentReachClient.swift:8` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.readRoutesByDomain` (+4) |
| property | `ReachChannelDescriptor.displayName` | `Reach/AgentReachClient.swift:9` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannelDescriptor.level` | `Reach/AgentReachClient.swift:10` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannelDescriptor.actions` | `Reach/AgentReachClient.swift:11` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannelDescriptor.domains` | `Reach/AgentReachClient.swift:12` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannelDescriptor.mayRequireLogin` | `Reach/AgentReachClient.swift:13` | `VerificationReachAndToolsTests.channelMetadata` |
| init | `ReachChannelDescriptor.init(channel:)` | `Reach/AgentReachClient.swift:15` | `VerificationReachAndToolsTests.channelMetadata` |
| class | `AgentReachClient` | `Reach/AgentReachClient.swift:26` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain` (+7) |
| property | `AgentReachClient.configuration` | `Reach/AgentReachClient.swift:27` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.agentReachTool` |
| init | `AgentReachClient.init(configuration:session:customBackends:)` | `Reach/AgentReachClient.swift:31` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.fallbackPolicy` (+6) |
| method | `AgentReachClient.channels()` | `Reach/AgentReachClient.swift:46` | `VerificationReachAndToolsTests.readRoutesByDomain` |
| method | `AgentReachClient.read(url:preferredBackend:)` | `Reach/AgentReachClient.swift:51` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.requestsAndResults` (+3) |
| method | `AgentReachClient.search(channel:query:limit:preferredBackend:)` | `Reach/AgentReachClient.swift:64` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` (+5) |
| method | `AgentReachClient.search(platforms:query:limit:)` | `Reach/AgentReachClient.swift:81` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` (+5) |
| method | `AgentReachClient.execute(_:)` | `Reach/AgentReachClient.swift:106` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.unsupportedAction`, `VerificationReachAndToolsTests.webSearchTool` (+2) |
| enum | `ReachChannelLevel` | `Reach/ReachChannel.swift:4` | `VerificationReachAndToolsTests.channelMetadata` |
| enum.case | `ReachChannelLevel.default` | `Reach/ReachChannel.swift:5` | `VerificationReachAndToolsTests.channelMetadata` |
| enum.case | `ReachChannelLevel.optional` | `Reach/ReachChannel.swift:6` | `VerificationReachAndToolsTests.channelMetadata` |
| enum.case | `ReachChannelLevel.experimental` | `Reach/ReachChannel.swift:7` | `VerificationReachAndToolsTests.channelMetadata` |
| enum | `ReachAction` | `Reach/ReachChannel.swift:11` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.search` | `Reach/ReachChannel.swift:12` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.requestsAndResults` (+4) |
| enum.case | `ReachAction.read` | `Reach/ReachChannel.swift:13` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.requestsAndResults` (+3) |
| enum.case | `ReachAction.profile` | `Reach/ReachChannel.swift:14` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.comments` | `Reach/ReachChannel.swift:15` | `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.requestsAndResults` |
| enum.case | `ReachAction.subtitle` | `Reach/ReachChannel.swift:16` | `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.requestsAndResults` |
| enum.case | `ReachAction.transcribe` | `Reach/ReachChannel.swift:17` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.thread` | `Reach/ReachChannel.swift:18` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.tweets` | `Reach/ReachChannel.swift:19` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.subreddit` | `Reach/ReachChannel.swift:20` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.hot` | `Reach/ReachChannel.swift:21` | `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.unsupportedAction`, `VerificationReachAndToolsTests.facades` |
| enum.case | `ReachAction.node` | `Reach/ReachChannel.swift:22` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.user` | `Reach/ReachChannel.swift:23` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.quote` | `Reach/ReachChannel.swift:24` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.hotPosts` | `Reach/ReachChannel.swift:25` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.hotStocks` | `Reach/ReachChannel.swift:26` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.jobs` | `Reach/ReachChannel.swift:27` | `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachAction.posts` | `Reach/ReachChannel.swift:28` | `VerificationReachAndToolsTests.identifiers` |
| init | `ReachAction.init(identifier:)` | `Reach/ReachChannel.swift:30` | `VerificationReachAndToolsTests.identifiers` |
| enum | `ReachChannel` | `Reach/ReachChannel.swift:66` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.channelMetadata` (+4) |
| enum.case | `ReachChannel.github` | `Reach/ReachChannel.swift:67` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.orderedFallbackAndTerminalErrors` (+8) |
| enum.case | `ReachChannel.youtube` | `Reach/ReachChannel.swift:68` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+2) |
| enum.case | `ReachChannel.twitter` | `Reach/ReachChannel.swift:69` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.channelMetadata` (+2) |
| enum.case | `ReachChannel.reddit` | `Reach/ReachChannel.swift:70` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+2) |
| enum.case | `ReachChannel.facebook` | `Reach/ReachChannel.swift:71` | `AgentReachTests.channelInventoryAndBridging` |
| enum.case | `ReachChannel.instagram` | `Reach/ReachChannel.swift:72` | `AgentReachTests.channelInventoryAndBridging` |
| enum.case | `ReachChannel.bilibili` | `Reach/ReachChannel.swift:73` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+1) |
| enum.case | `ReachChannel.xiaohongshu` | `Reach/ReachChannel.swift:74` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.identifiers` |
| enum.case | `ReachChannel.linkedin` | `Reach/ReachChannel.swift:75` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.antiBotAndLoginWallDetection`, `VerificationReachAndToolsTests.multiPlatformSearch` (+1) |
| enum.case | `ReachChannel.boss` | `Reach/ReachChannel.swift:76` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.channelMetadata` |
| enum.case | `ReachChannel.v2ex` | `Reach/ReachChannel.swift:77` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.targetParsers` (+3) |
| enum.case | `ReachChannel.xueqiu` | `Reach/ReachChannel.swift:78` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.channelMetadata` (+1) |
| enum.case | `ReachChannel.xiaoyuzhou` | `Reach/ReachChannel.swift:79` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.channelMetadata` |
| enum.case | `ReachChannel.web` | `Reach/ReachChannel.swift:80` | `AgentReachTests.channelInventoryAndBridging`, `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.payloadParsers` (+7) |
| property | `ReachChannel.displayName` | `Reach/ReachChannel.swift:83` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannel.level` | `Reach/ReachChannel.swift:103` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannel.supportedActions` | `Reach/ReachChannel.swift:115` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannel.domains` | `Reach/ReachChannel.swift:135` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannel.mayRequireLogin` | `Reach/ReachChannel.swift:155` | `VerificationReachAndToolsTests.channelMetadata` |
| property | `ReachChannel.socialPlatform` | `Reach/ReachChannel.swift:165` | `AgentReachTests.channelInventoryAndBridging`, `VerificationReachAndToolsTests.channelMetadata` |
| init | `ReachChannel.init(socialPlatform:)` | `Reach/ReachChannel.swift:182` | `AgentReachTests.channelInventoryAndBridging`, `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.multiPlatformSearch` |
| init | `ReachChannel.init(identifier:)` | `Reach/ReachChannel.swift:198` | `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` |
| type.method | `ReachChannel.channel(for:)` | `Reach/ReachChannel.swift:227` | `AgentReachTests.channelIdentifierAndURLResolution`, `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers` |
| enum | `ReachErrorCode` | `Reach/ReachModels.swift:4` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy` |
| enum.case | `ReachErrorCode.needSetup` | `Reach/ReachModels.swift:5` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy` |
| enum.case | `ReachErrorCode.needLogin` | `Reach/ReachModels.swift:6` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy` |
| enum.case | `ReachErrorCode.upstreamBroken` | `Reach/ReachModels.swift:7` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy` |
| enum.case | `ReachErrorCode.timeout` | `Reach/ReachModels.swift:8` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.fallbackPolicy` (+2) |
| enum.case | `ReachErrorCode.rateLimited` | `Reach/ReachModels.swift:9` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy`, `VerificationReachAndToolsTests.multiPlatformSearch` |
| enum.case | `ReachErrorCode.platformBlocked` | `Reach/ReachModels.swift:10` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy` |
| enum.case | `ReachErrorCode.busy` | `Reach/ReachModels.swift:11` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy` |
| enum.case | `ReachErrorCode.notFound` | `Reach/ReachModels.swift:12` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy` |
| enum.case | `ReachErrorCode.badInput` | `Reach/ReachModels.swift:13` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.fallbackPolicy`, `VerificationReachAndToolsTests.unsupportedAction` (+1) |
| struct | `ReachError` | `Reach/ReachModels.swift:17` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `LocalCLIBridgeProcessTests.hungProcessTimesOut`, `LocalCLIBridgeProcessTests.timeoutIgnoresInheritedPipes` (+6) |
| property | `ReachError.code` | `Reach/ReachModels.swift:18` | `AgentReachTests.antiBotAndLoginWallDetection`, `AgentReachTests.orderedFallbackAndTerminalErrors`, `LocalCLIBridgeProcessTests.hungProcessTimesOut` (+8) |
| property | `ReachError.message` | `Reach/ReachModels.swift:19` | `LocalCLIBridgeProcessTests.emptyStdoutUsesStderr`, `VerificationReachAndToolsTests.fallbackPolicy`, `VerificationReachAndToolsTests.unsupportedAction` (+1) |
| property | `ReachError.hint` | `Reach/ReachModels.swift:20` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.unsupportedAction` |
| property | `ReachError.retryAfterSeconds` | `Reach/ReachModels.swift:21` | `VerificationReachAndToolsTests.errors` |
| init | `ReachError.init(code:message:hint:retryAfterSeconds:)` | `Reach/ReachModels.swift:23` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.requestsAndResults` (+3) |
| property | `ReachError.errorDescription` | `Reach/ReachModels.swift:35` | `VerificationReachAndToolsTests.errors` |
| struct | `ReachComment` | `Reach/ReachModels.swift:44` | `VerificationGapCoverageTests.remainingProperties`, `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachComment.id` | `Reach/ReachModels.swift:45` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachComment.author` | `Reach/ReachModels.swift:46` | `VerificationGapCoverageTests.remainingProperties`, `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachComment.text` | `Reach/ReachModels.swift:47` | `VerificationGapCoverageTests.remainingProperties` |
| property | `ReachComment.publishedAt` | `Reach/ReachModels.swift:48` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachComment.score` | `Reach/ReachModels.swift:49` | `VerificationGapCoverageTests.hostAuthority`, `VerificationGapCoverageTests.answerQuality`, `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachComment.parentID` | `Reach/ReachModels.swift:50` | `VerificationReachAndToolsTests.requestsAndResults` |
| init | `ReachComment.init(id:author:text:publishedAt:score:parentID:)` | `Reach/ReachModels.swift:52` | `VerificationGapCoverageTests.remainingProperties`, `VerificationReachAndToolsTests.requestsAndResults` |
| struct | `ReachItem` | `Reach/ReachModels.swift:70` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.agentReachTool` |
| property | `ReachItem.id` | `Reach/ReachModels.swift:71` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachItem.title` | `Reach/ReachModels.swift:72` | `AgentReachTests.payloadParsers`, `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.readRoutesByDomain` (+1) |
| property | `ReachItem.url` | `Reach/ReachModels.swift:73` | `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ReachItem.author` | `Reach/ReachModels.swift:74` | `AgentReachTests.payloadParsers`, `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachItem.publishedAt` | `Reach/ReachModels.swift:75` | `AgentReachTests.payloadParsers`, `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachItem.text` | `Reach/ReachModels.swift:76` | `AgentReachTests.payloadParsers` |
| property | `ReachItem.channel` | `Reach/ReachModels.swift:77` | `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.channelMetadata` (+6) |
| property | `ReachItem.backend` | `Reach/ReachModels.swift:78` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain` (+3) |
| property | `ReachItem.metadata` | `Reach/ReachModels.swift:79` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachItem.comments` | `Reach/ReachModels.swift:80` | `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.requestsAndResults` |
| init | `ReachItem.init(id:title:url:author:publishedAt:text:channel:backend:metadata:comments:)` | `Reach/ReachModels.swift:82` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.agentReachTool` |
| struct | `ReachResult` | `Reach/ReachModels.swift:108` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.agentReachTool` |
| property | `ReachResult.ok` | `Reach/ReachModels.swift:109` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.fallbackPolicy` (+4) |
| property | `ReachResult.channel` | `Reach/ReachModels.swift:110` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.readRoutesByDomain` (+4) |
| property | `ReachResult.action` | `Reach/ReachModels.swift:111` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.multiPlatformSearch`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| property | `ReachResult.backend` | `Reach/ReachModels.swift:112` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.fallbackPolicy` (+2) |
| property | `ReachResult.items` | `Reach/ReachModels.swift:113` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.preferredBackend` (+1) |
| property | `ReachResult.error` | `Reach/ReachModels.swift:114` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.fallbackPolicy`, `VerificationReachAndToolsTests.unsupportedAction` (+3) |
| property | `ReachResult.attemptedBackends` | `Reach/ReachModels.swift:115` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.fallbackPolicy` (+2) |
| init | `ReachResult.init(ok:channel:action:backend:items:error:attemptedBackends:)` | `Reach/ReachModels.swift:117` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.agentReachTool` |
| type.method | `ReachResult.success(channel:action:backend:items:attemptedBackends:)` | `Reach/ReachModels.swift:135` | `VerificationReachAndToolsTests.requestsAndResults` |
| type.method | `ReachResult.failure(channel:action:error:attemptedBackends:)` | `Reach/ReachModels.swift:153` | `VerificationReachAndToolsTests.requestsAndResults` |
| struct | `ReachRequest` | `Reach/ReachModels.swift:172` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.unsupportedAction` (+1) |
| property | `ReachRequest.channel` | `Reach/ReachModels.swift:173` | `AgentReachTests.channelIdentifierAndURLResolution`, `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.channelMetadata` (+6) |
| property | `ReachRequest.action` | `Reach/ReachModels.swift:174` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.multiPlatformSearch`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| property | `ReachRequest.target` | `Reach/ReachModels.swift:175` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ReachRequest.limit` | `Reach/ReachModels.swift:176` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.agentReachTool` (+2) |
| property | `ReachRequest.preferredBackend` | `Reach/ReachModels.swift:177` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachRequest.language` | `Reach/ReachModels.swift:178` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.agentReachTool`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| property | `ReachRequest.extra` | `Reach/ReachModels.swift:179` | `VerificationReachAndToolsTests.requestsAndResults` |
| init | `ReachRequest.init(channel:action:target:limit:preferredBackend:language:extra:)` | `Reach/ReachModels.swift:181` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.unsupportedAction` (+1) |
| struct | `ReachConfiguration` | `Reach/ReachModels.swift:201` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain` (+4) |
| property | `ReachConfiguration.timeout` | `Reach/ReachModels.swift:203` | `VerificationReachAndToolsTests.errors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.fallbackPolicy` (+2) |
| property | `ReachConfiguration.githubToken` | `Reach/ReachModels.swift:205` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachConfiguration.groqAPIKey` | `Reach/ReachModels.swift:207` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachConfiguration.enableJinaReaderFallback` | `Reach/ReachModels.swift:209` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachConfiguration.enableExaMCPFallback` | `Reach/ReachModels.swift:211` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReachConfiguration.enableLocalCLIFallback` | `Reach/ReachModels.swift:213` | `VerificationReachAndToolsTests.requestsAndResults` |
| init | `ReachConfiguration.init(timeout:githubToken:groqAPIKey:enableJinaReaderFallback:enableExaMCPFallback:enableLocalCLIFallback:)` | `Reach/ReachModels.swift:215` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain` (+4) |
| protocol | `ReachBackend` | `Reach/ReachModels.swift:233` | `AgentReachTests.orderedFallbackAndTerminalErrors` |
| property | `ReachBackend.name` | `Reach/ReachModels.swift:234` | `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.agentReachTool` (+1) |
| method | `ReachBackend.execute(request:)` | `Reach/ReachModels.swift:235` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.unsupportedAction`, `VerificationReachAndToolsTests.webSearchTool` (+2) |
| class | `ResearchCoordinator` | `Research/ResearchCoordinator.swift:5` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits`, `VerificationOrchestrationTests.researchFailures` (+3) |
| property | `ResearchCoordinator.searchEngine` | `Research/ResearchCoordinator.swift:6` | `VerificationOrchestrationTests.convenienceInitialisers` |
| property | `ResearchCoordinator.retrievalRouter` | `Research/ResearchCoordinator.swift:7` | `VerificationOrchestrationTests.convenienceInitialisers` |
| property | `ResearchCoordinator.options` | `Research/ResearchCoordinator.swift:8` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.convenienceInitialisers` |
| init | `ResearchCoordinator.init(searchEngine:retrievalRouter:options:)` | `Research/ResearchCoordinator.swift:10` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits`, `VerificationOrchestrationTests.researchFailures` (+3) |
| init | `ResearchCoordinator.init(searxngClient:retrievalRouter:options:)` | `Research/ResearchCoordinator.swift:20` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits`, `VerificationOrchestrationTests.researchFailures` (+3) |
| init | `ResearchCoordinator.init(searchClient:router:options:)` | `Research/ResearchCoordinator.swift:28` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits`, `VerificationOrchestrationTests.researchFailures` (+2) |
| method | `ResearchCoordinator.research(topic:options:)` | `Research/ResearchCoordinator.swift:37` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchLimits`, `VerificationOrchestrationTests.researchFailures` (+3) |
| struct | `ResearchOptions` | `Research/ResearchOptions.swift:4` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationOrchestrationTests.researchLimits` (+2) |
| property | `ResearchOptions.maxRounds` | `Research/ResearchOptions.swift:5` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationOrchestrationTests.researchZeroRounds` |
| property | `ResearchOptions.queriesPerRound` | `Research/ResearchOptions.swift:6` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.researchOptionsClamping` |
| property | `ResearchOptions.maxDocuments` | `Research/ResearchOptions.swift:7` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.researchOptionsClamping` |
| property | `ResearchOptions.timeout` | `Research/ResearchOptions.swift:8` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.readerOptions`, `VerificationCoreModelsTests.researchOptionsClamping` (+1) |
| property | `ResearchOptions.tokenBudget` | `Research/ResearchOptions.swift:9` | `VerificationCoreModelsTests.researchOptionsClamping` |
| property | `ResearchOptions.minPassageScore` | `Research/ResearchOptions.swift:10` | `VerificationCoreModelsTests.researchOptionsClamping` |
| init | `ResearchOptions.init(maxRounds:queriesPerRound:maxDocuments:timeout:tokenBudget:minPassageScore:)` | `Research/ResearchOptions.swift:12` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationOrchestrationTests.researchLimits` (+1) |
| type.property | `ResearchOptions.fast` | `Research/ResearchOptions.swift:29` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.researchOptionsClamping`, `VerificationOrchestrationTests.researchZeroRounds` |
| type.property | `ResearchOptions.deep` | `Research/ResearchOptions.swift:37` | `GroundingAndResearchTests.testResearchOptionsClamping`, `VerificationCoreModelsTests.researchOptionsClamping` |
| struct | `ReaderOptions` | `Router/ReaderOptions.swift:4` | `NativeReaderAndRouterTests.testRouterNativeOnlyMode`, `NativeReaderAndRouterTests.testRouterCrawlerOnlyFailsWithoutClient`, `NativeReaderAndRouterTests.testModelsCodable` (+4) |
| property | `ReaderOptions.mode` | `Router/ReaderOptions.swift:5` | `NativeReaderAndRouterTests.testModelsCodable`, `VerificationCoreModelsTests.readerOptions`, `VerificationOrchestrationTests.viewModelBlankInput` (+2) |
| property | `ReaderOptions.timeout` | `Router/ReaderOptions.swift:6` | `NativeReaderAndRouterTests.testModelsCodable`, `VerificationCoreModelsTests.readerOptions`, `VerificationCoreModelsTests.researchOptionsClamping` (+2) |
| property | `ReaderOptions.minBodyCharacters` | `Router/ReaderOptions.swift:7` | `NativeReaderAndRouterTests.testModelsCodable`, `VerificationCoreModelsTests.readerOptions` |
| property | `ReaderOptions.useChannelReach` | `Router/ReaderOptions.swift:10` | `VerificationCoreModelsTests.readerOptions` |
| init | `ReaderOptions.init(mode:timeout:minBodyCharacters:useChannelReach:)` | `Router/ReaderOptions.swift:12` | `NativeReaderAndRouterTests.testRouterNativeOnlyMode`, `NativeReaderAndRouterTests.testRouterCrawlerOnlyFailsWithoutClient`, `NativeReaderAndRouterTests.testModelsCodable` (+4) |
| struct | `RetrievalHealthReport` | `Router/RetrievalHealthReport.swift:4` | `NativeReaderAndRouterTests.testModelsCodable`, `VerificationCoreModelsTests.healthReport` |
| property | `RetrievalHealthReport.isCrawlerAvailable` | `Router/RetrievalHealthReport.swift:5` | `NativeReaderAndRouterTests.testRouterHealthReport`, `NativeReaderAndRouterTests.testModelsCodable` |
| property | `RetrievalHealthReport.isNativeAvailable` | `Router/RetrievalHealthReport.swift:6` | `NativeReaderAndRouterTests.testRouterHealthReport`, `NativeReaderAndRouterTests.testModelsCodable` |
| property | `RetrievalHealthReport.crawlerEndpoint` | `Router/RetrievalHealthReport.swift:7` | `VerificationCoreModelsTests.healthReport` |
| property | `RetrievalHealthReport.lastCheckedAt` | `Router/RetrievalHealthReport.swift:8` | `VerificationCoreModelsTests.healthReport` |
| property | `RetrievalHealthReport.details` | `Router/RetrievalHealthReport.swift:9` | `VerificationCoreModelsTests.healthReport` |
| property | `RetrievalHealthReport.isHealthy` | `Router/RetrievalHealthReport.swift:11` | `NativeReaderAndRouterTests.testRouterHealthReport`, `NativeReaderAndRouterTests.testModelsCodable`, `VerificationCoreModelsTests.healthReport` |
| init | `RetrievalHealthReport.init(isCrawlerAvailable:isNativeAvailable:crawlerEndpoint:lastCheckedAt:details:)` | `Router/RetrievalHealthReport.swift:15` | `NativeReaderAndRouterTests.testModelsCodable`, `VerificationCoreModelsTests.healthReport` |
| class | `RetrievalRouter` | `Router/RetrievalRouter.swift:5` | `NativeReaderAndRouterTests.testRouterHealthReport`, `NativeReaderAndRouterTests.testRouterNativeOnlyMode`, `NativeReaderAndRouterTests.testRouterCrawlerOnlyFailsWithoutClient` (+9) |
| init | `RetrievalRouter.init(crawlClient:nativeReader:)` | `Router/RetrievalRouter.swift:9` | `NativeReaderAndRouterTests.testRouterHealthReport`, `NativeReaderAndRouterTests.testRouterNativeOnlyMode`, `NativeReaderAndRouterTests.testRouterCrawlerOnlyFailsWithoutClient` (+7) |
| init | `RetrievalRouter.init(configuration:)` | `Router/RetrievalRouter.swift:17` | `VerificationNetworkedPipelineTests.readerPolicy`, `VerificationNetworkedPipelineTests.routerHealth`, `VerificationNetworkedPipelineTests.routerCancellation` (+2) |
| method | `RetrievalRouter.read(url:options:)` | `Router/RetrievalRouter.swift:27` | `NativeReaderAndRouterTests.testRouterNativeOnlyMode`, `NativeReaderAndRouterTests.testRouterCrawlerOnlyFailsWithoutClient`, `VerificationNetworkedPipelineTests.nativeReaderStatic` (+6) |
| method | `RetrievalRouter.healthReport()` | `Router/RetrievalRouter.swift:55` | `NativeReaderAndRouterTests.testRouterHealthReport`, `VerificationNetworkedPipelineTests.routerHealth` |
| class | `SearXNGClient` | `SearXNG/SearXNGClient.swift:5` | `SearXNGAdapterTests.clientSearchMapping`, `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.zeroCloud` (+2) |
| property | `SearXNGClient.endpoint` | `SearXNG/SearXNGClient.swift:6` | `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.health` |
| init | `SearXNGClient.init(endpoint:session:)` | `SearXNG/SearXNGClient.swift:9` | `SearXNGAdapterTests.clientSearchMapping`, `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.zeroCloud` (+1) |
| method | `SearXNGClient.search(_:categories:engines:page:)` | `SearXNG/SearXNGClient.swift:24` | `SearXNGAdapterTests.clientSearchMapping`, `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.zeroCloud` (+9) |
| method | `SearXNGClient.checkHealth()` | `SearXNG/SearXNGClient.swift:70` | `SearXNGAdapterTests.clientSearchMapping`, `VerificationNetworkedPipelineTests.health`, `VerificationNetworkedPipelineTests.zeroCloud` (+1) |
| method | `SearXNGClient.search(_:categories:page:)` | `SearXNG/SearXNGClient.swift:105` | `SearXNGAdapterTests.clientSearchMapping`, `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.zeroCloud` (+9) |
| struct | `SearXNGRequest` | `SearXNG/SearXNGRequest.swift:4` | `SearXNGAdapterTests.requestURLGeneration`, `VerificationGapCoverageTests.remainingProperties`, `VerificationNetworkedPipelineTests.requestURL` |
| property | `SearXNGRequest.query` | `SearXNG/SearXNGRequest.swift:5` | `SearXNGAdapterTests.responseDecoding`, `VerificationGapCoverageTests.answerQuality`, `VerificationGapCoverageTests.remainingProperties` (+1) |
| property | `SearXNGRequest.format` | `SearXNG/SearXNGRequest.swift:6` | `VerificationNetworkedPipelineTests.requestURL` |
| property | `SearXNGRequest.categories` | `SearXNG/SearXNGRequest.swift:7` | `VerificationGapCoverageTests.settingsStructs`, `VerificationGapCoverageTests.remainingProperties` |
| property | `SearXNGRequest.engines` | `SearXNG/SearXNGRequest.swift:8` | `VerificationGapCoverageTests.remainingProperties` |
| property | `SearXNGRequest.pageno` | `SearXNG/SearXNGRequest.swift:9` | `VerificationNetworkedPipelineTests.requestURL` |
| property | `SearXNGRequest.timeRange` | `SearXNG/SearXNGRequest.swift:10` | `VerificationGapCoverageTests.remainingProperties` |
| property | `SearXNGRequest.safeSearch` | `SearXNG/SearXNGRequest.swift:11` | `VerificationGapCoverageTests.settingsStructs`, `VerificationGapCoverageTests.remainingProperties` |
| init | `SearXNGRequest.init(query:format:categories:engines:pageno:timeRange:safeSearch:)` | `SearXNG/SearXNGRequest.swift:23` | `SearXNGAdapterTests.requestURLGeneration`, `VerificationGapCoverageTests.remainingProperties`, `VerificationNetworkedPipelineTests.requestURL` |
| method | `SearXNGRequest.makeURL(baseURL:)` | `SearXNG/SearXNGRequest.swift:42` | `SearXNGAdapterTests.requestURLGeneration`, `VerificationNetworkedPipelineTests.requestURL` |
| struct | `RawSearXNGResult` | `SearXNG/SearXNGResponse.swift:4` | `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `RawSearXNGResult.url` | `SearXNG/SearXNGResponse.swift:5` | `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.health`, `VerificationNetworkedPipelineTests.models` (+2) |
| property | `RawSearXNGResult.title` | `SearXNG/SearXNGResponse.swift:6` | `VerificationNetworkedPipelineTests.clientSearch`, `VerificationNetworkedPipelineTests.crawlPayloadShapes`, `VerificationNetworkedPipelineTests.nativeReaderStatic` (+3) |
| property | `RawSearXNGResult.content` | `SearXNG/SearXNGResponse.swift:7` | `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `RawSearXNGResult.engine` | `SearXNG/SearXNGResponse.swift:8` | `VerificationNetworkedPipelineTests.responseDecoding`, `VerificationNetworkedPipelineTests.clientSearch` |
| property | `RawSearXNGResult.score` | `SearXNG/SearXNGResponse.swift:9` | `VerificationNetworkedPipelineTests.responseDecoding`, `VerificationNetworkedPipelineTests.clientSearch` |
| property | `RawSearXNGResult.publishedDate` | `SearXNG/SearXNGResponse.swift:10` | `VerificationNetworkedPipelineTests.responseDecoding` |
| init | `RawSearXNGResult.init(url:title:content:engine:score:publishedDate:)` | `SearXNG/SearXNGResponse.swift:21` | `VerificationNetworkedPipelineTests.responseDecoding` |
| struct | `RawSearXNGInfobox` | `SearXNG/SearXNGResponse.swift:39` | `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `RawSearXNGInfobox.infobox` | `SearXNG/SearXNGResponse.swift:40` | `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `RawSearXNGInfobox.id` | `SearXNG/SearXNGResponse.swift:41` | `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `RawSearXNGInfobox.content` | `SearXNG/SearXNGResponse.swift:42` | `VerificationNetworkedPipelineTests.responseDecoding` |
| init | `RawSearXNGInfobox.init(infobox:id:content:)` | `SearXNG/SearXNGResponse.swift:44` | `VerificationNetworkedPipelineTests.responseDecoding` |
| struct | `SearXNGResponse` | `SearXNG/SearXNGResponse.swift:52` | `SearXNGAdapterTests.responseDecoding`, `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `SearXNGResponse.query` | `SearXNG/SearXNGResponse.swift:53` | `SearXNGAdapterTests.responseDecoding`, `VerificationNetworkedPipelineTests.clientSearch` |
| property | `SearXNGResponse.numberOfResults` | `SearXNG/SearXNGResponse.swift:54` | `SearXNGAdapterTests.responseDecoding`, `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `SearXNGResponse.results` | `SearXNG/SearXNGResponse.swift:55` | `SearXNGAdapterTests.responseDecoding`, `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `SearXNGResponse.answers` | `SearXNG/SearXNGResponse.swift:56` | `SearXNGAdapterTests.responseDecoding`, `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `SearXNGResponse.infoboxes` | `SearXNG/SearXNGResponse.swift:57` | `VerificationNetworkedPipelineTests.responseDecoding` |
| property | `SearXNGResponse.suggestions` | `SearXNG/SearXNGResponse.swift:58` | `SearXNGAdapterTests.responseDecoding`, `VerificationNetworkedPipelineTests.responseDecoding` |
| init | `SearXNGResponse.init(query:numberOfResults:results:answers:infoboxes:suggestions:)` | `SearXNG/SearXNGResponse.swift:69` | `VerificationNetworkedPipelineTests.responseDecoding` |
| init | `SearXNGResponse.init(from:)` | `SearXNG/SearXNGResponse.swift:85` | `VerificationNetworkedPipelineTests.responseDecoding` |
| struct | `AnswerQualityFixture` | `Search/AnswerQualityEval.swift:9` | `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.abstention`, `AnswerQualityEvalTests.truncationDeterministic` (+1) |
| property | `AnswerQualityFixture.query` | `Search/AnswerQualityEval.swift:10` | `VerificationGapCoverageTests.answerQuality`, `VerificationGapCoverageTests.remainingProperties` |
| property | `AnswerQualityFixture.results` | `Search/AnswerQualityEval.swift:11` | `VerificationGapCoverageTests.rankWithSimilarity`, `VerificationGapCoverageTests.answerQuality` |
| property | `AnswerQualityFixture.answer` | `Search/AnswerQualityEval.swift:12` | `AnswerQualityEvalTests.injectionNeutralized` |
| property | `AnswerQualityFixture.expectedCited` | `Search/AnswerQualityEval.swift:13` | `VerificationGapCoverageTests.answerQuality` |
| property | `AnswerQualityFixture.mustAbstain` | `Search/AnswerQualityEval.swift:14` | `VerificationGapCoverageTests.answerQuality` |
| init | `AnswerQualityFixture.init(query:results:answer:expectedCited:mustAbstain:)` | `Search/AnswerQualityEval.swift:16` | `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.abstention`, `AnswerQualityEvalTests.truncationDeterministic` (+1) |
| struct | `AnswerQualityScore` | `Search/AnswerQualityEval.swift:32` | `AnswerQualityEvalTests.aggregateIsMean`, `VerificationGapCoverageTests.answerQuality` |
| property | `AnswerQualityScore.citationPrecision` | `Search/AnswerQualityEval.swift:34` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.abstention` (+2) |
| property | `AnswerQualityScore.citationRecall` | `Search/AnswerQualityEval.swift:36` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.abstention`, `AnswerQualityEvalTests.aggregateIsMean` (+1) |
| property | `AnswerQualityScore.hallucinationCount` | `Search/AnswerQualityEval.swift:38` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.aggregateIsMean` (+1) |
| property | `AnswerQualityScore.groundedness` | `Search/AnswerQualityEval.swift:40` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.aggregateIsMean` (+1) |
| property | `AnswerQualityScore.abstainedCorrectly` | `Search/AnswerQualityEval.swift:42` | `AnswerQualityEvalTests.abstention`, `AnswerQualityEvalTests.aggregateIsMean`, `VerificationGapCoverageTests.answerQuality` |
| property | `AnswerQualityScore.injectionNeutralized` | `Search/AnswerQualityEval.swift:46` | `AnswerQualityEvalTests.injectionNeutralized`, `AnswerQualityEvalTests.aggregateIsMean`, `VerificationGapCoverageTests.answerQuality` |
| property | `AnswerQualityScore.deterministic` | `Search/AnswerQualityEval.swift:48` | `AnswerQualityEvalTests.truncationDeterministic`, `AnswerQualityEvalTests.aggregateIsMean`, `VerificationGapCoverageTests.answerQuality` |
| init | `AnswerQualityScore.init(citationPrecision:citationRecall:hallucinationCount:groundedness:abstainedCorrectly:injectionNeutralized:deterministic:)` | `Search/AnswerQualityEval.swift:50` | `VerificationGapCoverageTests.answerQuality` |
| struct | `AnswerQualityEval` | `Search/AnswerQualityEval.swift:74` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.abstention` (+7) |
| property | `AnswerQualityEval.ranker` | `Search/AnswerQualityEval.swift:75` | — not covered |
| property | `AnswerQualityEval.builder` | `Search/AnswerQualityEval.swift:76` | `VerificationGapCoverageTests.answerQuality` |
| property | `AnswerQualityEval.maxFixtures` | `Search/AnswerQualityEval.swift:78` | `VerificationGapCoverageTests.answerQuality` |
| init | `AnswerQualityEval.init(ranker:builder:maxFixtures:)` | `Search/AnswerQualityEval.swift:80` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.abstention` (+6) |
| method | `AnswerQualityEval.score(fixtures:)` | `Search/AnswerQualityEval.swift:92` | `AnswerQualityEvalTests.precisionRecall`, `AnswerQualityEvalTests.hallucinationsFailClosed`, `AnswerQualityEvalTests.abstention` (+7) |
| method | `ArchonSearch.searchSocialMedia(query:platforms:maxResults:maxSnippetCharacters:maxHighlights:livecrawl:latency:)` | `Search/ArchonSearch+Search.swift:10` | `VerificationSchedulerAndContextTests.snippetBound` |
| method | `ArchonSearch.search(query:source:maxResults:maxSnippetCharacters:maxHighlights:livecrawl:latency:)` | `Search/ArchonSearch+Search.swift:41` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.emptyQueries` (+44) |
| struct | `EmbeddingRerankOptions` | `Search/EmbeddingRerankOptions.swift:10` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilSimilarityParity`, `EmbeddingRerankTests.unavailableLanguageFallback` (+6) |
| property | `EmbeddingRerankOptions.enabled` | `Search/EmbeddingRerankOptions.swift:12` | `VerificationGapCoverageTests.embeddingOptions` |
| property | `EmbeddingRerankOptions.weight` | `Search/EmbeddingRerankOptions.swift:14` | `VerificationGapCoverageTests.hostAuthority`, `VerificationGapCoverageTests.embeddingOptions` |
| property | `EmbeddingRerankOptions.language` | `Search/EmbeddingRerankOptions.swift:17` | `VerificationGapCoverageTests.settingsStructs`, `VerificationGapCoverageTests.embeddingOptions` |
| property | `EmbeddingRerankOptions.maxCharsPerResult` | `Search/EmbeddingRerankOptions.swift:19` | `VerificationGapCoverageTests.embeddingOptions` |
| init | `EmbeddingRerankOptions.init(enabled:weight:language:maxCharsPerResult:)` | `Search/EmbeddingRerankOptions.swift:21` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilSimilarityParity`, `EmbeddingRerankTests.unavailableLanguageFallback` (+6) |
| property | `EmbeddingRerankOptions.clampedWeight` | `Search/EmbeddingRerankOptions.swift:34` | `EmbeddingRerankTests.weightClamp`, `VerificationGapCoverageTests.embeddingOptions` |
| property | `EmbeddingRerankOptions.clampedMaxChars` | `Search/EmbeddingRerankOptions.swift:40` | `EmbeddingRerankTests.charBound`, `VerificationGapCoverageTests.embeddingOptions` |
| struct | `SearchProviderCapabilities` | `Search/LocalSearchIndex.swift:3` | `VerificationSearchProviderTests.capabilities` |
| property | `SearchProviderCapabilities.supportsOffline` | `Search/LocalSearchIndex.swift:4` | `VerificationSearchProviderTests.capabilities` |
| property | `SearchProviderCapabilities.supportsQueryRewriting` | `Search/LocalSearchIndex.swift:5` | `VerificationSearchProviderTests.capabilities` |
| property | `SearchProviderCapabilities.supportsStructuredExtraction` | `Search/LocalSearchIndex.swift:6` | `VerificationSearchProviderTests.capabilities` |
| property | `SearchProviderCapabilities.isNetworkDependent` | `Search/LocalSearchIndex.swift:7` | `VerificationSearchProviderTests.capabilities` |
| init | `SearchProviderCapabilities.init(supportsOffline:supportsQueryRewriting:supportsStructuredExtraction:isNetworkDependent:)` | `Search/LocalSearchIndex.swift:9` | `VerificationSearchProviderTests.capabilities` |
| struct | `LocalSearchDocument` | `Search/LocalSearchIndex.swift:22` | `ArchonSearchFeaturesTests.localCorpusSearch`, `VerificationGapCoverageTests.remainingProperties`, `VerificationSearchProviderTests.localIndexSearch` (+4) |
| property | `LocalSearchDocument.id` | `Search/LocalSearchIndex.swift:23` | `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.removeAndRebuild`, `VerificationSearchProviderTests.archonProviderPolicy` (+2) |
| property | `LocalSearchDocument.url` | `Search/LocalSearchIndex.swift:24` | `ArchonSearchFeaturesTests.localCorpusSearch`, `VerificationGapCoverageTests.rankWithSimilarity`, `VerificationGapCoverageTests.robotsRules` (+4) |
| property | `LocalSearchDocument.title` | `Search/LocalSearchIndex.swift:25` | `ArchonSearchFeaturesTests.searchLocalWorkspace`, `ArchonSearchFeaturesTests.contentsLocalWorkspace`, `VerificationGapCoverageTests.remainingProperties` (+3) |
| property | `LocalSearchDocument.content` | `Search/LocalSearchIndex.swift:26` | `VerificationGapCoverageTests.remainingProperties` |
| property | `LocalSearchDocument.updatedAt` | `Search/LocalSearchIndex.swift:27` | `VerificationSearchProviderTests.localIndexSearch` |
| init | `LocalSearchDocument.init(id:url:title:content:updatedAt:)` | `Search/LocalSearchIndex.swift:29` | `ArchonSearchFeaturesTests.localCorpusSearch`, `VerificationGapCoverageTests.remainingProperties`, `VerificationSearchProviderTests.localIndexSearch` (+4) |
| enum | `LocalSearchIndexError` | `Search/LocalSearchIndex.swift:44` | `ArchonSearchEdgeCasesTests.limitEdges`, `ArchonSearchEdgeCasesTests.invalidStorageURL`, `VerificationSearchProviderTests.localIndexSearch` (+1) |
| enum.case | `LocalSearchIndexError.invalidLimit(_:)` | `Search/LocalSearchIndex.swift:45` | `ArchonSearchEdgeCasesTests.limitEdges`, `VerificationSearchProviderTests.localIndexSearch` |
| enum.case | `LocalSearchIndexError.invalidStorageURL` | `Search/LocalSearchIndex.swift:46` | `ArchonSearchEdgeCasesTests.invalidStorageURL`, `VerificationSearchProviderTests.localIndexSearch`, `VerificationSearchProviderTests.localIndexPersistence` |
| property | `LocalSearchIndexError.errorDescription` | `Search/LocalSearchIndex.swift:48` | `ArchonSearchEdgeCasesTests.searchErrorCases`, `VerificationSearchProviderTests.localIndexSearch` |
| class | `LocalSearchIndex` | `Search/LocalSearchIndex.swift:58` | `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.emptyQueries`, `ArchonSearchEdgeCasesTests.limitEdges` (+12) |
| init | `LocalSearchIndex.init(storageURL:)` | `Search/LocalSearchIndex.swift:62` | `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.emptyQueries`, `ArchonSearchEdgeCasesTests.limitEdges` (+12) |
| property | `LocalSearchIndex.count` | `Search/LocalSearchIndex.swift:72` | `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.removeAndRebuild`, `ArchonSearchEdgeCasesTests.persistenceRoundTrip` (+19) |
| method | `LocalSearchIndex.upsert(_:)` | `Search/LocalSearchIndex.swift:74` | `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.emptyQueries`, `ArchonSearchEdgeCasesTests.limitEdges` (+7) |
| method | `LocalSearchIndex.remove(id:)` | `Search/LocalSearchIndex.swift:79` | `ArchonSearchEdgeCasesTests.removeAndRebuild`, `VerificationSearchProviderTests.localIndexPersistence`, `VerificationSearchProviderTests.registryLifecycle` |
| method | `LocalSearchIndex.rebuild(_:)` | `Search/LocalSearchIndex.swift:85` | `ArchonSearchEdgeCasesTests.removeAndRebuild`, `VerificationSearchProviderTests.localIndexSearch`, `VerificationSearchProviderTests.localIndexRebuildDuplicateIDs` (+1) |
| method | `LocalSearchIndex.search(query:limit:)` | `Search/LocalSearchIndex.swift:90` | `ArchonSearchEdgeCasesTests.upsertAndSearch`, `ArchonSearchEdgeCasesTests.emptyQueries`, `ArchonSearchEdgeCasesTests.limitEdges` (+21) |
| struct | `LocalSearchIndexProvider` | `Search/LocalSearchIndex.swift:148` | `ArchonSearchFeaturesTests.localCorpusSearch`, `VerificationSearchProviderTests.capabilities`, `VerificationSearchProviderTests.localIndexProvider` |
| property | `LocalSearchIndexProvider.providerID` | `Search/LocalSearchIndex.swift:149` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.capabilities` (+3) |
| property | `LocalSearchIndexProvider.capabilities` | `Search/LocalSearchIndex.swift:150` | `VerificationSearchProviderTests.capabilities` |
| init | `LocalSearchIndexProvider.init(index:providerID:)` | `Search/LocalSearchIndex.swift:158` | `ArchonSearchFeaturesTests.localCorpusSearch`, `VerificationSearchProviderTests.capabilities`, `VerificationSearchProviderTests.localIndexProvider` |
| method | `LocalSearchIndexProvider.search(_:)` | `Search/LocalSearchIndex.swift:163` | `ArchonSearchFeaturesTests.searchLocalWorkspace`, `ArchonSearchFeaturesTests.providerNetworkPolicy`, `ArchonSearchFeaturesTests.localCorpusSearch` (+14) |
| struct | `ScoredPassage` | `Search/PassageChunker.swift:4` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.passageChunker` |
| property | `ScoredPassage.text` | `Search/PassageChunker.swift:6` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records` (+5) |
| property | `ScoredPassage.heading` | `Search/PassageChunker.swift:8` | `VerificationGapCoverageTests.remainingProperties` |
| property | `ScoredPassage.score` | `Search/PassageChunker.swift:10` | `VerificationGapCoverageTests.hostAuthority`, `VerificationGapCoverageTests.answerQuality`, `VerificationSchedulerAndContextTests.passageChunker` |
| init | `ScoredPassage.init(text:heading:score:)` | `Search/PassageChunker.swift:12` | `VerificationGapCoverageTests.remainingProperties`, `VerificationSchedulerAndContextTests.passageChunker` |
| struct | `PassageChunker` | `Search/PassageChunker.swift:28` | `AIContextQualityTests.chunkerRanksAnswerAboveBoilerplate`, `AIContextQualityTests.chunkerFiltersAndFailsSafe`, `AIContextQualityTests.chunkerBlendsSemanticScore` (+2) |
| property | `PassageChunker.maxCharsPerPassage` | `Search/PassageChunker.swift:30` | `VerificationSchedulerAndContextTests.passageChunker`, `VerificationSchedulerAndContextTests.passageChunkerDegenerateLimit` |
| property | `PassageChunker.minCharsPerPassage` | `Search/PassageChunker.swift:32` | `VerificationSchedulerAndContextTests.passageChunker` |
| property | `PassageChunker.relevanceThreshold` | `Search/PassageChunker.swift:34` | `VerificationSchedulerAndContextTests.qualityOptions`, `VerificationSchedulerAndContextTests.passageChunker` |
| init | `PassageChunker.init(maxCharsPerPassage:minCharsPerPassage:relevanceThreshold:)` | `Search/PassageChunker.swift:36` | `AIContextQualityTests.chunkerRanksAnswerAboveBoilerplate`, `AIContextQualityTests.chunkerFiltersAndFailsSafe`, `AIContextQualityTests.chunkerBlendsSemanticScore` (+2) |
| method | `PassageChunker.chunk(_:query:similarity:)` | `Search/PassageChunker.swift:51` | `AIContextQualityTests.chunkerRanksAnswerAboveBoilerplate`, `AIContextQualityTests.chunkerFiltersAndFailsSafe`, `AIContextQualityTests.chunkerBlendsSemanticScore` (+2) |
| method | `PassageChunker.score(_:query:similarity:)` | `Search/PassageChunker.swift:78` | `AIContextQualityTests.chunkerRanksAnswerAboveBoilerplate`, `AIContextQualityTests.chunkerBlendsSemanticScore`, `AIContextQualityTests.hostAuthorityTiers` (+2) |
| struct | `ResultReranker` | `Search/ResultReranker.swift:8` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilParity`, `EmbeddingRerankTests.nilSimilarityParity` (+11) |
| init | `ResultReranker.init()` | `Search/ResultReranker.swift:9` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilParity`, `EmbeddingRerankTests.nilSimilarityParity` (+11) |
| method | `ResultReranker.rank(_:for:options:now:)` | `Search/ResultReranker.swift:11` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilParity`, `EmbeddingRerankTests.nilSimilarityParity` (+10) |
| method | `ResultReranker.rank(_:for:options:similarity:semanticWeight:now:)` | `Search/ResultReranker.swift:23` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilParity`, `EmbeddingRerankTests.nilSimilarityParity` (+10) |
| method | `ResultReranker.rankWithSimilarity(_:for:options:similarity:semanticWeight:now:)` | `Search/ResultReranker.swift:36` | `VerificationGapCoverageTests.rankWithSimilarity` |
| method | `ResultReranker.rank(_:for:options:embedding:similarity:now:)` | `Search/ResultReranker.swift:52` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilParity`, `EmbeddingRerankTests.nilSimilarityParity` (+10) |
| method | `ResultReranker.rankWithEmbedding(_:for:options:embedding:similarity:now:)` | `Search/ResultReranker.swift:66` | `EmbeddingRerankTests.disabledParity`, `EmbeddingRerankTests.nilParity`, `EmbeddingRerankTests.nilSimilarityParity` (+2) |
| enum | `SearchHostAuthority` | `Search/SearchHostAuthority.swift:9` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.sourceDecodingIsMigrationSafe`, `VerificationCoreModelsTests.searchResult` (+2) |
| enum | `SearchHostAuthority.Tier` | `Search/SearchHostAuthority.swift:11` | `VerificationGapCoverageTests.hostAuthority` |
| enum.case | `SearchHostAuthority.Tier.official` | `Search/SearchHostAuthority.swift:12` | `VerificationGapCoverageTests.hostAuthority` |
| enum.case | `SearchHostAuthority.Tier.trusted` | `Search/SearchHostAuthority.swift:13` | `VerificationGapCoverageTests.hostAuthority` |
| enum.case | `SearchHostAuthority.Tier.standard` | `Search/SearchHostAuthority.swift:14` | `VerificationGapCoverageTests.hostAuthority` |
| enum.case | `SearchHostAuthority.Tier.unverified` | `Search/SearchHostAuthority.swift:15` | `VerificationGapCoverageTests.hostAuthority` |
| type.method | `SearchHostAuthority.weight(for:)` | `Search/SearchHostAuthority.swift:19` | `VerificationGapCoverageTests.hostAuthority` |
| type.method | `SearchHostAuthority.tier(forHost:)` | `Search/SearchHostAuthority.swift:29` | `AIContextQualityTests.hostAuthorityTiers`, `VerificationGapCoverageTests.hostAuthority` |
| type.method | `SearchHostAuthority.score(host:)` | `Search/SearchHostAuthority.swift:50` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.sourceDecodingIsMigrationSafe`, `VerificationCoreModelsTests.searchResult` (+2) |
| type.method | `SearchHostAuthority.score(url:)` | `Search/SearchHostAuthority.swift:55` | `AIContextQualityTests.hostAuthorityTiers`, `AIContextQualityTests.sourceDecodingIsMigrationSafe`, `VerificationCoreModelsTests.searchResult` (+2) |
| enum | `SearchNetworkPolicy` | `Search/SearchProvider.swift:7` | `VerificationSearchProviderTests.requestDefaults` |
| enum.case | `SearchNetworkPolicy.localOnly` | `Search/SearchProvider.swift:8` | `VerificationSearchProviderTests.requestDefaults`, `VerificationSearchProviderTests.archonProviderLocalWorkspace`, `VerificationSearchProviderTests.localIndexProvider` |
| enum.case | `SearchNetworkPolicy.networkAllowed` | `Search/SearchProvider.swift:9` | `VerificationSearchProviderTests.requestDefaults`, `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.localIndexProvider` |
| struct | `SearchRequest` | `Search/SearchProvider.swift:13` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `ArchonSearchFeaturesTests.localCorpusSearch`, `Group4SearchHardeningTests.localOnlyRejectsNetworkSource` (+5) |
| property | `SearchRequest.query` | `Search/SearchProvider.swift:14` | `VerificationSearchProviderTests.registryForwardsArguments`, `VerificationSearchProviderTests.searchEngineDefaultOverload` |
| property | `SearchRequest.source` | `Search/SearchProvider.swift:15` | `VerificationSearchProviderTests.requestDefaults` |
| property | `SearchRequest.maxResults` | `Search/SearchProvider.swift:16` | `VerificationSearchProviderTests.requestDefaults` |
| property | `SearchRequest.maxSnippetCharacters` | `Search/SearchProvider.swift:17` | `VerificationSearchProviderTests.requestDefaults` |
| property | `SearchRequest.maxHighlights` | `Search/SearchProvider.swift:18` | `VerificationSearchProviderTests.requestDefaults` |
| property | `SearchRequest.livecrawl` | `Search/SearchProvider.swift:19` | `VerificationSearchProviderTests.requestDefaults` |
| property | `SearchRequest.latency` | `Search/SearchProvider.swift:20` | `VerificationSearchProviderTests.requestDefaults` |
| property | `SearchRequest.networkPolicy` | `Search/SearchProvider.swift:21` | `VerificationSearchProviderTests.requestDefaults`, `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.archonProviderLocalWorkspace` (+1) |
| init | `SearchRequest.init(query:source:maxResults:maxSnippetCharacters:maxHighlights:livecrawl:latency:networkPolicy:)` | `Search/SearchProvider.swift:23` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `ArchonSearchFeaturesTests.localCorpusSearch`, `Group4SearchHardeningTests.localOnlyRejectsNetworkSource` (+5) |
| property | `SearchRequest.isLocalSource` | `Search/SearchProvider.swift:44` | `VerificationSearchProviderTests.requestDefaults` |
| struct | `SearchResponse` | `Search/SearchProvider.swift:51` | `VerificationSearchProviderTests.response` |
| property | `SearchResponse.results` | `Search/SearchProvider.swift:52` | `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.archonProviderLocalWorkspace`, `VerificationSearchProviderTests.localIndexProvider` |
| property | `SearchResponse.providerID` | `Search/SearchProvider.swift:53` | `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.capabilities`, `VerificationSearchProviderTests.archonProviderPolicy` (+2) |
| property | `SearchResponse.networkPolicy` | `Search/SearchProvider.swift:54` | `VerificationSearchProviderTests.requestDefaults`, `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.archonProviderLocalWorkspace` (+1) |
| property | `SearchResponse.usedNetwork` | `Search/SearchProvider.swift:56` | `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.archonProviderLocalWorkspace`, `VerificationSearchProviderTests.localIndexProvider` |
| init | `SearchResponse.init(results:providerID:networkPolicy:usedNetwork:)` | `Search/SearchProvider.swift:58` | `VerificationSearchProviderTests.response` |
| protocol | `SearchProvider` | `Search/SearchProvider.swift:73` | `VerificationGapCoverageTests.remainingProperties` |
| property | `SearchProvider.providerID` | `Search/SearchProvider.swift:74` | `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.capabilities`, `VerificationSearchProviderTests.archonProviderPolicy` (+2) |
| property | `SearchProvider.capabilities` | `Search/SearchProvider.swift:75` | `VerificationSearchProviderTests.capabilities` |
| method | `SearchProvider.search(_:)` | `Search/SearchProvider.swift:76` | `VerificationSearchProviderTests.capabilities`, `VerificationSearchProviderTests.archonProviderPolicy`, `VerificationSearchProviderTests.archonProviderLocalWorkspace` (+8) |
| property | `SearchProvider.capabilities` | `Search/SearchProvider.swift:80` | `VerificationSearchProviderTests.capabilities` |
| struct | `ArchonSearchProvider` | `Search/SearchProvider.swift:94` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `Group4SearchHardeningTests.localOnlyRejectsNetworkSource`, `VerificationGapCoverageTests.remainingProperties` (+4) |
| property | `ArchonSearchProvider.providerID` | `Search/SearchProvider.swift:95` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `VerificationSearchProviderTests.response`, `VerificationSearchProviderTests.capabilities` (+3) |
| property | `ArchonSearchProvider.capabilities` | `Search/SearchProvider.swift:96` | `VerificationSearchProviderTests.capabilities` |
| init | `ArchonSearchProvider.init(engine:providerID:)` | `Search/SearchProvider.swift:104` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `Group4SearchHardeningTests.localOnlyRejectsNetworkSource`, `VerificationGapCoverageTests.remainingProperties` (+4) |
| method | `ArchonSearchProvider.search(_:)` | `Search/SearchProvider.swift:109` | `ArchonSearchFeaturesTests.searchLocalWorkspace`, `ArchonSearchFeaturesTests.providerNetworkPolicy`, `ArchonSearchFeaturesTests.localCorpusSearch` (+15) |
| struct | `SearchQueryRewriter` | `Search/SearchQueryRewriter.swift:7` | `SearchRankingTests.rewriter` |
| init | `SearchQueryRewriter.init()` | `Search/SearchQueryRewriter.swift:8` | `SearchRankingTests.rewriter` |
| method | `SearchQueryRewriter.variants(for:maxVariants:)` | `Search/SearchQueryRewriter.swift:10` | `SearchRankingTests.rewriter` |
| struct | `SearchRankingOptions` | `Search/SearchRankingOptions.swift:7` | `EmbeddingRerankTests.optionsCarriedEmbedding`, `SearchRankingTests.filters`, `VerificationOrchestrationTests.zeroCloudFacade` (+1) |
| property | `SearchRankingOptions.preferRecent` | `Search/SearchRankingOptions.swift:8` | `VerificationSchedulerAndContextTests.rankingOptions` |
| property | `SearchRankingOptions.maxAge` | `Search/SearchRankingOptions.swift:10` | `VerificationSchedulerAndContextTests.rankingOptions` |
| property | `SearchRankingOptions.freshnessHalfLife` | `Search/SearchRankingOptions.swift:12` | `VerificationSchedulerAndContextTests.rankingOptions` |
| property | `SearchRankingOptions.allowHosts` | `Search/SearchRankingOptions.swift:14` | `VerificationSchedulerAndContextTests.rankingOptions` |
| property | `SearchRankingOptions.blockHosts` | `Search/SearchRankingOptions.swift:16` | `VerificationSchedulerAndContextTests.rankingOptions` |
| property | `SearchRankingOptions.maxResults` | `Search/SearchRankingOptions.swift:17` | `VerificationOrchestrationTests.configurationSanitised`, `VerificationSchedulerAndContextTests.rankingOptions` |
| property | `SearchRankingOptions.embedding` | `Search/SearchRankingOptions.swift:19` | `VerificationSchedulerAndContextTests.rankingOptions` |
| init | `SearchRankingOptions.init(preferRecent:maxAge:freshnessHalfLife:allowHosts:blockHosts:maxResults:embedding:)` | `Search/SearchRankingOptions.swift:21` | `EmbeddingRerankTests.optionsCarriedEmbedding`, `SearchRankingTests.filters`, `VerificationOrchestrationTests.zeroCloudFacade` (+1) |
| protocol | `SemanticSimilarity` | `Search/SemanticSimilarity.swift:9` | `SearchRankingTests.semanticRerank`, `VerificationGapCoverageTests.embeddingOptions` |
| method | `SemanticSimilarity.similarity(between:and:)` | `Search/SemanticSimilarity.swift:10` | `SearchRankingTests.appleSimilarityBounds`, `VerificationGapCoverageTests.foundationEmbeddingVector` |
| class | `NaturalLanguageSimilarity` | `Search/SemanticSimilarity.swift:17` | `EmbeddingRerankTests.unavailableLanguageFallback`, `EmbeddingRerankTests.languageCodeRegions`, `SearchRankingTests.appleSimilarityBounds` |
| init | `NaturalLanguageSimilarity.init(language:)` | `Search/SemanticSimilarity.swift:20` | `EmbeddingRerankTests.unavailableLanguageFallback`, `EmbeddingRerankTests.languageCodeRegions`, `SearchRankingTests.appleSimilarityBounds` |
| init | `NaturalLanguageSimilarity.init(languageCode:)` | `Search/SemanticSimilarity.swift:27` | `EmbeddingRerankTests.unavailableLanguageFallback`, `EmbeddingRerankTests.languageCodeRegions`, `SearchRankingTests.appleSimilarityBounds` |
| property | `NaturalLanguageSimilarity.isAvailable` | `Search/SemanticSimilarity.swift:32` | `EmbeddingRerankTests.unavailableLanguageFallback`, `EmbeddingRerankTests.languageCodeRegions`, `SearchRankingTests.appleSimilarityBounds` |
| method | `NaturalLanguageSimilarity.similarity(between:and:)` | `Search/SemanticSimilarity.swift:34` | `SearchRankingTests.appleSimilarityBounds` |
| class | `CompositeSearchEngine` | `SearchEngine/CompositeSearchEngine.swift:6` | `OnDeviceSearchEngineTests.compositeFallbackOnFailure`, `OnDeviceSearchEngineTests.compositePrimarySuccess`, `OnDeviceSearchEngineTests.compositeNilPrimary` (+3) |
| property | `CompositeSearchEngine.primary` | `SearchEngine/CompositeSearchEngine.swift:7` | `VerificationSearchProviderTests.compositeFallback` |
| property | `CompositeSearchEngine.fallback` | `SearchEngine/CompositeSearchEngine.swift:8` | `VerificationGapCoverageTests.remainingProperties` |
| init | `CompositeSearchEngine.init(primary:fallback:)` | `SearchEngine/CompositeSearchEngine.swift:11` | `OnDeviceSearchEngineTests.compositeFallbackOnFailure`, `OnDeviceSearchEngineTests.compositePrimarySuccess`, `OnDeviceSearchEngineTests.compositeNilPrimary` (+3) |
| method | `CompositeSearchEngine.search(_:categories:page:)` | `SearchEngine/CompositeSearchEngine.swift:16` | `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchEngineTests.compositeFallbackOnFailure`, `OnDeviceSearchEngineTests.compositePrimarySuccess` (+14) |
| method | `CompositeSearchEngine.checkHealth()` | `SearchEngine/CompositeSearchEngine.swift:30` | `OnDeviceSearchEngineTests.ddgHealthCheck`, `OnDeviceSearchEngineTests.compositePrimarySuccess`, `OnDeviceSearchEngineTests.compositeNilPrimary` (+1) |
| class | `DuckDuckGoSearchEngine` | `SearchEngine/DuckDuckGoSearchEngine.swift:11` | `OnDeviceSearchEngineTests.ddgHealthCheck`, `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchTests.testDuckDuckGoHTMLParsing` (+2) |
| init | `DuckDuckGoSearchEngine.init(session:)` | `SearchEngine/DuckDuckGoSearchEngine.swift:14` | `OnDeviceSearchEngineTests.ddgHealthCheck`, `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchTests.testDuckDuckGoHTMLParsing` |
| method | `DuckDuckGoSearchEngine.search(_:categories:page:)` | `SearchEngine/DuckDuckGoSearchEngine.swift:18` | `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchEngineTests.compositeFallbackOnFailure`, `OnDeviceSearchEngineTests.compositePrimarySuccess` (+10) |
| method | `DuckDuckGoSearchEngine.checkHealth()` | `SearchEngine/DuckDuckGoSearchEngine.swift:41` | `OnDeviceSearchEngineTests.ddgHealthCheck`, `OnDeviceSearchEngineTests.compositePrimarySuccess`, `OnDeviceSearchEngineTests.compositeNilPrimary` |
| protocol | `SearchEngine` | `SearchEngine/SearchEngine.swift:4` | `SearchRankingTests.registry`, `VerificationNetworkedPipelineTests.clientSearch`, `VerificationSearchProviderTests.searchEngineDefaultOverload` |
| method | `SearchEngine.search(_:categories:page:)` | `SearchEngine/SearchEngine.swift:5` | `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchEngineTests.compositeFallbackOnFailure`, `OnDeviceSearchEngineTests.compositePrimarySuccess` (+16) |
| method | `SearchEngine.checkHealth()` | `SearchEngine/SearchEngine.swift:6` | `OnDeviceSearchEngineTests.ddgHealthCheck`, `OnDeviceSearchEngineTests.compositePrimarySuccess`, `OnDeviceSearchEngineTests.compositeNilPrimary` (+3) |
| method | `SearchEngine.search(_:)` | `SearchEngine/SearchEngine.swift:11` | `OnDeviceSearchEngineTests.ddgHTMLParsing`, `OnDeviceSearchEngineTests.compositeFallbackOnFailure`, `OnDeviceSearchEngineTests.compositePrimarySuccess` (+16) |
| class | `SearchEngineRegistry` | `SearchEngine/SearchEngineRegistry.swift:9` | `SearchRankingTests.registry`, `VerificationSearchProviderTests.registryLifecycle`, `VerificationSearchProviderTests.registryForwardsArguments` (+1) |
| init | `SearchEngineRegistry.init()` | `SearchEngine/SearchEngineRegistry.swift:12` | `SearchRankingTests.registry`, `VerificationSearchProviderTests.registryLifecycle`, `VerificationSearchProviderTests.registryForwardsArguments` |
| method | `SearchEngineRegistry.register(name:engine:)` | `SearchEngine/SearchEngineRegistry.swift:14` | `SearchRankingTests.registry`, `VerificationSearchProviderTests.registryLifecycle`, `VerificationSearchProviderTests.registryForwardsArguments` |
| method | `SearchEngineRegistry.remove(name:)` | `SearchEngine/SearchEngineRegistry.swift:19` | `VerificationSearchProviderTests.localIndexPersistence`, `VerificationSearchProviderTests.registryLifecycle` |
| property | `SearchEngineRegistry.names` | `SearchEngine/SearchEngineRegistry.swift:23` | `SearchRankingTests.registry`, `VerificationSearchProviderTests.registryLifecycle` |
| method | `SearchEngineRegistry.searchAll(_:categories:page:limit:)` | `SearchEngine/SearchEngineRegistry.swift:25` | `SearchRankingTests.registry`, `VerificationSearchProviderTests.registryLifecycle`, `VerificationSearchProviderTests.registryForwardsArguments` |
| type.method | `SearchEngineRegistry.dedupe(_:limit:)` | `SearchEngine/SearchEngineRegistry.swift:46` | `VerificationSearchProviderTests.dedupe` |
| struct | `StealthHeaders` | `StealthScraper/StealthHeaders.swift:4` | `ArchonSearchTests.userAgentRotation`, `ExtendedSearchTests.testStealthHeadersGeneration` |
| type.method | `StealthHeaders.randomUserAgent()` | `StealthScraper/StealthHeaders.swift:13` | `ArchonSearchTests.userAgentRotation`, `ExtendedSearchTests.testStealthHeadersGeneration` |
| type.method | `StealthHeaders.standardHeaders()` | `StealthScraper/StealthHeaders.swift:18` | `ExtendedSearchTests.testStealthHeadersGeneration` |
| typealias | `PlatformImage` | `StealthScraper/StealthWebView.swift:8` | — not covered |
| struct | `ScrapeConfiguration` | `StealthScraper/StealthWebView.swift:15` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `ArchonSearchTests.scraperSelectorFiltering`, `ArchonSearchTests.scraperSelectorEdgeCases` (+5) |
| property | `ScrapeConfiguration.actions` | `StealthScraper/StealthWebView.swift:16` | `VerificationSchedulerAndContextTests.configuration` |
| property | `ScrapeConfiguration.convertToMarkdown` | `StealthScraper/StealthWebView.swift:17` | `VerificationSchedulerAndContextTests.configuration` |
| property | `ScrapeConfiguration.includeSelectors` | `StealthScraper/StealthWebView.swift:18` | `VerificationSchedulerAndContextTests.configuration` |
| property | `ScrapeConfiguration.excludeSelectors` | `StealthScraper/StealthWebView.swift:19` | `VerificationSchedulerAndContextTests.configuration` |
| init | `ScrapeConfiguration.init(actions:convertToMarkdown:includeSelectors:excludeSelectors:)` | `StealthScraper/StealthWebView.swift:21` | `ArchonSearchFeaturesTests.providerNetworkPolicy`, `ArchonSearchTests.scraperSelectorFiltering`, `ArchonSearchTests.scraperSelectorEdgeCases` (+5) |
| enum | `ScrapeAction` | `StealthScraper/StealthWebView.swift:35` | `VerificationSchedulerAndContextTests.configuration` |
| enum.case | `ScrapeAction.scroll(times:)` | `StealthScraper/StealthWebView.swift:36` | `VerificationSchedulerAndContextTests.configuration` |
| enum.case | `ScrapeAction.click(selector:)` | `StealthScraper/StealthWebView.swift:37` | `VerificationSchedulerAndContextTests.configuration` |
| enum.case | `ScrapeAction.waitForSelector(selector:timeout:)` | `StealthScraper/StealthWebView.swift:38` | `VerificationSchedulerAndContextTests.configuration` |
| enum.case | `ScrapeAction.fill(selector:text:)` | `StealthScraper/StealthWebView.swift:39` | `VerificationSchedulerAndContextTests.configuration` |
| enum | `ScrapeOutputLimits` | `StealthScraper/StealthWebView.swift:43` | `VerificationSchedulerAndContextTests.outputLimits` |
| type.property | `ScrapeOutputLimits.maximumBytes` | `StealthScraper/StealthWebView.swift:44` | `VerificationSchedulerAndContextTests.outputLimits` |
| type.property | `ScrapeOutputLimits.maximumCharacters` | `StealthScraper/StealthWebView.swift:46` | `VerificationSchedulerAndContextTests.outputLimits` |
| type.property | `ScrapeOutputLimits.maximumTitleBytes` | `StealthScraper/StealthWebView.swift:47` | `VerificationSchedulerAndContextTests.outputLimits` |
| type.property | `ScrapeOutputLimits.maximumSnapshotWidth` | `StealthScraper/StealthWebView.swift:48` | `VerificationSchedulerAndContextTests.outputLimits` |
| type.property | `ScrapeOutputLimits.maximumSnapshotHeight` | `StealthScraper/StealthWebView.swift:49` | `VerificationSchedulerAndContextTests.outputLimits` |
| class | `StealthScraper` | `StealthScraper/StealthWebView.swift:53` | `ArchonSearchTests.citationMatching`, `ArchonSearchTests.scraperSelectorFiltering`, `ArchonSearchTests.scraperSelectorEdgeCases` (+3) |
| struct | `StealthScraper.ScrapeResult` | `StealthScraper/StealthWebView.swift:55` | `VerificationSchedulerAndContextTests.outputLimits` |
| property | `StealthScraper.ScrapeResult.urlString` | `StealthScraper/StealthWebView.swift:56` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.queueNodeInfo`, `VerificationSchedulerAndContextTests.legacyPriorityAndState` (+1) |
| property | `StealthScraper.ScrapeResult.html` | `StealthScraper/StealthWebView.swift:57` | `VerificationSchedulerAndContextTests.outputLimits` |
| property | `StealthScraper.ScrapeResult.text` | `StealthScraper/StealthWebView.swift:58` | `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records`, `VerificationSchedulerAndContextTests.cacheRepository` (+4) |
| property | `StealthScraper.ScrapeResult.title` | `StealthScraper/StealthWebView.swift:59` | `VerificationSchedulerAndContextTests.crawlModels`, `VerificationSchedulerAndContextTests.outputLimits`, `VerificationSchedulerAndContextTests.records` (+5) |
| init | `StealthScraper.init()` | `StealthScraper/StealthWebView.swift:67` | `ArchonSearchTests.scraperSelectorFiltering`, `ArchonSearchTests.scraperSelectorEdgeCases`, `VerificationSchedulerAndContextTests.scrapePolicy` |
| init | `StealthScraper.init(localWorkspaceRoots:)` | `StealthScraper/StealthWebView.swift:72` | `ArchonSearchTests.scraperSelectorFiltering`, `ArchonSearchTests.scraperSelectorEdgeCases`, `VerificationSchedulerAndContextTests.scrapePolicy` |
| method | `StealthScraper.scrape(url:configuration:)` | `StealthScraper/StealthWebView.swift:81` | `ArchonSearchTests.scraperSelectorFiltering`, `ArchonSearchTests.scraperSelectorEdgeCases`, `VerificationSchedulerAndContextTests.scrapePolicy` |
| method | `StealthScraper.webView(_:decidePolicyFor:decisionHandler:)` | `StealthScraper/StealthWebView.swift:282` | — not covered |
| method | `StealthScraper.webView(_:didFinish:)` | `StealthScraper/StealthWebView.swift:296` | — not covered |
| method | `StealthScraper.webView(_:didFail:withError:)` | `StealthScraper/StealthWebView.swift:302` | — not covered |
| method | `StealthScraper.webView(_:didFailProvisionalNavigation:withError:)` | `StealthScraper/StealthWebView.swift:308` | — not covered |
| type.property | `AgentReachArguments.generationSchema` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `AgentReachArguments.generatedContent` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `AgentReachArguments.PartiallyGenerated` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `AgentReachArguments.PartiallyGenerated.id` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `AgentReachArguments.PartiallyGenerated.channel` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.readRoutesByDomain` (+4) |
| property | `AgentReachArguments.PartiallyGenerated.action` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.multiPlatformSearch`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| property | `AgentReachArguments.PartiallyGenerated.target` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `AgentReachArguments.PartiallyGenerated.limit` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.agentReachTool` (+2) |
| property | `AgentReachArguments.PartiallyGenerated.language` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.agentReachTool`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| init | `AgentReachArguments.PartiallyGenerated.init(_:)` | `Tools/AgentReachTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `AgentReachArguments` | `Tools/AgentReachTool.swift:8` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `AgentReachArguments.channel` | `Tools/AgentReachTool.swift:9` | `VerificationReachAndToolsTests.channelMetadata`, `VerificationReachAndToolsTests.identifiers`, `VerificationReachAndToolsTests.readRoutesByDomain` (+4) |
| property | `AgentReachArguments.action` | `Tools/AgentReachTool.swift:10` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.multiPlatformSearch`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| property | `AgentReachArguments.target` | `Tools/AgentReachTool.swift:11` | `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `AgentReachArguments.limit` | `Tools/AgentReachTool.swift:12` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.readRoutesByDomain`, `VerificationReachAndToolsTests.agentReachTool` (+2) |
| property | `AgentReachArguments.language` | `Tools/AgentReachTool.swift:13` | `VerificationReachAndToolsTests.requestsAndResults`, `VerificationReachAndToolsTests.agentReachTool`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| init | `AgentReachArguments.init(channel:action:target:limit:language:)` | `Tools/AgentReachTool.swift:15` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `AgentReachTool` | `Tools/AgentReachTool.swift:54` | `AgentReachTests.agentToolsSchemaAndExecution`, `VerificationReachAndToolsTests.agentReachTool`, `VerificationReachAndToolsTests.toolProtocol` (+1) |
| property | `AgentReachTool.name` | `Tools/AgentReachTool.swift:55` | `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.agentReachTool` (+1) |
| property | `AgentReachTool.description` | `Tools/AgentReachTool.swift:56` | `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.agentReachTool` (+1) |
| property | `AgentReachTool.client` | `Tools/AgentReachTool.swift:57` | `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.agentReachTool` |
| init | `AgentReachTool.init(configuration:)` | `Tools/AgentReachTool.swift:59` | `VerificationReachAndToolsTests.agentReachTool`, `VerificationReachAndToolsTests.toolProtocol` |
| init | `AgentReachTool.init(client:)` | `Tools/AgentReachTool.swift:63` | `VerificationReachAndToolsTests.agentReachTool`, `VerificationReachAndToolsTests.toolProtocol`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| method | `AgentReachTool.execute(channel:action:target:limit:language:)` | `Tools/AgentReachTool.swift:68` | `AgentReachTests.orderedFallbackAndTerminalErrors`, `VerificationReachAndToolsTests.unsupportedAction`, `VerificationReachAndToolsTests.webSearchTool` (+2) |
| method | `AgentReachTool.call(argumentsJSON:)` | `Tools/AgentReachTool.swift:103` | `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.agentReachTool` (+1) |
| typealias | `AgentReachTool.Arguments` | `Tools/AgentReachTool.swift:162` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| typealias | `AgentReachTool.Output` | `Tools/AgentReachTool.swift:163` | `LocalCLIBridgeProcessTests.exitedProcessWithBackgroundChildReturns`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| method | `AgentReachTool.call(arguments:)` | `Tools/AgentReachTool.swift:165` | `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.agentReachTool` (+1) |
| type.property | `ReadWebPageArguments.generationSchema` | `Tools/ReadWebPageTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ReadWebPageArguments.generatedContent` | `Tools/ReadWebPageTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `ReadWebPageArguments.PartiallyGenerated` | `Tools/ReadWebPageTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ReadWebPageArguments.PartiallyGenerated.id` | `Tools/ReadWebPageTool.swift:7` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ReadWebPageArguments.PartiallyGenerated.url` | `Tools/ReadWebPageTool.swift:7` | `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| init | `ReadWebPageArguments.PartiallyGenerated.init(_:)` | `Tools/ReadWebPageTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `ReadWebPageArguments` | `Tools/ReadWebPageTool.swift:8` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ReadWebPageArguments.url` | `Tools/ReadWebPageTool.swift:9` | `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| init | `ReadWebPageArguments.init(url:)` | `Tools/ReadWebPageTool.swift:11` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `ReadWebPageTool` | `Tools/ReadWebPageTool.swift:26` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.toolProtocol` (+1) |
| property | `ReadWebPageTool.name` | `Tools/ReadWebPageTool.swift:27` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| property | `ReadWebPageTool.description` | `Tools/ReadWebPageTool.swift:28` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| property | `ReadWebPageTool.router` | `Tools/ReadWebPageTool.swift:29` | `VerificationReachAndToolsTests.readWebPageTool` |
| init | `ReadWebPageTool.init(router:)` | `Tools/ReadWebPageTool.swift:31` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.toolProtocol` (+1) |
| init | `ReadWebPageTool.init(crawlClient:nativeReader:)` | `Tools/ReadWebPageTool.swift:35` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.readWebPageTool`, `VerificationReachAndToolsTests.toolProtocol` (+1) |
| method | `ReadWebPageTool.execute(urlString:)` | `Tools/ReadWebPageTool.swift:40` | `VerificationReachAndToolsTests.unsupportedAction`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+1) |
| method | `ReadWebPageTool.call(argumentsJSON:)` | `Tools/ReadWebPageTool.swift:50` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| typealias | `ReadWebPageTool.Arguments` | `Tools/ReadWebPageTool.swift:63` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| typealias | `ReadWebPageTool.Output` | `Tools/ReadWebPageTool.swift:64` | `LocalCLIBridgeProcessTests.exitedProcessWithBackgroundChildReturns`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| method | `ReadWebPageTool.call(arguments:)` | `Tools/ReadWebPageTool.swift:66` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| type.property | `ResearchArguments.generationSchema` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ResearchArguments.generatedContent` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `ResearchArguments.PartiallyGenerated` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ResearchArguments.PartiallyGenerated.id` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `ResearchArguments.PartiallyGenerated.topic` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ResearchArguments.PartiallyGenerated.maxRounds` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ResearchArguments.PartiallyGenerated.maxDocuments` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| init | `ResearchArguments.PartiallyGenerated.init(_:)` | `Tools/ResearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `ResearchArguments` | `Tools/ResearchTool.swift:8` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ResearchArguments.topic` | `Tools/ResearchTool.swift:9` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ResearchArguments.maxRounds` | `Tools/ResearchTool.swift:10` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `ResearchArguments.maxDocuments` | `Tools/ResearchTool.swift:11` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| init | `ResearchArguments.init(topic:maxRounds:maxDocuments:)` | `Tools/ResearchTool.swift:13` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `ResearchTool` | `Tools/ResearchTool.swift:34` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationOrchestrationTests.convenienceInitialisers`, `VerificationOrchestrationTests.researchTool` (+2) |
| property | `ResearchTool.name` | `Tools/ResearchTool.swift:35` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationOrchestrationTests.researchTool`, `VerificationReachAndToolsTests.webSearchTool` (+3) |
| property | `ResearchTool.description` | `Tools/ResearchTool.swift:36` | `VerificationOrchestrationTests.researchFailures`, `VerificationOrchestrationTests.researchTool`, `VerificationReachAndToolsTests.webSearchTool` (+3) |
| property | `ResearchTool.coordinator` | `Tools/ResearchTool.swift:37` | `VerificationOrchestrationTests.convenienceInitialisers` |
| init | `ResearchTool.init(coordinator:)` | `Tools/ResearchTool.swift:39` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationOrchestrationTests.convenienceInitialisers` |
| init | `ResearchTool.init(searchEngine:retrievalRouter:options:)` | `Tools/ResearchTool.swift:43` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationOrchestrationTests.convenienceInitialisers`, `VerificationOrchestrationTests.researchTool` (+2) |
| init | `ResearchTool.init(searxngClient:retrievalRouter:options:)` | `Tools/ResearchTool.swift:55` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationOrchestrationTests.convenienceInitialisers`, `VerificationOrchestrationTests.researchTool` (+1) |
| method | `ResearchTool.execute(topic:maxRounds:maxDocuments:)` | `Tools/ResearchTool.swift:64` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationOrchestrationTests.researchTool`, `VerificationReachAndToolsTests.unsupportedAction` (+3) |
| method | `ResearchTool.call(argumentsJSON:)` | `Tools/ResearchTool.swift:86` | `VerificationOrchestrationTests.researchTool`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| typealias | `ResearchTool.Arguments` | `Tools/ResearchTool.swift:99` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| typealias | `ResearchTool.Output` | `Tools/ResearchTool.swift:100` | `LocalCLIBridgeProcessTests.exitedProcessWithBackgroundChildReturns`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| method | `ResearchTool.call(arguments:)` | `Tools/ResearchTool.swift:102` | `VerificationOrchestrationTests.researchTool`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| protocol | `Tool` | `Tools/Tool.swift:4` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.toolProtocol`, `VerificationReachAndToolsTests.argumentModels` (+1) |
| property | `Tool.name` | `Tools/Tool.swift:5` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| property | `Tool.description` | `Tools/Tool.swift:6` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| method | `Tool.call(argumentsJSON:)` | `Tools/Tool.swift:7` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| type.property | `WebSearchArguments.generationSchema` | `Tools/WebSearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `WebSearchArguments.generatedContent` | `Tools/WebSearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `WebSearchArguments.PartiallyGenerated` | `Tools/WebSearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `WebSearchArguments.PartiallyGenerated.id` | `Tools/WebSearchTool.swift:7` | `VerificationReachAndToolsTests.requestsAndResults` |
| property | `WebSearchArguments.PartiallyGenerated.query` | `Tools/WebSearchTool.swift:7` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `WebSearchArguments.PartiallyGenerated.maxResults` | `Tools/WebSearchTool.swift:7` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| init | `WebSearchArguments.PartiallyGenerated.init(_:)` | `Tools/WebSearchTool.swift:7` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `WebSearchArguments` | `Tools/WebSearchTool.swift:8` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `WebSearchArguments.query` | `Tools/WebSearchTool.swift:9` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| property | `WebSearchArguments.maxResults` | `Tools/WebSearchTool.swift:10` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| init | `WebSearchArguments.init(query:maxResults:)` | `Tools/WebSearchTool.swift:12` | `VerificationReachAndToolsTests.argumentModels`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| struct | `WebSearchTool` | `Tools/WebSearchTool.swift:30` | `GroundingAndResearchTests.testToolImplementations`, `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationReachAndToolsTests.webSearchTool` (+2) |
| property | `WebSearchTool.name` | `Tools/WebSearchTool.swift:31` | `GroundingAndResearchTests.testToolImplementations`, `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationReachAndToolsTests.webSearchTool` (+3) |
| property | `WebSearchTool.description` | `Tools/WebSearchTool.swift:32` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| property | `WebSearchTool.client` | `Tools/WebSearchTool.swift:33` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.agentReachTool` |
| init | `WebSearchTool.init()` | `Tools/WebSearchTool.swift:35` | `GroundingAndResearchTests.testToolImplementations`, `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationReachAndToolsTests.webSearchTool` (+2) |
| init | `WebSearchTool.init(client:)` | `Tools/WebSearchTool.swift:39` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.toolProtocol` (+1) |
| init | `WebSearchTool.init(endpoint:)` | `Tools/WebSearchTool.swift:43` | `GroundingAndResearchTests.testToolImplementations`, `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationReachAndToolsTests.webSearchTool` |
| method | `WebSearchTool.execute(query:maxResults:)` | `Tools/WebSearchTool.swift:52` | `OnDeviceSearchTests.testToolsOnDeviceExecution`, `VerificationReachAndToolsTests.unsupportedAction`, `VerificationReachAndToolsTests.webSearchTool` (+2) |
| method | `WebSearchTool.call(argumentsJSON:)` | `Tools/WebSearchTool.swift:65` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| typealias | `WebSearchTool.Arguments` | `Tools/WebSearchTool.swift:79` | `VerificationReachAndToolsTests.foundationModelsBridge` |
| typealias | `WebSearchTool.Output` | `Tools/WebSearchTool.swift:80` | `LocalCLIBridgeProcessTests.exitedProcessWithBackgroundChildReturns`, `VerificationReachAndToolsTests.foundationModelsBridge` |
| method | `WebSearchTool.call(arguments:)` | `Tools/WebSearchTool.swift:82` | `GroundingAndResearchTests.testToolImplementations`, `VerificationReachAndToolsTests.webSearchTool`, `VerificationReachAndToolsTests.readWebPageTool` (+2) |
| struct | `ArchonChatMessage` | `UI/ArchonChatMessage.swift:5` | `ArchonSearchClientTests.chatMessageSemantics`, `VerificationOrchestrationTests.chatMessage`, `VerificationOrchestrationTests.viewsRender` |
| enum | `ArchonChatMessage.Role` | `UI/ArchonChatMessage.swift:6` | `VerificationOrchestrationTests.chatMessage` |
| enum.case | `ArchonChatMessage.Role.user` | `UI/ArchonChatMessage.swift:7` | `VerificationOrchestrationTests.chatMessage`, `VerificationOrchestrationTests.viewModelStandardFailure`, `VerificationOrchestrationTests.viewsRender` |
| enum.case | `ArchonChatMessage.Role.assistant` | `UI/ArchonChatMessage.swift:8` | `VerificationOrchestrationTests.chatMessage`, `VerificationOrchestrationTests.viewModelStandardFailure`, `VerificationOrchestrationTests.viewsRender` |
| property | `ArchonChatMessage.id` | `UI/ArchonChatMessage.swift:11` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.composerMode`, `VerificationOrchestrationTests.chatMessage` |
| property | `ArchonChatMessage.role` | `UI/ArchonChatMessage.swift:12` | `ArchonSearchClientTests.chatMessageSemantics`, `VerificationOrchestrationTests.chatMessage`, `VerificationOrchestrationTests.viewModelStandardFailure` |
| property | `ArchonChatMessage.content` | `UI/ArchonChatMessage.swift:13` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.viewModelStandardFailure`, `VerificationOrchestrationTests.viewModelDeepResearch` |
| property | `ArchonChatMessage.citations` | `UI/ArchonChatMessage.swift:14` | `ArchonSearchClientTests.chatMessageSemantics`, `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.researchFailures` (+3) |
| property | `ArchonChatMessage.timestamp` | `UI/ArchonChatMessage.swift:15` | `VerificationOrchestrationTests.lifecycle`, `VerificationOrchestrationTests.failureEvents`, `VerificationOrchestrationTests.chatMessage` |
| init | `ArchonChatMessage.init(id:role:content:citations:timestamp:)` | `UI/ArchonChatMessage.swift:17` | `ArchonSearchClientTests.chatMessageSemantics`, `VerificationOrchestrationTests.chatMessage`, `VerificationOrchestrationTests.viewsRender` |
| struct | `ArchonChatView` | `UI/ArchonChatView.swift:5` | `VerificationOrchestrationTests.viewsRender` |
| property | `ArchonChatView.viewModel` | `UI/ArchonChatView.swift:6` | `VerificationOrchestrationTests.viewsRender` |
| init | `ArchonChatView.init(client:)` | `UI/ArchonChatView.swift:8` | `VerificationOrchestrationTests.viewsRender` |
| init | `ArchonChatView.init(viewModel:)` | `UI/ArchonChatView.swift:12` | `VerificationOrchestrationTests.viewsRender` |
| property | `ArchonChatView.body` | `UI/ArchonChatView.swift:16` | — not covered |
| class | `ArchonChatViewModel` | `UI/ArchonChatViewModel.swift:8` | `ArchonSearchClientTests.viewModelInitialization`, `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure` (+2) |
| property | `ArchonChatViewModel.messages` | `UI/ArchonChatViewModel.swift:9` | `ArchonSearchClientTests.viewModelInitialization`, `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure` (+2) |
| property | `ArchonChatViewModel.inputText` | `UI/ArchonChatViewModel.swift:10` | `ArchonSearchClientTests.viewModelInitialization`, `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure` (+1) |
| property | `ArchonChatViewModel.mode` | `UI/ArchonChatViewModel.swift:11` | `ArchonSearchClientTests.viewModelInitialization`, `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelDeepResearch` (+1) |
| property | `ArchonChatViewModel.isSearching` | `UI/ArchonChatViewModel.swift:12` | `ArchonSearchClientTests.viewModelInitialization`, `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure` (+2) |
| property | `ArchonChatViewModel.errorMessage` | `UI/ArchonChatViewModel.swift:13` | `ArchonSearchClientTests.viewModelInitialization`, `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure` (+1) |
| init | `ArchonChatViewModel.init(client:)` | `UI/ArchonChatViewModel.swift:17` | `ArchonSearchClientTests.viewModelInitialization`, `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure` (+2) |
| method | `ArchonChatViewModel.sendQuery()` | `UI/ArchonChatViewModel.swift:22` | `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure`, `VerificationOrchestrationTests.viewModelDeepResearch` |
| struct | `CitationBadgeView` | `UI/CitationBadgeView.swift:5` | `VerificationOrchestrationTests.viewsRender` |
| property | `CitationBadgeView.citation` | `UI/CitationBadgeView.swift:6` | `VerificationOrchestrationTests.viewsRender` |
| init | `CitationBadgeView.init(citation:)` | `UI/CitationBadgeView.swift:9` | `VerificationOrchestrationTests.viewsRender` |
| property | `CitationBadgeView.body` | `UI/CitationBadgeView.swift:13` | — not covered |
| enum | `SearchComposerMode` | `UI/SearchComposerView.swift:5` | `ArchonSearchClientTests.composerModes`, `VerificationOrchestrationTests.composerMode`, `VerificationOrchestrationTests.viewsRender` |
| enum.case | `SearchComposerMode.standard` | `UI/SearchComposerView.swift:6` | `ArchonSearchClientTests.viewModelInitialization`, `ArchonSearchClientTests.composerModes`, `VerificationOrchestrationTests.composerMode` (+2) |
| enum.case | `SearchComposerMode.deepResearch` | `UI/SearchComposerView.swift:7` | `ArchonSearchClientTests.composerModes`, `VerificationOrchestrationTests.composerMode`, `VerificationOrchestrationTests.viewModelDeepResearch` (+1) |
| property | `SearchComposerMode.id` | `UI/SearchComposerView.swift:9` | `VerificationOrchestrationTests.researchHappyPath`, `VerificationOrchestrationTests.composerMode`, `VerificationOrchestrationTests.chatMessage` |
| struct | `SearchComposerView` | `UI/SearchComposerView.swift:13` | `VerificationOrchestrationTests.viewsRender` |
| property | `SearchComposerView.text` | `UI/SearchComposerView.swift:14` | `VerificationOrchestrationTests.searchAnswer`, `VerificationOrchestrationTests.viewsRender` |
| property | `SearchComposerView.mode` | `UI/SearchComposerView.swift:15` | `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelDeepResearch`, `VerificationOrchestrationTests.viewsRender` |
| property | `SearchComposerView.isSearching` | `UI/SearchComposerView.swift:16` | `VerificationOrchestrationTests.viewModelBlankInput`, `VerificationOrchestrationTests.viewModelStandardFailure`, `VerificationOrchestrationTests.viewModelDeepResearch` (+1) |
| property | `SearchComposerView.onSend` | `UI/SearchComposerView.swift:17` | `VerificationOrchestrationTests.viewsRender` |
| init | `SearchComposerView.init(text:mode:isSearching:onSend:)` | `UI/SearchComposerView.swift:19` | `VerificationOrchestrationTests.viewsRender` |
| property | `SearchComposerView.body` | `UI/SearchComposerView.swift:31` | — not covered |
