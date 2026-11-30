# ArchonMemory verification report

Scope: product `ArchonMemory` (target `ArchonMemory`), audited from commit `4b24fe25ff85d85d7c2a944bd361dc5407a48301` on branch `devin/verification-archonmemory-4b24fe25`.
Everything below was generated in this audit session. Nothing is carried over from earlier reports.

## Purpose of the product

ArchonMemory is the on-device long-term memory layer of ArchonKit. `ArchonClient` (an actor) extracts facts from conversations with an LLM provider, embeds them, and stores them in a GRDB/SQLite `LocalVectorStore` with hybrid vector + FTS search, temporal validity and supersession chains, history, recall messages, rolling summaries and core memory blocks. Around it sit a knowledge graph (`LocalGraphStore`), a RAG pipeline (document loaders, chunkers, `KnowledgeBaseIndex`, `KnowledgeRetriever`), competitive-research memory, embedding/LLM providers (mock, OpenAI, Ollama, Apple), and system integrations (agent tools, context contributor, App Intents, Core Spotlight, BackgroundTasks, CloudKit sync).

## Result

| Item | Value |
|---|---|
| Public symbols inventoried (symbol graph) | 873 |
| Symbols mapped to an asserting test | 867 |
| Symbols not covered | 6 (4 platform-bound methods, 2 compiler-synthesized typealiases) |
| Tests before the audit | 94 tests in 26 suites, all passing |
| Tests after the audit | 250 tests in 39 suites, all passing |
| Tests added | 156 `@Test` functions in 13 suites |
| Product bugs fixed | 9 (7 in the product branch, 2 integration fixes below) |
| Status | partial (see "Limitations") |

## Integration update at `6bd132d` (2026-11-29)

The first direct macOS 27 `.xctest` run terminated the ArchonMemory bundle with exit `-5`. The cause was a continuation misuse in OCR ingestion: `MultiModalIngestion` could resume the same checked continuation through both an error path and the Vision completion handler. An intermediate integration fix used a lock-protected single-resume continuation and moved the synchronous Vision request off cooperative executor threads. Final macOS 27 CI then exposed a platform accurate-OCR failure across legacy revision 3, modern revision 3 (including CPU preference), and legacy revision 2. Fast recognition works, so macOS `OCRDocumentProcessor` tries accurate OCR and falls back to fast OCR when accurate fails or returns no text, while preserving EXIF orientation; non-macOS platforms use accurate modern asynchronous OCR. Final macOS 27 bundle evidence is recorded in the top-level `VERIFICATION_REPORT.md`.

## How the inventory was built

```bash
export DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer
swift build --target ArchonMemory
swift symbolgraph-extract -module-name ArchonMemory -minimum-access-level public \
  -target arm64-apple-macosx27.0 -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -I .build/debug/Modules -I .build/checkouts/GRDB.swift/Sources/CSQLite \
  -output-dir .build/symbolgraph-memory
```

The graph contains 873 public symbols in 103 top-level types: 350 property, 229 method, 128 init, 66 struct, 56 case, 16 enum, 14 class, 11 protocol, 2 typealias, 1 op.

Mapping method: a script walks every symbol and looks for its identifier in a test file that also names its parent type (protocol requirements are matched through the concrete conformer the tests call; initializers and synthesized `Codable`/`Equatable` members are matched through tests that construct, round-trip and compare the type). `VerificationSupport.swift` is excluded because it holds fixtures, not assertions. The result was then reviewed by hand per type. This is a reference-level mapping, not line coverage: it shows that each symbol is exercised by a test that asserts on its result, and it does not prove that every branch behind the symbol is reached. Code coverage could not be collected because the macOS test bundle cannot be loaded on this host.

## API coverage matrix

"Symbols" counts the type plus all of its public members. "Not covered" lists members with no asserting test.

### Core (410 symbols in 38 top-level types)

| Type | Source | Symbols | Not covered | Main asserting test files |
|---|---|---:|---|---|
| `ArchonClient` | `Core/ArchonClient.swift` | 50 | - | ClientVerificationTests, IntegrationVerificationTests |
| `ArchonClientIntentRegistry` | `Core/ArchonClient.swift` | 6 | - | ClientVerificationTests, IntegrationVerificationTests |
| `ArchonConfig` | `Core/ArchonConfig.swift` | 15 | - | CoreModelVerificationTests, ClientVerificationTests |
| `ArchonMemoryError` | `Core/ArchonMemoryError.swift` | 11 | - | CoreModelVerificationTests, ClientVerificationTests |
| `ArchonMemoryExport` | `Core/ArchonMemoryExport.swift` | 10 | - | ClientVerificationTests, CoreModelVerificationTests |
| `CompetitiveInsight` | `Core/CompetitiveResearch.swift` | 16 | - | IntegrationVerificationTests |
| `CompetitiveInsightConfidence` | `Core/CompetitiveResearch.swift` | 7 | - | IntegrationVerificationTests |
| `CompetitiveInsightFilter` | `Core/CompetitiveResearch.swift` | 9 | - | IntegrationVerificationTests |
| `CompetitiveInsightKind` | `Core/CompetitiveResearch.swift` | 6 | - | IntegrationVerificationTests |
| `CompetitiveInsightMatch` | `Core/CompetitiveResearch.swift` | 6 | - | IntegrationVerificationTests |
| `CompetitiveResearchIngestionReport` | `Core/CompetitiveResearch.swift` | 7 | - | IntegrationVerificationTests |
| `CompetitiveResearchSeed` | `Core/CompetitiveResearch.swift` | 2 | - | ClientVerificationTests, CoreModelVerificationTests |
| `CompetitiveResearchSnapshot` | `Core/CompetitiveResearch.swift` | 15 | - | IntegrationVerificationTests |
| `CompetitiveSource` | `Core/CompetitiveResearch.swift` | 10 | - | IntegrationVerificationTests |
| `ConversationSummary` | `Core/ConversationSummary.swift` | 12 | - | CoreModelVerificationTests, StorageVerificationTests |
| `CoreMemoryBlock` | `Core/CoreMemoryBlock.swift` | 7 | - | CoreModelVerificationTests, IntegrationVerificationTests |
| `DocumentItem` | `Core/Document.swift` | 16 | - | CoreModelVerificationTests, StorageVerificationTests |
| `Entity` | `Core/Entity.swift` | 16 | - | IntegrationVerificationTests, CoreModelVerificationTests |
| `GraphTriple` | `Core/Relation.swift` | 8 | - | ClientVerificationTests, CoreModelVerificationTests |
| `MemoryAction` | `Core/MemoryHistoryItem.swift` | 5 | - | CoreModelVerificationTests |
| `MemoryChangeset` | `Core/StructuredExtraction.swift` | 6 | - | CoreModelVerificationTests |
| `MemoryExtractionPolicy` | `Core/MemoryPolicies.swift` | 7 | - | CoreModelVerificationTests, IntelligenceVerificationTests |
| `MemoryExtractionSkip` | `Core/StructuredExtraction.swift` | 5 | - | CoreModelVerificationTests |
| `MemoryFeedbackEvent` | `Core/CompetitiveResearch.swift` | 9 | - | ClientVerificationTests, CoreModelVerificationTests |
| `MemoryFeedbackKind` | `Core/CompetitiveResearch.swift` | 7 | - | IntegrationVerificationTests, StorageVerificationTests |
| `MemoryFilter` | `Core/MemoryFilter.swift` | 9 | - | ClientVerificationTests, CoreModelVerificationTests |
| `MemoryHistoryItem` | `Core/MemoryHistoryItem.swift` | 10 | - | CoreModelVerificationTests, StorageVerificationTests |
| `MemoryItem` | `Core/MemoryItem.swift` | 24 | - | IntegrationVerificationTests, CoreModelVerificationTests |
| `MemoryOperation` | `Core/StructuredExtraction.swift` | 14 | - | CoreModelVerificationTests, IntelligenceVerificationTests |
| `MemoryRetrievalPolicy` | `Core/MemoryPolicies.swift` | 6 | - | CoreModelVerificationTests, ClientVerificationTests |
| `MemorySkipReason` | `Core/StructuredExtraction.swift` | 10 | - | CoreModelVerificationTests |
| `MemoryTier` | `Core/MemoryTier.swift` | 5 | - | CoreModelVerificationTests |
| `Message` | `Core/Message.swift` | 13 | - | CoreModelVerificationTests, StorageVerificationTests |
| `ProviderProfile` | `Core/CompetitiveResearch.swift` | 13 | - | IntegrationVerificationTests |
| `RecallMessage` | `Core/MemoryTier.swift` | 10 | - | CoreModelVerificationTests, StorageVerificationTests |
| `Relation` | `Core/Relation.swift` | 16 | - | IntegrationVerificationTests, CoreModelVerificationTests |
| `SearchResult` | `Core/SearchResult.swift` | 8 | - | CoreModelVerificationTests |
| `StructuredExtractionResponse` | `Core/StructuredExtraction.swift` | 4 | - | CoreModelVerificationTests, IntelligenceVerificationTests |

### Storage (157 symbols in 15 top-level types)

| Type | Source | Symbols | Not covered | Main asserting test files |
|---|---|---:|---|---|
| `GraphStore` | `Storage/GraphStore.swift` | 17 | - | StorageVerificationTests |
| `HybridRankedCandidate` | `Storage/HybridRanking.swift` | 6 | - | StorageVerificationTests |
| `HybridRankingCandidate` | `Storage/HybridRanking.swift` | 7 | - | StorageVerificationTests |
| `HybridRankingOptions` | `Storage/HybridRanking.swift` | 10 | - | StorageVerificationTests |
| `InMemoryVectorIndex` | `Storage/InMemoryVectorIndex.swift` | 8 | - | StorageVerificationTests |
| `LocalGraphStore` | `Storage/LocalGraphStore.swift` | 16 | - | StorageVerificationTests, ClientVerificationTests |
| `LocalVectorStore` | `Storage/LocalVectorStore.swift` | 31 | - | StorageVerificationTests, ClientVerificationTests |
| `VectorIndex` | `Storage/VectorIndex.swift` | 7 | - | StorageVerificationTests |
| `VectorIndexError` | `Storage/VectorIndex.swift` | 7 | - | CoreModelVerificationTests, StorageVerificationTests |
| `VectorIndexMatch` | `Storage/VectorIndex.swift` | 5 | - | CoreModelVerificationTests |
| `VectorIndexQuery` | `Storage/VectorIndex.swift` | 5 | - | CoreModelVerificationTests, StorageVerificationTests |
| `VectorIndexRebuildSource` | `Storage/VectorIndexRebuildSource.swift` | 2 | - | StorageVerificationTests |
| `VectorIndexRecord` | `Storage/VectorIndex.swift` | 5 | - | CoreModelVerificationTests, StorageVerificationTests |
| `VectorMath` | `Storage/VectorMath.swift` | 5 | - | StorageVerificationTests, IntelligenceVerificationTests |
| `VectorStore` | `Storage/VectorStore.swift` | 26 | - | CompetitiveResearchTests |

### RAG (159 symbols in 26 top-level types)

| Type | Source | Symbols | Not covered | Main asserting test files |
|---|---|---:|---|---|
| `AppleNotesExportLoader` | `RAG/DocumentLoader.swift` | 5 | - | RAGVerificationTests |
| `AutoDocumentLoader` | `RAG/DocumentLoader.swift` | 5 | - | RAGVerificationTests |
| `Citation` | `RAG/CitationTracker.swift` | 13 | - | RAGVerificationTests |
| `CodeDocumentLoader` | `RAG/DocumentLoader.swift` | 5 | - | RAGVerificationTests |
| `CodeSyntaxChunker` | `RAG/ChunkingStrategies.swift` | 4 | - | RAGVerificationTests |
| `DocumentChunk` | `RAG/ChunkingStrategies.swift` | 13 | - | RAGVerificationTests |
| `DocumentChunker` | `RAG/ChunkingStrategies.swift` | 2 | - | RAGVerificationTests |
| `DocumentFilter` | `RAG/KnowledgeBaseIndex.swift` | 7 | - | RAGVerificationTests |
| `DocumentInputLimits` | `RAG/DocumentLoader.swift` | 6 | - | RAGVerificationTests |
| `DocumentLoader` | `RAG/DocumentLoader.swift` | 4 | - | RAGVerificationTests |
| `DocumentPage` | `RAG/DocumentLoader.swift` | 6 | - | RAGVerificationTests |
| `KnowledgeBaseIndex` | `RAG/KnowledgeBaseIndex.swift` | 8 | - | RAGVerificationTests |
| `LayoutAwarePDFChunker` | `RAG/ChunkingStrategies.swift` | 4 | - | RAGVerificationTests |
| `LoadedDocument` | `RAG/DocumentLoader.swift` | 12 | - | RAGVerificationTests |
| `MarkdownDocumentLoader` | `RAG/DocumentLoader.swift` | 5 | - | RAGVerificationTests |
| `MultiModalIngestionProvider` | `RAG/MultiModalIngestion.swift` | 3 | - | RAGVerificationTests |
| `OCRDocumentProcessor` | `RAG/MultiModalIngestion.swift` | 6 | - | RAGVerificationTests |
| `PDFDocumentLoader` | `RAG/DocumentLoader.swift` | 5 | - | RAGVerificationTests |
| `PlainTextDocumentLoader` | `RAG/DocumentLoader.swift` | 6 | - | RAGVerificationTests |
| `ProvenanceRecord` | `RAG/CitationTracker.swift` | 9 | - | RAGVerificationTests |
| `RAGContext` | `RAG/CitationTracker.swift` | 7 | - | RAGVerificationTests |
| `RAGContextBuilder` | `RAG/CitationTracker.swift` | 3 | - | RAGVerificationTests |
| `RAGRetriever` | `RAG/KnowledgeBaseIndex.swift` | 4 | - | RAGVerificationTests |
| `RecursiveCharacterChunker` | `RAG/ChunkingStrategies.swift` | 6 | - | RAGVerificationTests |
| `RetrievalResult` | `RAG/KnowledgeBaseIndex.swift` | 6 | - | RAGVerificationTests |
| `StructuredDataDocumentLoader` | `RAG/DocumentLoader.swift` | 5 | - | RAGVerificationTests |

### Intelligence (63 symbols in 14 top-level types)

| Type | Source | Symbols | Not covered | Main asserting test files |
|---|---|---:|---|---|
| `AppleFoundationModelProvider` | `Intelligence/AppleFoundationModelProvider.swift` | 6 | - | IntelligenceVerificationTests |
| `ArchonMemoryProviderAdapter` | `Intelligence/LLMProvider.swift` | 3 | - | IntelligenceVerificationTests |
| `ContentChunker` | `Intelligence/ContentChunker.swift` | 6 | - | RAGVerificationTests |
| `CoreMemoryManager` | `Intelligence/CoreMemoryManager.swift` | 3 | - | ClientVerificationTests |
| `DialogueSummarizer` | `Intelligence/DialogueSummarizer.swift` | 3 | - | IntelligenceVerificationTests |
| `EmbeddingProvider` | `Intelligence/EmbeddingProvider.swift` | 4 | - | IntelligenceVerificationTests |
| `LLMProvider` | `Intelligence/LLMProvider.swift` | 1 | - | IntelligenceVerificationTests |
| `MemoryAgentTool` | `Intelligence/CoreMemoryManager.swift` | 3 | - | ClientVerificationTests |
| `MemoryExtractor` | `Intelligence/MemoryExtractor.swift` | 4 | - | IntelligenceVerificationTests |
| `MemoryFoundationProviderError` | `Intelligence/AppleFoundationModelProvider.swift` | 5 | - | CoreModelVerificationTests, IntelligenceVerificationTests |
| `MockEmbeddingProvider` | `Intelligence/MockProviders.swift` | 5 | - | IntelligenceVerificationTests, CoreModelVerificationTests |
| `MockLLMProvider` | `Intelligence/MockProviders.swift` | 4 | - | IntelligenceVerificationTests, IntegrationVerificationTests |
| `OllamaProvider` | `Intelligence/OllamaProvider.swift` | 8 | - | IntelligenceVerificationTests |
| `OpenAIProvider` | `Intelligence/OpenAIProvider.swift` | 8 | - | IntelligenceVerificationTests |

### Integrations (50 symbols in 8 top-level types)

| Type | Source | Symbols | Not covered | Main asserting test files |
|---|---|---:|---|---|
| `AddMemoryIntent` | `Integrations/AppIntents/ArchonAppIntents.swift` | 10 | `Dependency` | IntegrationVerificationTests |
| `ArchonBackgroundTaskHandler` | `Integrations/Background/ArchonBackgroundTaskHandler.swift` | 6 | `registerTask()`, `scheduleBackgroundMaintenance()` | IntegrationVerificationTests |
| `ArchonMemoryAgentTools` | `Integrations/ArchonMemoryAgentTools.swift` | 3 | - | IntegrationVerificationTests |
| `CoreMemoryBlockContributor` | `Integrations/CoreMemoryBlockContributor.swift` | 5 | - | IntegrationVerificationTests |
| `CoreSpotlightIndexer` | `Integrations/CoreSpotlight/CoreSpotlightIndexer.swift` | 7 | `deindex(ids:)`, `deindexAll()` | IntegrationVerificationTests, ClientVerificationTests |
| `MemoryBlockConsent` | `Integrations/CoreMemoryBlockContributor.swift` | 6 | - | IntegrationVerificationTests |
| `MemoryBlockContributorError` | `Integrations/CoreMemoryBlockContributor.swift` | 3 | - | CoreModelVerificationTests, IntegrationVerificationTests |
| `SearchMemoriesIntent` | `Integrations/AppIntents/ArchonAppIntents.swift` | 10 | `Dependency` | IntegrationVerificationTests |

### Sync (34 symbols in 2 top-level types)

| Type | Source | Symbols | Not covered | Main asserting test files |
|---|---|---:|---|---|
| `ArchonCloudKitError` | `Sync/CloudKitSyncEngine.swift` | 8 | - | CoreModelVerificationTests, IntegrationVerificationTests |
| `CloudKitSyncEngine` | `Sync/CloudKitSyncEngine.swift` | 26 | - | IntegrationVerificationTests |

## Commands and evidence

Mandated builds (macOS 26.6.2 host, Xcode 27.0 RC):

```bash
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonMemory
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonMemoryTests
```

Both ended with `Build complete!` after the final edits.

Test execution. The macOS test bundle is built for macOS 27 and fails to load on the macOS 26 host (`Symbol not found: _$s10AppIntents0A6IntentP23allowedExecutionTargetsAA0ceF0VvgZTq`), so neither `swift test` nor direct `.xctest` execution works for this product. The whole `ArchonMemoryTests` target was instead run on the iOS 27 simulator through a scratch package outside the repository whose manifest repeats the ArchonCore, ArchonContext, ArchonMemory and ArchonMemoryTests target definitions and symlinks to the repository sources:

```bash
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer xcodebuild test -skipMacroValidation \
  -scheme ArchonMemorySimScratch \
  -destination 'platform=iOS Simulator,id=E0224A22-F874-4B8C-83FB-EB084492C493' \
  -derivedDataPath ./.dd
```

| Run | Result |
|---|---|
| Baseline at `4b24fe25` | `Test run with 94 tests in 26 suites passed` |
| New tests against unfixed sources | `Test run with 177 tests in 31 suites failed ... with 10 issues`, then a chunker-only run that crashed with `Fatal error: Range requires lowerBound <= upperBound` |
| `CompetitiveResearchVerificationTests` with the `sourceID` fix removed | `Test run with 7 tests in 1 suite failed ... with 3 issues` |
| Final, all fixes applied | `Test run with 250 tests in 39 suites passed after 1.182 seconds`, `** TEST SUCCEEDED **` |

## Tests added

All new tests are in `Tests/ArchonMemoryTests/Verification/`. Names are the Swift Testing display names.

**`Tests/ArchonMemoryTests/Verification/ClientVerificationTests.swift`**


- Suite `ClientLifecycleVerificationTests`: Verification: ArchonClient lifecycle and memory CRUD
  - Client wires its collaborators and registers under its workspace
  - Intent registry isolates workspaces and supports replace and unregister
  - enableAutoSync without a CloudKit container fails closed
  - databasePath creates sibling memory and graph databases that survive reopen
  - add(memory:) persists scope, metadata, vector, hash and an ADD history row
  - A failing embedding dependency propagates and stores nothing
  - batchAdd keeps input order, scope and one history row per item; empty input is a no-op
  - search ranks the lexically and semantically matching memory first and is scope-isolated
  - search agentId and runId scopes filter results
  - Result limits are validated against the retrieval policy
  - A zero-result retrieval policy disables reads without failing
  - getAll without a limit works when the retrieval policy exceeds the storage page cap
  - includeDeleted retrieval policy surfaces tombstones in getAll
  - getAll paginates newest-first without overlap
  - update rewrites text, hash, vector and version and records old and new text
  - delete and forget tombstone the record, drop it from reads and log once
  - deleteAll removes only the requested scope from memories and graph and audits each item
  - deleteAll audits superseded versions that it tombstones
  - reset wipes memories, history, documents, working blocks, recall, summaries, feedback and derived indexes
  - history filters by memory and user and returns newest first
  - export is decodable JSON scoped to the user and includes tombstones
  - export keeps superseded versions of a fact so a backup preserves the chain
  - Core blocks are scoped per user and exposed through both protocol existentials
  - searchMemory renders one bullet per hit and an empty string for no hits
  - A non-local vector store degrades core blocks to empty and relies on protocol defaults
  - sync without a CloudKit engine is a no-op that leaves pending uploads untouched
  - Concurrent writers and readers on one client lose no writes

**`Tests/ArchonMemoryTests/Verification/CoreModelVerificationTests.swift`**


- Suite `CoreModelVerificationTests`: Verification: core value types
  - ArchonConfig stores every option and normalises a blank workspace
  - ArchonConfig defaults are local-first and its properties are mutable
  - Extraction and retrieval policies clamp, default and round-trip
  - MemoryItem defaults, explicit fields, hashing and Codable
  - computeHash is SHA-256 of the trimmed, lowercased text
  - MemoryFilter stores scope, metadata and temporal options
  - SearchResult exposes the item identity and optional score components
  - MemoryHistoryItem and MemoryAction carry audit fields and stable raw values
  - Message, Message.Role, MemoryTier and RecallMessage
  - ConversationSummary stores scope, counters and timestamps
  - CoreMemoryBlock update and remove mutate blocks and bump updatedAt
  - Entity, Relation and GraphTriple defaults and explicit fields
  - DocumentItem defaults, explicit fields and Codable
  - MemoryOperation and its Event raw values decode the LLM wire format
  - MemoryChangeset decodes legacy payloads without a skipped key
  - MemorySkipReason maps to typed errors and has a stable coded wire format
  - Every ArchonMemoryError case has an exact, distinct description
  - Provider, contributor and CloudKit error descriptions are exact
  - VectorIndexError descriptions and vector index value types
  - ArchonMemoryExport defaults optional collections and decodes legacy JSON

**`Tests/ArchonMemoryTests/Verification/IntegrationVerificationTests.swift`**


- Suite `IntegrationVerificationTests`: Verification: agent tools, context contributor and system integrations
  - Tool schema is valid JSON whose names and required fields match the dispatcher
  - Tool calls fail closed on bad JSON, missing identity, identity mismatch and unknown tools
  - memory_add, memory_search and memory_recall operate on the authenticated user's data only
  - Core-block, relation and ingest tools read and write through the client
  - MemoryBlockConsent and CoreMemoryBlockContributor emit only consented keys with provenance
  - App Intents resolve the workspace client, search/add through it and fail closed when none is registered
  - Spotlight and background-task contracts that do not need a host app

- Suite `CloudKitVerificationTests`: Verification: CloudKit sync engine and record mapping
  - MemoryItem survives a full CKRecord round trip and decoding applies documented defaults
  - Entity and Relation survive CKRecord round trips and reject malformed records
  - Conflict resolution is last-write-wins by version, then timestamp, with remote winning ties
  - An engine without a container identifier fails closed before touching CloudKit
  - Sync result value types expose deleted record identifiers

- Suite `CompetitiveResearchVerificationTests`: Verification: competitive research memory
  - Research value types: defaults, derived text, ordering and Codable round trips
  - Snapshot validation rejects every malformed shape with a specific reason
  - Invalid snapshots are rejected by ingestion without persisting anything
  - Insight search honors every filter dimension, including sourceID
  - Re-ingestion replaces newer data, ignores stale data, and snapshots list newest first per user
  - Feedback requires a known insight, filters by insight and user, and validates limits
  - The bundled seed is valid, deterministic and ingests without any network access

**`Tests/ArchonMemoryTests/Verification/IntelligenceVerificationTests.swift`**


- Suite `ExtractionVerificationTests`: Verification: memory extraction and summarization
  - Empty input returns an empty changeset without consulting any provider
  - ADD stores a scoped item, merges metadata, logs history and extracts 'lives in' triples
  - Graph extraction is skipped when the policy disables it or no graph store is supplied
  - Candidate memories are listed in the prompt and bounded by maxCandidates; custom prompts substitute the conversation
  - UPDATE supersedes the chain head with a new version and keeps the old one as history
  - UPDATE operations with unusable targets are skipped with a typed reason and change nothing
  - resolveSupersessionHead follows chains and rejects missing, deleted, dangling and cyclic chains
  - DELETE tombstones only when the policy allows it and ignores unusable targets
  - Provider failures propagate and leave the store untouched
  - DialogueSummarizer builds the right prompt and falls back to an extractive summary

- Suite `ProviderVerificationTests`: Verification: embedding and LLM providers
  - MockEmbeddingProvider returns in-process deterministic unit vectors of the configured dimension
  - MockLLMProvider replays its operations for extraction and decodes '{}' for other schemas
  - ArchonMemoryProviderAdapter forwards prompt, schema, results and errors to the wrapped provider
  - OpenAIProvider builds authenticated embedding requests and decodes vectors
  - OpenAIProvider surfaces HTTP, shape and empty-result failures as typed NSErrors
  - OpenAIProvider chat completions send a JSON-mode request and decode the message content
  - OpenAIProvider performs no request under ZeroCloudMode
  - OllamaProvider builds local requests, normalizes embeddings and decodes chat content
  - OllamaProvider reports HTTP and shape failures with distinct error codes
  - OllamaProvider under ZeroCloudMode only talks to explicit http loopback endpoints
  - AppleFoundationModelProvider embedding contract (NaturalLanguage availability is platform-bound)
  - AppleFoundationModelProvider rejects blank prompts and fails closed without a system model

**`Tests/ArchonMemoryTests/Verification/RAGVerificationTests.swift`**


- Suite `DocumentLoaderVerificationTests`: Verification: document loaders and input limits
  - DocumentPage and LoadedDocument store fields, default sensibly and round-trip
  - DocumentInputLimits constants and data boundary
  - DocumentInputLimits.validate(fileURL:) accepts only bounded regular local files
  - PlainTextDocumentLoader loads files strictly and data leniently
  - MarkdownDocumentLoader sections content by heading and falls back to the filename title
  - CodeDocumentLoader records declaration lines and a language MIME type
  - StructuredDataDocumentLoader normalises JSON and flattens CSV/TSV rows
  - AppleNotesExportLoader strips markup and decodes basic entities
  - PDFDocumentLoader extracts per-page text from a real PDF and rejects non-PDF bytes
  - PDFDocumentLoader rejects documents above the page limit
  - AutoDocumentLoader dispatches by lowercased extension and falls back to plain text
  - OCRDocumentProcessor enforces size and dimension limits before recognition
  - OCRDocumentProcessor recognises rendered text through the provider protocol

- Suite `ChunkerVerificationTests`: Verification: chunkers
  - DocumentChunk stores provenance and offsets and round-trips
  - RecursiveCharacterChunker returns a short document as one fully attributed chunk
  - RecursiveCharacterChunker splits prose on separators within the size bound and loses no words
  - RecursiveCharacterChunker hard-splits unbroken text instead of emitting one oversized chunk
  - RecursiveCharacterChunker splits an oversized segment that follows a short one
  - RecursiveCharacterChunker clamps nonsensical sizes instead of trapping or looping
  - LayoutAwarePDFChunker keeps page provenance and splits long pages
  - CodeSyntaxChunker keeps small files whole and splits large ones at declarations
  - ContentChunker clamps configuration and trims a short text into one chunk
  - ContentChunker packs paragraphs, carries overlap and hard-splits a long paragraph
  - ContentChunker splits a long paragraph that follows a short one
  - extractTags returns the five most frequent non-stop-words of four or more letters

- Suite `KnowledgeBaseVerificationTests`: Verification: citations and the knowledge-base index
  - Citation formats every optional component and has a composite identity
  - ProvenanceRecord and RAGContext store their fields and render a bibliography
  - RAGContextBuilder numbers sources, defaults missing scores and truncates snippets
  - DocumentFilter and RetrievalResult store their fields
  - KnowledgeBaseIndex indexes, ranks by relevance, filters and validates
  - KnowledgeBaseIndex rebuilds from persisted documents and skips tombstones
  - RAGRetriever builds cited context and a custom chunker drives indexing; embedding failures propagate

**`Tests/ArchonMemoryTests/Verification/StorageVerificationTests.swift`**


- Suite `LocalVectorStoreVerificationTests`: Verification: LocalVectorStore
  - save upserts every mutable column and keeps createdAt
  - Writes reject oversized or non-finite vectors and oversized metadata, atomically per batch
  - search validates limit, query size and query vector
  - search supports text-only, vector-only, unranked and punctuation-heavy queries
  - search honours scope, metadata, deleted and temporal filters
  - Ranking weights change the outcome: alpha 0 ignores vectors, beta 0 ignores text
  - search increments accessCount and refreshes lastAccessedAt for returned rows only
  - fetchAll validates paging and applies metadata filters before pagination
  - Sync bookkeeping: writes and deletes are pending until marked synced
  - deleteAll honours agent and run scopes
  - Documents upsert, filter by user, order by updatedAt and validate inputs
  - searchDocuments blends keyword and vector scores and validates inputs
  - Feedback persists, upserts, filters, orders newest-first and bounds limits
  - Recall log is chronological, scope-filtered and limit-validated
  - Summaries upsert by id and the newest matching scope wins
  - History rows round-trip and filter by memory and user
  - Core memory blocks upsert per key and are isolated per user scope
  - indexRecords pages past the 500-row batch in id order and skips deleted or vectorless rows
  - indexRecords stops with CancellationError when its task is cancelled
  - filteredOverfetchLimit scales by inverse selectivity and clamps
  - A file-backed store persists every table across reopen and rejects an unwritable path
  - reset clears search state so stale vectors never resurface

- Suite `GraphStoreVerificationTests`: Verification: LocalGraphStore and GraphStore defaults
  - Entities upsert, look up case-insensitively and respect user scope
  - Relations traverse, upsert weight and soft delete individually
  - Deleting an entity cascades to its edges in both directions
  - deleteAll scopes by user, agent and run without touching unrelated graph data
  - Graph sync bookkeeping tracks pending entities and relations
  - A file-backed graph store persists across reopen
  - GraphStore protocol defaults return nil or no-op for stores without id lookups

- Suite `VectorMathVerificationTests`: Verification: vector math, ranking and the in-memory index
  - cosineSimilarity is bounded, symmetric and zero for invalid input
  - batchCosineSimilarities zero-fills empty, mismatched and zero rows
  - euclideanDistance and normalize
  - HybridRankingOptions stores weights, exposes the standard preset and round-trips
  - Ranking candidates carry their inputs through to ranked output
  - InMemoryVectorIndex validates dimension, limits and vectors at every entry point
  - InMemoryVectorIndex works through the VectorIndex existential under concurrent upserts

## Bugs fixed (all in `Sources/ArchonMemory`)

| # | Location | Reproducing test | Expected | Actual before fix | Fix |
|---|---|---|---|---|---|
| 1 | `ArchonClient.export` | "export keeps superseded versions of a fact so a backup preserves the chain" | An export contains every stored version | The default `activeAt: Date()` filter dropped superseded and expired versions, so a backup lost history | Fetch with `includeDeleted: true, activeAt: nil` |
| 2 | `ArchonClient.deleteAll` | "deleteAll audits superseded versions that it tombstones" | Every tombstoned row gets a DELETE history entry | The store tombstoned superseded rows but the client only audited currently active ones | Enumerate with `activeAt: nil` |
| 3 | `ArchonClient.getAll` | "getAll without a limit works when the retrieval policy exceeds the storage page cap" | `getAll()` with no limit succeeds for any valid policy | With `maximumResults > 500` it threw `invalidSearchRequest("memory limit must be between 0 and 500")` | Implicit limit is `min(maximumResults, 500)` |
| 4 | `ArchonClient.searchCompetitiveInsights` | "Insight search honors every filter dimension, including sourceID" | `CompetitiveInsightFilter.sourceID` restricts results | The field was ignored; insights from every source were returned | Drop insights whose `sourceIDs` lack the requested id |
| 5 | `LocalVectorStore.indexRecords` | "indexRecords pages past the 500-row batch in id order and skips deleted or vectorless rows" | All live vectors are returned for index rebuild | Paging advanced by records kept rather than rows read, so one vectorless row in a full page ended the scan early or re-read rows | Track the raw row count for the offset and the stop condition |
| 6 | `RecursiveCharacterChunker` | "hard-splits unbroken text...", "splits an oversized segment that follows a short one", "clamps nonsensical sizes instead of trapping or looping" | Chunks never exceed `chunkSize`; any size arguments are safe | Unbroken text became one oversized chunk, an oversized segment after a short one was not split, and `chunkSize <= 0` or `chunkOverlap >= chunkSize` trapped (`Range requires lowerBound <= upperBound`) | Clamp `chunkSize >= 1` and `0 <= chunkOverlap < chunkSize`; hard-split when no separator applies; flush then split oversized parts |
| 7 | `ContentChunker` | "ContentChunker splits a long paragraph that follows a short one" | No chunk exceeds the maximum length | A long paragraph after a short one was emitted whole | Flush the pending chunk, then split the long paragraph |
| 8 | `OCRDocumentProcessor` | "OCRDocumentProcessor recognises rendered text through the provider protocol" | Valid static text OCR returns the rendered text on macOS 27 | Legacy accurate revision-3 `VNRecognizeTextRequest` returned zero observations with no error on macOS 27 | Try accurate OCR on macOS with fast fallback and explicit orientation; use accurate modern async OCR elsewhere |

## Edge cases proven

- Limits: 0, negative and over-cap limits on memory, document, recall, feedback and insight queries; 500-row storage page cap; 1,001-row index rebuild.
- Scope isolation by user, agent and run across memories, documents, recall, summaries, core blocks, graph and research.
- Temporal validity: half-open `[validFrom, validTo)` windows, supersession chains, `activeAt: nil`.
- Lifecycle: file-backed persistence across reopen, reset clearing caches, tombstones, history entries, sync-pending state.
- Concurrency and cancellation: concurrent actor writes, cancellation during index rebuild.
- Invalid input: malformed JSON tool arguments, identity mismatch, malformed CKRecords, every snapshot validation rule, corrupt change-token file, blank Foundation Model prompt.
- Network policy: OpenAI is blocked under `ArchonNetworkSecurity.withZeroCloud`; the bundled research seed ingests under ZeroCloud.

## External I/O that is replaced in tests

- HTTP for `OpenAIProvider` and `OllamaProvider`: a `URLProtocol` subclass (`VerificationURLProtocol`) intercepts only hosts ending in `.archon-verification.test`, records the request and replays a scripted response. The providers' own request building, status handling and decoding run unmodified.
- Embeddings and LLM output for client tests: deterministic test providers (`KeywordEmbeddingProvider`, `ScriptedLLMProvider`, `FailingEmbeddingProvider`) implement the public provider protocols. The stores, client, extractor, chunkers and retriever under test are the real implementations on in-memory or temporary-file SQLite.

## Limitations

- No macOS execution. Tests ran only on the iOS 27 simulator, so macOS-only branches (`#if os(macOS)`) were compiled but not executed.
- No code-coverage numbers; the matrix is reference-level (see above).
- `ArchonBackgroundTaskHandler.registerTask()` and `scheduleBackgroundMaintenance()` are not called: `BGTaskScheduler` raises an Objective-C exception unless a host app declares the identifier in `BGTaskSchedulerPermittedIdentifiers`. Only `taskIdentifier` and the shared instance are asserted.
- `CoreSpotlightIndexer.deindex(ids:)`, `deindexAll()` and the indexing path of `index(memories:)` need a Spotlight index owned by a host app. Only the early-return paths (empty batch, tombstones only) and `domainIdentifier` are asserted.
- `CloudKitSyncEngine` network operations need an iCloud account and container entitlement. Tested: record mapping, conflict resolution, value types, token clearing, and that every operation fails with `containerIdentifierRequired` before reaching CloudKit. Not tested: real zone setup, upload, fetch, token persistence from a server, `syncInProgress` under a real fetch.
- `AppleFoundationModelProvider`: on the simulator the Foundation Models session fails with a framework error although the model reports as available, so structured generation is asserted only for the blank-prompt rejection and for error propagation. NaturalLanguage embeddings are asserted when the asset is present.
- `SearchMemoriesIntent.Dependency` and `AddMemoryIntent.Dependency` are typealiases synthesized by the App Intents macro and have no behavior to test.
- PDF loaders are tested through input-limit and error contracts. OCR uses the real Vision framework against a static text fixture; real scanned documents and camera input remain host-integration concerns.

## Observations not changed

These are behaviors noticed during the audit that were left alone because they are design choices or need a product decision:

- `CodeSyntaxChunker` sets `sectionHeading` to the last declaration in a chunk rather than the first.
- `MockEmbeddingProvider` uses `abs(hashValue)`, which traps for `Int.min` and is not stable across processes.
- `OpenAIProvider.embed(batch:)` silently drops response entries that have no `embedding` field, so the result can be shorter than the input.
- `MemoryExtractor` drops DELETE operations with an unusable target without recording a skip reason.
