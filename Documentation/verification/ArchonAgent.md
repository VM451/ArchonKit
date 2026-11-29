# ArchonAgent verification report

Branch `devin/verification-archonagent-gap-closure-4b24fe25`, based on `devin/exhaustive-verification-4b24fe25` at commit `097ada87168cbbd905b00a071ff15ed76089f63a`.
Scope: package product `ArchonAgent` (target `ArchonAgent`) plus the `ArchonAgentMacros` implementation target.

**Status: partial.** Of 1777 inventoried public symbols (1771 `ArchonAgent` + 6 `ArchonAgentMacros`), 1768 are referenced from inside an asserting test function, 3 are referenced only from a test fixture, and 6 have no index-visible test reference. Of those 9 rows, 2 are genuinely untested (`NativeRemindersService.listReminders(completed:)`, `NativeContactsService.searchContacts(query:)`), 4 are executed by tests through `Codable`/SwiftData witnesses the index cannot see, and 3 are the macro declarations, which are applied in a fixture and whose expansion is tested directly. Exact reasons are in [Remaining rows](#remaining-rows). The Core AI code paths that need the real `CoreAI` framework are compiled but could not be executed on any local runtime; see [Limitations](#limitations).

## Integration update at `6bd132d` (2026-11-29)

This file combines the original product-branch audit and the follow-up gap-closure branch. Across the two passes ArchonAgent added 188 tests and fixed 8 product defects: 3 in the first pass, 4 in the gap-closure pass, and the integration-branch fix for `LLMAsJudgeEvaluator`. The judge now fails closed (`score = 0`, `isPass = false`) when the judge output has no parsable in-range `SCORE`, with regression tests for missing, non-numeric, above-range and below-range scores. Final macOS 27 bundle evidence is recorded in the top-level `VERIFICATION_REPORT.md`.

## Purpose

`ArchonAgent` is the agent-orchestration product of ArchonKit: a typed state graph (`Graph`, `GraphBuilder`, nodes, edges, reducers, interrupts), checkpoint persistence (in-memory, SQLite, SwiftData, Keychain-protected state), LLM providers (on-device CoreAI/Foundation Models/MLX, local servers, cloud vendors, Private Cloud Compute), tools (registry, dispatcher, authorization, effect ledger, built-in file/Apple-platform/sandbox/memory/search tools, MCP adapter), multi-agent handoffs and guardrails, observability (tracing, token/cost accounting, replay), an evaluation harness, a realtime speech/vision session, zero-cloud policy enforcement, and SwiftUI chat bindings.

`ArchonAgentMacros` is the compiler plugin behind the `#Tool`, `@ArchonGraph` and `@AgentNode` macros declared in `Sources/ArchonAgent/Exports.swift`.

## Method

1. **Inventory.** A symbol graph was extracted for the `ArchonAgent` module (`swift build --target ArchonAgent -Xswiftc -emit-symbol-graph -Xswiftc -emit-symbol-graph-dir`, minimum access level `public`) and parsed into one row per public symbol: 1771 symbols. Synthesized members and members inherited from other modules are excluded. `ArchonAgentMacros` was inventoried by source scan: 3 public macro implementation types, each with 1 public `expansion` method (6 symbols). Total inventory: **1777**.
2. **Mapping.** The test target was built for the iOS 27 simulator with `xcodebuild`, and the compiler index store was read to find every reference to each inventoried symbol USR from `Tests/ArchonAgentTests`. A reference inside a `@Test` function gives status `direct`; a reference only from a helper, fixture or stub gives `fixture`; no reference gives `none`.
3. **Limits of the mapping.** `direct` means the symbol is exercised inside a test function that makes concrete assertions. It is a reference-level mapping, not a proof that every symbol has its own dedicated assertion, and it does not measure whether each of the six behaviour categories is covered for each symbol. Protocol requirements called through a conforming type and enum cases matched only by `default:` are not seen by the index and are reported `none` even when executed.

Inventory by kind:

| Kind | Count |
|---|---|
| property | 574 |
| method | 374 |
| init | 220 |
| enum.case | 208 |
| struct | 113 |
| class | 74 |
| type.method | 67 |
| type.property | 54 |
| enum | 49 |
| protocol | 24 |
| associatedtype | 5 |
| typealias | 4 |
| macro | 3 |
| func.op | 1 |
| subscript | 1 |

## Gap closure pass

This pass started from the matrix of the first pass (1275 direct / 98 fixture / 404 none of 1777) and added 93 tests in 8 new files.

### How the matrix was re-measured

The matrix below was regenerated with the same technique as the first pass (symbol graph inventory + compiler index store), with one difference: the index store comes from the **macOS host build** (`swift build --target ArchonAgentTests`), not the iOS simulator build, because the package scheme no longer builds for the simulator without a manifest patch (see [Simulator run](#ios-27-simulator-run-iphone-17-ios-270)). Run against the unchanged base commit, this host-index mapper reports 1325 direct / 24 fixture / 422 none for the 1771 `ArchonAgent` symbols, versus 1275 / 98 / 398 in the first pass, so part of the fixture-to-direct movement is a measurement difference, not new tests. Like-for-like on this mapper:

| | Direct | Fixture only | None |
|---|---|---|---|
| Base commit, `ArchonAgent` (1771) | 1325 | 24 | 422 |
| Base commit, `ArchonAgentMacros` (6) | 0 | 0 | 6 |
| This branch, `ArchonAgent` (1771) | 1762 | 3 | 6 |
| This branch, `ArchonAgentMacros` (6) | 6 | 0 | 0 |

Protocol requirements are now called through `any Protocol` existentials inside test functions and associated types through a generic helper, which is what makes them visible to the index. No reference was added without assertions on the result of the call.

`direct` remains a reference-level claim: the symbol is used inside a test function that asserts on behaviour. It does not prove a dedicated assertion per symbol.

### Remaining rows

| Symbol | Mapper status | Actual state |
|---|---|---|
| `NativeRemindersService.listReminders(completed:)` | none | **Untested.** The method unconditionally calls `EKEventStore.requestFullAccessToReminders` and then reads the signed-in user's reminders. There is no injectable store, an unhosted test bundle cannot answer the TCC prompt, and a grant would make the test read personal data. The `RemindersServiceProtocol` seam and the tools built on it are tested through `UnavailableRemindersService` and service doubles. |
| `NativeContactsService.searchContacts(query:)` | none | **Untested**, same reason with `CNContactStore.requestAccess(for: .contacts)`. |
| `AnySendable.init(from:)`, `AnySendable.encode(to:)` | none | Executed. `JSONDecoder`/`JSONEncoder` call them through the `Codable` witness table; `GapClosureCoreTests.anySendableCodable` and `ArchonAgentCoverageTests` assert the decoded/encoded values. The index records no reference for witness calls. |
| `ToolCall.init(from:)` | none | Executed through `JSONDecoder` in `VerificationPersistencePolicyTests` (a forged `userApproved: true` is dropped; missing keys throw `DecodingError`) and `ToolDispatcherTests`. |
| `CheckpointEntity.init(backingData:)` | none | `@Model`-synthesized initializer that only SwiftData calls. It runs when `GapClosureSwiftDataTests.checkpointEntitySchema` fetches the saved row through a second `ModelContext` and asserts all 11 fields. |
| `Tool(description:)`, `ArchonGraph()`, `AgentNode(id:description:)` | fixture | The macros can only be applied at declaration sites, which are fixtures by construction (`VRMacroGraph`, asserted by `macrosAreInertAnnotations`). Their implementations are expanded and asserted in `GapClosureMacroExpansionTests`. |

### Macros

`ToolMacro`, `ArchonGraphMacro` and `AgentNodeMacro` return an empty expansion. This was investigated and **not treated as a bug**: no source file, README, reference document or example in the repository describes any code these macros should generate, nothing in the package uses them, and the declarations compile and behave identically with or without them. Implementing generation would mean inventing an unspecified feature. They are documented here as annotation-only.

The expansion is now tested. `Package.swift` gives `ArchonAgentTests` a dependency on the `ArchonAgentMacros` target (macOS only, because a macro target is a host tool and cannot be linked into an iOS test bundle) and on `SwiftSyntaxMacrosGenericTestSupport`. `GapClosureMacroExpansionTests` runs the real implementations through swift-syntax's `assertMacroExpansion` and asserts the exact expanded source for `#Tool` (with and without arguments), `@ArchonGraph` on a struct and a class, `@AgentNode` (with and without arguments), all three composed, and calls each `expansion` entry point directly. A future implementation that starts generating code fails these tests. They run on the macOS host only.

### Bugs fixed in this pass

1. **Anthropic, Gemini and Ollama reported a literal placeholder instead of the HTTP status.** The error text was `"The provider returned HTTP status (httpResponse.statusCode)."` (missing `\`). Fixed in `AnthropicProvider.swift`, `GoogleGeminiProvider.swift`, `OllamaProvider.swift`. Regression: the HTTP-error cases in `GapClosureFirstPartyProviderTests` assert `"The provider returned HTTP status 429."` etc.
2. **Anthropic, Gemini and Ollama crashed when a request carried tools.** They passed `[String: AnySendable]` tool schemas straight to `JSONSerialization`, which raises an Objective-C exception for non-JSON objects. They now convert with the existing `OpenAIProvider.jsonCompatible`. Regression: the same suite sends a tool and asserts the schema in the captured request body.
3. **`ArchonAI.model(.ollama())` posted to the server root.** The unified target takes a server base URL (default `http://localhost:11434`) and passed it unchanged as `OllamaProvider.endpoint`, which is the full chat URL, so requests went to `/` instead of `/api/chat`. Added `OllamaProvider.chatEndpoint(forServer:)`; URLs that already have a path are kept. Regression: `GapClosureOnDeviceTests.unifiedFactoryTargets`.
4. **`CoreAIModelRuntime.prepare` reported the wrong error for unresolved model identifiers on builds without Core AI.** The source documents that an unresolved identifier "fails the same way on every platform and build" (`sourceUnsupported`), and `inspect` does, but `prepare` threw `runtimeUnavailable` when `CoreAI` cannot be imported. `prepare` now rejects the identifier first. Regression: `GapClosureOS27Tests.coreAIRuntimeFailsClosed` (fails on the simulator without the fix).

`LLMAsJudgeEvaluator` fail-open: confirmed (a judge output without a parsable `SCORE` kept the initial score 1.0 and passed). The fix and its regression tests are owned by the integration branch and are present at `6bd132d`; see the integration update above. `Sources/ArchonAgent/Evaluation/EvalMetric.swift` and `VerificationEvaluationTests.swift` are unchanged on the gap-closure branch itself.

### Commands and evidence

All commands used `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer` on a macOS 26.6.2 arm64 host.

| Command | Result |
|---|---|
| `swift build --target ArchonAgent` | `Build complete!`, exit 0 |
| `swift build --target ArchonAgentTests` | `Build complete!`, exit 0 |

#### Host run (macOS 26.6.2, direct bundle execution)

```
swift build --target ArchonAgentTests -Xlinker -weak_framework -Xlinker CoreAI -Xlinker -weak_framework -Xlinker AppIntents -Xlinker -weak_framework -Xlinker FoundationModels
DYLD_FRAMEWORK_PATH=$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks DYLD_LIBRARY_PATH=$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/usr/lib \
  swiftpm-testing-helper --test-bundle-path .build/out/Products/Debug/ArchonAgentTests.xctest/Contents/MacOS/ArchonAgentTests --testing-library swift-testing --no-parallel --skip <30 tests>
```

Result: `Test run with 426 tests in 57 suites passed` — **426 passed, 0 failed**. 30 tests were excluded because they abort the process on symbols that do not exist on macOS 26; they are not counted as host passes:

- the 23 pre-existing Core AI tests listed in the historical evidence below;
- `applePCCRuntimeAvailability`, `applePCCRuntimeRejectsEmptyPrompts` (`GapClosurePlatformCatalogTests`, new; `ApplePrivateCloudComputeRuntime` references OS 27 Foundation Models symbols);
- the 5 tests of suite `GapClosureOS27Tests` (new; `CoreAIModelRuntime`, `CoreAIProvider`, `FoundationModelsRuntime`).

86 of the 93 new tests ran and passed on the host, including the 5 macro expansion tests and the Keychain-backed SQLite/SwiftData tests.

#### iOS 27 simulator run (iPhone 17, iOS 27.0)

```
xcodebuild test -scheme ArchonKit-Package -destination 'platform=iOS Simulator,id=<iPhone 17, iOS 27.0>' -only-testing:ArchonAgentTests -parallel-testing-enabled NO -skipMacroValidation -skipPackagePluginValidation
```

On the committed manifest this command **fails to build**, for reasons outside `ArchonAgent`: `llama.xcframework` has no simulator slice (`ArchonInference`), the simulator SDK has no `CoreAI` module (`coreai-models`), and `Tools/ArchonModelCLI` uses `Process`. To obtain evidence, the run used a temporary, uncommitted manifest patch that restricts the `LlamaFramework` and `CoreAILM` dependencies to macOS and removes the `ArchonModelCLI` target. No `ArchonAgent` source or test was changed for it.

Result (xcresult summary): 454 tests — **445 passed, 8 failed, 1 skipped**. All 7 simulator-only new tests (5 `GapClosureOS27Tests`, 2 PCC) passed. The 5 macro tests are macOS-only and are not in this run.

| Failed test | File | Cause |
|---|---|---|
| SQLiteCheckpointer file persistence | `CheckpointerTests.swift` (existing) | `Keychain write error: -34018` |
| SQLite crash and reopen resumes the interrupted thread to completion | `GraphDurabilityTests.swift` (existing) | no checkpoint was written, same Keychain error upstream |
| Checkpoint state protection encrypts and round-trips state | `ToolDispatcherTests.swift` (existing) | `Keychain write error: -34018` |
| SwiftDataCheckpointer persists encrypted checkpoints in step order, forks, and deletes per thread | `VerificationPersistencePolicyTests.swift` (first pass) | `Keychain write error: -34018` |
| A graph checkpointed through SwiftData resumes state across graph instances | `VerificationPersistencePolicyTests.swift` (first pass) | `Keychain write error: -34018` |
| KeychainStorage round-trips, overwrites, isolates services, and deletes secrets | `VerificationPersistencePolicyTests.swift` (first pass) | `Keychain write error: -34018` |
| SQLiteCheckpointer forks a checkpoint into a new thread, rejects unknown checkpoints, and deletes per thread | `GapClosureCoreTests.swift` (new) | `Keychain write error: -34018` |
| SwiftDataCheckpointer built from a caller-owned container stores its rows in that container | `GapClosureSwiftUITests.swift` (new) | `Keychain write error: -34018` |

`-34018` (`errSecMissingEntitlement`) is the unhosted-test-bundle Keychain limitation. All eight pass on the host. Skipped: "OnDeviceProvider generates with Apple Foundation Model when available" (skips itself when the model is unavailable).

## Limitations

- **Core AI with the real framework was not executed anywhere.** The host has `CoreAI` at build time but not at run time (macOS 26), and the iOS 27 simulator SDK has no `CoreAI` module, so on the simulator `CoreAIModelRuntime` takes its "compiled without Core AI" branch. `GapClosureOS27Tests` asserts the exact errors for both builds (`#if canImport(CoreAI)`), but the `canImport(CoreAI)` expectations (`modelNotFound`, `invalidModelAsset`, `loadFunction`, `isAvailable == true`) are compiled only. `CoreAIProvider` validation, memory gating, adapter hand-off and routing do run on the simulator. No real model asset was loaded and no inference ran. Needs a macOS 27 or iOS 27 device run.
- **Foundation Models and Private Cloud Compute**: the simulator reports the model unavailable, so only empty-prompt rejection and fail-closed `modelUnavailable`/unavailable paths are executed for `FoundationModelsRuntime` and `ApplePrivateCloudComputeRuntime`. Provider logic above the runtime seam is tested with runtime doubles.
- **MLX** (`MLXLocalProvider`, `MLXModelRuntimeAdapter`): request validation and configuration are tested; no weights are downloaded or loaded.
- **Speech** (`AppleSpeechRecognizer`, `AppleSpeechSynthesizer`): the recognizer test accepts either a started session or the exact `RealtimeError.speechUnavailable` reasons, because authorization depends on the machine. No audio is captured or played.
- **EventKit, Contacts, MapKit, Mail, Notes**: validation and fail-closed behaviour only; no TCC grant, no personal data read. Two methods are untested for this reason (see [Remaining rows](#remaining-rows)).
- **Clipboard**: real-pasteboard round trip on macOS only.
- **Keychain**: `-34018` in the unhosted simulator bundle; Keychain-backed tests are verified on the host only.
- **SwiftUI**: `AgentChatView`, `InterruptApprovalBanner` and `TimeTravelInspectorView` are constructed, their callbacks invoked, and their bodies rendered to a non-empty image with `ImageRenderer`. Pixel content and interaction (taps, focus, scrolling) are not tested.
- **Macros**: expansion tests run on macOS only.
- **HTTP providers**: all vendor adapters are tested against `URLProtocol` stubs; no live vendor endpoint was called.
- **`GCHTTPStub` state** is process-global; tests are isolated by unique host names per test rather than by reset.

## Tests added in the gap closure pass

93 tests in 8 new files under `Tests/ArchonAgentTests` (plus `GapClosureSupport.swift`, the `URLProtocol` stub). Doubles are used only at external boundaries: HTTP (`URLProtocol`), LLM back ends behind `LLMProvider`, the Apple model runtimes behind `AppleFoundationModelRuntime`/`PrivateCloudComputeRuntime`/`CoreAITextGenerationAdapter`, and speech hardware. The systems under test are the real `ArchonAgent` types.

### `GapClosureCloudProviderTests.swift` — suite "Gap closure: concrete cloud provider adapters" (`GapClosureCloudProviderTests`, 20 tests)

- `cerebrasProviderConcrete` — CerebrasProvider reports its identity and routes generate and stream to its vendor endpoint
- `sambaNovaProviderConcrete` — SambaNovaProvider reports its identity and routes generate and stream to its vendor endpoint
- `groqProviderConcrete` — GroqProvider reports its identity and routes generate and stream to its vendor endpoint
- `azureOpenAIProviderConcrete` — AzureOpenAIProvider reports its identity and routes generate and stream to its vendor endpoint
- `deepInfraProviderConcrete` — DeepInfraProvider reports its identity and routes generate and stream to its vendor endpoint
- `crusoeProviderConcrete` — CrusoeProvider reports its identity and routes generate and stream to its vendor endpoint
- `nebiusProviderConcrete` — NebiusProvider reports its identity and routes generate and stream to its vendor endpoint
- `basetenProviderConcrete` — BasetenProvider reports its identity and routes generate and stream to its vendor endpoint
- `parasailProviderConcrete` — ParasailProvider reports its identity and routes generate and stream to its vendor endpoint
- `bedrockProviderConcrete` — BedrockProvider reports its identity and routes generate and stream to its vendor endpoint
- `togetherProviderConcrete` — TogetherProvider reports its identity and routes generate and stream to its vendor endpoint
- `scalewayProviderConcrete` — ScalewayProvider reports its identity and routes generate and stream to its vendor endpoint
- `novitaProviderConcrete` — NovitaProvider reports its identity and routes generate and stream to its vendor endpoint
- `coreWeaveProviderConcrete` — CoreWeaveProvider reports its identity and routes generate and stream to its vendor endpoint
- `cloudflareProviderConcrete` — CloudflareProvider reports its identity and routes generate and stream to its vendor endpoint
- `mistralProviderConcrete` — MistralProvider reports its identity and routes generate and stream to its vendor endpoint
- `grokProviderConcrete` — GrokProvider reports its identity and routes generate and stream to its vendor endpoint
- `openRouterProviderConcrete` — OpenRouterProvider reports its identity and routes generate and stream to its vendor endpoint
- `deepInfraDefaultModel` — DeepInfraProvider.baseDefaultModel is the documented Llama default and is what a default-constructed adapter requests
- `wrappersBlockedByZeroCloud` — ZeroCloudMode blocks the Mistral, Grok and OpenRouter wrappers before any request is sent

### `GapClosureCoreTests.swift` — suite "Gap closure: core graph, evaluation, multi-agent, persistence and effect ledger" (`GapClosureCoreTests`, 12 tests)

- `evalMetricExistential` — EvalMetric existentials dispatch name and evaluate to the concrete metric and expose its State
- `benchmarkReportStatistics` — ModelPreparationBenchmarkReport derives min, median and max from unsorted samples
- `benchmarkRunnerLifecycle` — ModelPreparationBenchmarkRunner prepares and unloads the adapter once per warmup and sample, and unloads after a failure
- `agentNodeExistentials` — AgentNode existentials expose id, description and execute of SubgraphNode and ParallelNode
- `stateReducerExistential` — StateReducer existentials reduce through the concrete reducer and expose State and Update
- `guardrailExistential` — AgentGuardrail existentials expose id and check of the built-in guardrails
- `edgeTypeValues` — EdgeType values are produced by the AgentEdge initializers and drive routing
- `graphEventSequence` — Graph.stream emits a typed GraphEvent sequence from start to completion
- `anySendableCodable` — AnySendable encodes and decodes every supported JSON shape and rejects unsupported values
- `supervisorWorkers` — SupervisorAgent indexes workers by name, prompts with every role, and falls back when the model names nobody
- `sqliteForkAndDelete` — SQLiteCheckpointer forks a checkpoint into a new thread, rejects unknown checkpoints, and deletes per thread
- `effectLedgerLifecycle` — ToolEffectLedger existentials reserve, record, replay and release exactly once

### `GapClosureFirstPartyProviderTests.swift` — suite "Gap closure: OpenAI, Anthropic, Gemini, Ollama and LM Studio adapters" (`GapClosureFirstPartyProviderTests`, 9 tests)

- `openAIConcrete` — OpenAIProvider exposes endpoint and model, and generates and streams against that endpoint
- `openAIHTTPFailure` — OpenAIProvider surfaces the HTTP status of a failed request from generate and stream
- `anthropicConcrete` — AnthropicProvider sends the Messages API shape and parses text, tool_use and usage
- `anthropicFailures` — AnthropicProvider reports the real HTTP status code and rejects malformed bodies (regression: status was not interpolated)
- `geminiConcrete` — GoogleGeminiProvider targets baseURL/model:generateContent and parses text and functionCall parts
- `geminiFailures` — GoogleGeminiProvider reports the real HTTP status code and rejects malformed bodies (regression: status was not interpolated)
- `ollamaConcrete` — OllamaProvider posts a non-streaming chat request and parses content and tool calls
- `ollamaFailures` — OllamaProvider reports the real HTTP status code, rejects malformed bodies, and is loopback-only under ZeroCloudMode (regression: status was not interpolated)
- `lmStudioConcrete` — LMStudioProvider derives its chat endpoint from the base URL and streams through it

### `GapClosureMacroExpansionTests.swift` — suite "Gap closure: ArchonAgentMacros expansion" (`GapClosureMacroExpansionTests`, 5 tests)

- `toolMacroExpansion` — #Tool expands to no declarations, with and without a description
- `archonGraphMacroExpansion` — @ArchonGraph removes only the attribute and synthesizes no members
- `agentNodeMacroExpansion` — @AgentNode removes only the attribute and adds no peer declarations
- `macrosCompose` — all three macros compose on one type without changing its declarations
- `expansionEntryPointsReturnNothing` — each implementation's expansion entry point returns an empty declaration list

### `GapClosureOS27Tests.swift` — suite "Gap closure (OS 27 runtime): Core AI runtime and provider, Foundation Models runtime" (`GapClosureOS27Tests`, 5 tests)

- `coreAIRuntimeFailsClosed` — CoreAIModelRuntime fails closed for unresolved identifiers, missing assets and invalid assets
- `coreAIProviderConfiguration` — CoreAIProvider exposes its configuration and derives memory estimates from the model it was given
- `coreAIProviderUsesAdapter` — CoreAIProvider hands generation and streaming to the injected text-generation adapter after validating the request
- `coreAIRouting` — OnDeviceProvider and ArchonAI route explicit Core AI targets to a CoreAIProvider
- `foundationModelsRuntimeFailsClosed` — FoundationModelsRuntime rejects empty prompts and reports unavailability instead of fabricating output

### `GapClosureOnDeviceTests.swift` — suite "Gap closure: on-device providers, unified factory, tools, MCP, VAD and view model" (`GapClosureOnDeviceTests`, 20 tests)

- `coreAIInspectionValueTypes` — Core AI inspection value types store their fields, default loadedFunctionNames, and round-trip through Codable
- `coreAIComputeUnitAndSource` — CoreAIComputeUnit raw values and CoreAIModelSource identifiers are stable
- `coreAIProviderErrorDescriptions` — CoreAIProviderError describes every case and compares by payload
- `appleFoundationModelErrorDescriptions` — AppleFoundationModelError describes every case
- `appleFoundationProviderWithRuntime` — AppleFoundationModelProvider forwards the transcript to its runtime, streams deltas, and propagates runtime errors
- `mlxSourceAndErrors` — MLXModelSource and MLXLocalProviderError expose stable identifiers and descriptions
- `mlxProviderConfigurationAndValidation` — MLXLocalProvider derives identity and memory estimates from its source and fails closed before loading weights
- `mlxRuntimeAdapterLifecycle` — MLXModelRuntimeAdapter exposes no provider for models it never loaded and tolerates unloading them
- `onDeviceStrategyValues` — OnDeviceRuntimePreference and OnDeviceStrategy carry their defaults and compare by payload
- `onDeviceProviderRouting` — OnDeviceProvider routes to the Apple model, an explicit MLX source, or fails closed when nothing fits
- `onDeviceProviderDefaults` — The default OnDeviceProvider resolves a backend consistent with the current hardware profile
- `unifiedFactoryTargets` — ArchonAI.model maps local and first-party cloud targets to the matching concrete provider
- `structuredOutputDecoding` — generateStructuredOutput decodes plain, fenced and embedded JSON and rejects everything else
- `providerValueTypes` — GenerationOptions, ModelCapabilities, ModelResponseChunk and ProviderCostBreakdown keep the values they were given
- `builtInToolDefinitions` — Built-in tool definitions publish their wire name and required parameters
- `memoryAndSearchToolBehaviour` — Memory and search tools fail closed when unconfigured and honour injected handlers and mocks
- `ecosystemCapabilityRegistration` — Ecosystem capability groups register exactly their tools, and custom tools replace the defaults
- `mcpSchemaAndBridge` — MCPToolSchema validates arguments against its input schema and MCPServerBridge exposes its registry
- `voiceActivityEnergyAndState` — VoiceActivityDetector.rms and isInSpeech follow the energy of the ingested audio
- `agentViewModelLifecycle` — AgentViewModel tracks the running node, keeps its thread id, and cancel() stops execution and logs it

### `GapClosurePlatformCatalogTests.swift` — suite "Gap closure: Apple platform services, authorization, catalogs, routing, PCC and realtime speech" (`GapClosurePlatformCatalogTests`, 18 tests)

- `unavailableServiceFailsClosed` — UnavailableApplePlatformService fails closed with the exact service and capability for every operation
- `nativeServicesValidateBeforeAccess` — Native calendar and maps services validate requests before touching system frameworks
- `nativeClipboardRoundTrip` — NativeSystemControlService writes and reads back the system clipboard
- `builtinToolsRequireExplicitApproval` — Every built-in side-effecting tool requires explicit approval and is denied until allowlisted by name
- `gemmaVariantAndCatalog` — GemmaVariant derives defaults and sources, and the curated catalog is internally consistent
- `gemmaResolveByBudget` — GemmaModelCatalog.resolve picks a variant per memory-budget bracket and preference
- `hardwareProfile` — DeviceHardwareProfile stores inputs, derives limits and tiers, and reports a plausible current device
- `adaptiveCandidateMetadata` — AdaptiveModelCandidate stores and normalises its metadata
- `adaptiveCandidateFromDescriptor` — AdaptiveModelCandidate(descriptor:variant:) maps resolvable local runtimes and rejects the rest
- `adaptiveBuiltInAndAppending` — AdaptiveModelCatalog.builtIn exposes an MLX and a Core AI candidate per Gemma variant; appending de-duplicates by id
- `modelPolicyAndSelection` — ModelPolicy stores its fields, round-trips through Codable, and steers AgentModelRouter selections
- `pccErrors` — PrivateCloudComputeError describes every case and compares by payload
- `pccProviderWithRuntime` — PrivateCloudComputeProvider forwards the transcript to its runtime, validates input first, and propagates runtime errors
- `applePCCRuntimeRejectsEmptyPrompts` — ApplePrivateCloudComputeRuntime rejects empty prompts before contacting the system model
- `applePCCRuntimeAvailability` — ApplePrivateCloudComputeRuntime reports unavailability instead of fabricating output when PCC is not reachable
- `speechProtocolExistentials` — StreamingSpeechRecognizer and SpeechSynthesizer existentials drive a full recognise-then-speak turn
- `appleSynthesizerIdle` — AppleSpeechSynthesizer ignores blank text and is idle until asked to speak
- `appleRecognizerWithoutSession` — AppleSpeechRecognizer rejects audio before a session and refuses to start without authorised on-device speech

### `GapClosureSwiftUITests.swift` — suite "Gap closure: SwiftUI agent views" (`GapClosureSwiftUITests`, 2 tests)

- `approvalBannerAndInspector` — InterruptApprovalBanner and TimeTravelInspectorView keep their inputs, wire their callbacks, and render
- `agentChatViewRenders` — AgentChatView binds to the view model it was given and renders idle and interrupted states

### `GapClosureSwiftUITests.swift` — suite "Gap closure: SwiftData checkpointer model plumbing" (`GapClosureSwiftDataTests`, 2 tests)

- `checkpointEntitySchema` — CheckpointEntity publishes every stored field in its SwiftData schema and round-trips through a container
- `checkpointerUsesGivenContainer` — SwiftDataCheckpointer built from a caller-owned container stores its rows in that container

## Tests added in the first verification pass (PR #4)

95 tests in 8 new files under `Tests/ArchonAgentTests`. Mocks are used only for external I/O: `URLProtocol` stubs for vendor HTTP endpoints, a scripted judge LLM and echo LLM provider, and a scripted speech recognizer. The systems under test are the real `ArchonAgent` types.

### `VerificationApplePlatformServicesTests.swift` — suite "Verification: Apple platform service contracts" (`VerificationApplePlatformServicesTests`, 17 tests)

- `serviceErrorDescriptions` — ApplePlatformServiceError descriptions identify service and reason
- `unavailableServiceFailsClosed` — UnavailableApplePlatformService fails closed on every protocol requirement
- `unavailableBundle` — UnavailableApplePlatformServices bundle routes every accessor to the fail-closed service
- `mockCalendar` — MockCalendarService lists, appends, and reports the empty state
- `mockReminders` — MockRemindersService moves reminders from pending to completed exactly once
- `mockNotes` — MockNotesService searches title and body case-insensitively and overwrites by title
- `mockContactsAndMail` — MockContactsService and MockMailService match queries and report misses
- `mockFiles` — MockFilesService stores, lists, and reports UTF-8 byte sizes
- `mockMapsAndSystem` — MockMapsService and MockSystemControlService return deterministic host-independent results
- `mockBundleSeeds` — MockApplePlatformServices wires custom seed data into every service
- `mockConcurrency` — Mock services stay consistent under concurrent writers
- `nativeCalendarValidation` — NativeCalendarService rejects unordered ranges, empty titles, and non-positive slot durations before touching EventKit
- `nativeValidation` — NativeRemindersService, NativeContactsService, and NativeMapsService validate input before requesting access
- `nativeFailClosed` — Native Notes, Mail, battery, and timer capabilities fail closed instead of fabricating results
- `nativeFilesRoundTrip` — NativeFilesService reads, writes, lists, and stats real files inside its sandbox root
- `nativeFilesSandboxEscape` — NativeFilesService refuses absolute, empty, and traversal paths
- `nativeClipboardRoundTrip` — NativeSystemControlService clipboard round-trips through the real pasteboard

### `VerificationCloudProvidersTests.swift` — suite "Verification: cloud inference provider adapters" (`VerificationCloudProvidersTests`, 5 tests)

- `generateRoutesToVendorEndpoint` — Every OpenAI-compatible adapter generates through its vendor endpoint with the configured model
- `streamRoutesToVendorEndpoint` — Every OpenAI-compatible adapter streams SSE deltas through its vendor endpoint and finishes
- `vertexGenerateAndStream` — GoogleVertexProvider generates and streams over the Express route with x-goog-api-key
- `zeroCloudBlocksAllAdapters` — ZeroCloudMode blocks generate and stream on every cloud adapter before any request is sent
- `streamCancellation` — Cancelling a cloud stream consumer terminates the stream without hanging

### `VerificationCoreTests.swift` — suite "Verification: ArchonAgent core graph surface" (`VerificationCoreTests`, 18 tests)

- `agentStateDefaultInit` — AgentState.init() requirement yields the default state through a generic
- `anySendableRoundTrip` — AnySendable exposes its value and round-trips every JSON shape
- `anySendableInvalidAndCustom` — AnySendable rejects JSON null and encodes arbitrary Codable payloads
- `dictionaryStateStorage` — DictionaryState storage initializer, subscript, and Codable round trip
- `closureNodeFlavors` — ClosureNode defaults description to id and runs each initializer flavor
- `customAgentNodeProtocol` — Custom AgentNode conformance is driven through the protocol and NodeResult.mutate
- `agentEdgeResolution` — AgentEdge initializers record type and resolve targets
- `conditionalEdgeWithContext` — GraphBuilder conditional edge with context routes on execution metadata
- `executionContextLifecycle` — ExecutionContext stores fields, advances steps, and copies metadata immutably
- `executionContextEmit` — ExecutionContext.emit forwards node id and step to the emitter and is a no-op without one
- `stateReducerProtocol` — StateReducer protocol dispatches custom and built-in reducers generically
- `nodeDispatcherResults` — NodeDispatcher applies every NodeResult kind and ignores unregistered dictionary keys
- `graphDesignatedInit` — Graph designated initializer exposes configuration and executes with a custom dispatcher
- `graphStreamEdgeAndCheckpointEvents` — Graph stream reports edge evaluation and checkpoint events in order
- `resumeStreamPinned` — resumeStream pinned to a checkpoint id resumes when fresh and fails closed when stale
- `interruptValues` — GraphInterrupt factories, Codable round trip, and ResumePayload defaults
- `interruptManagerConcurrency` — InterruptManager isolates threads and survives concurrent registration
- `graphErrorDescriptions` — GraphError descriptions name the failing node, limit, and reason

### `VerificationEvaluationTests.swift` — suite "Verification: evaluation harness, metrics, and A/B experiments" (`VerificationEvaluationTests`, 13 tests)

- `evalScore` — EvalScore clamps to 0...1 and factories set pass/fail
- `scenarioAndDataset` — EvalScenario stores every field and EvalDataset filters by tag
- `containsEvaluator` — ContainsEvaluator scores the matched fraction case-insensitively
- `toolCallSequenceEvaluator` — ToolCallSequenceEvaluator fails on prohibited tools first and scores missing expected tools
- `latencyAndCostEvaluators` — LatencyEvaluator and CostBudgetEvaluator treat the threshold as inclusive
- `toolOrderAndTokenBudget` — ToolOrderEvaluator requires an ordered subsequence and TokenBudgetEvaluator clamps negative budgets
- `llmAsJudge` — LLMAsJudgeEvaluator parses SCORE, applies the 0.7 pass bar, and sends rubric plus state to the judge
- `runnerAndReport` — AgentEvalRunner runs a real graph over a dataset and EvalReport aggregates results
- `runnerFailurePaths` — AgentEvalRunner records graph failures and metric errors as failing scores instead of throwing
- `runOptions` — EvalRunOptions: timeout produces a ScenarioTimeout failure, failFast stops early, seed ordering is deterministic
- `runCancellation` — A cancelled evaluation run throws CancellationError before starting the next scenario
- `abExperiment` — AgentABExperiment compares two real graphs and picks the higher-scoring variant
- `abComparisonMath` — ABExperimentComparison computes deltas, tie-breaks on latency, and tolerates unequal or empty reports

### `VerificationObservabilityTests.swift` — suite "Verification: observability, token accounting, and replay" (`VerificationObservabilityTests`, 11 tests)

- `spanEnumsRawValues` — SpanKind and SpanStatus raw values are stable wire identifiers
- `traceSpanComplete` — TraceSpan stores every field and complete() stamps end time, duration, and only the provided optionals
- `runTraceFinalizeAndRender` — RunTrace.finalize aggregates span tokens and cost and renders DAG, Mermaid, and JSON
- `executionTracerLifecycle` — ExecutionTracer lifecycle: active lookup, span attribution, completion, and reset
- `executionTracerConcurrency` — ExecutionTracer keeps every span when many tasks record concurrently
- `modelPricingCost` — ModelPricing computes cost from per-million rates with cached-token discount and clamping
- `modelPricingResolve` — ModelPricing.resolve maps model families to the built-in price tiers
- `costCalculator` — CostCalculator prices usage with the resolved tier
- `ledgerAttribution` — ProviderCostBreakdown accumulates calls and TokenLedger attributes usage per provider, node, and tool
- `stepInspectorDiff` — StepInspector reports added, removed, and changed keys in sorted order
- `replayEngine` — ReplayEngine orders history, reconstructs historical state, diffs steps, and forks

### `VerificationPersistencePolicyTests.swift` — suite "Verification: checkpoints, messages, zero-cloud, handoffs, and guardrails" (`VerificationPersistencePolicyTests`, 14 tests)

- `checkpointRecord` — CheckpointRecord encodes typed state, preserves raw state data, and reports undecodable state
- `inMemoryCheckpointerContract` — StateCheckpointer contract on InMemoryCheckpointer: latest typed checkpoint, history, fork, delete
- `swiftDataCheckpointer` — SwiftDataCheckpointer persists encrypted checkpoints in step order, forks, and deletes per thread
- `swiftDataGraphIntegration` — A graph checkpointed through SwiftData resumes state across graph instances
- `checkpointEntity` — CheckpointEntity stores every field it is initialised with
- `keychainStorage` — KeychainStorage round-trips, overwrites, isolates services, and deletes secrets
- `zeroCloudLoopback` — ZeroCloudMode permits only loopback HTTP model servers while enabled and everything while disabled
- `piiSanitizerPrompt` — PIISanitizer redacts prompt content while preserving message identity and metadata
- `chatMessages` — ChatMessage factories assign role and provenance; ToolCall approval never survives decoding
- `handoffPolicy` — Handoff policy fails closed on unknown, disallowed, reason-less, and too-deep handoffs
- `handoffNodeAndAgentAsTool` — HandoffNode and AgentAsToolNode run child graphs as nodes and as bounded tools
- `guardrailChain` — GuardrailChain evaluates in registration order and the first denial wins
- `builtinGuardrails` — Built-in guardrails enforce length, tool allowlist, and prohibited patterns with bounded inputs
- `guardrailNode` — GuardrailNode blocks before the child on bad input and after it on bad output

### `VerificationRealtimeSandboxMacroTests.swift` — suite "Verification: realtime value types, sandbox tools, and macro declarations" (`VerificationRealtimeSandboxMacroTests`, 6 tests)

- `realtimeErrorsAndEnums` — RealtimeError descriptions and realtime enums expose stable identifiers
- `realtimeFrame` — RealtimeFrame validates size and MIME bounds and converts to a message attachment
- `turnPolicyBoundaries` — RealtimeTurnPolicy accepts each boundary value and rejects the value just outside it
- `sessionLifecycle` — RealtimeSession lifecycle: rejects input before start, double start, invalid policy; restarts after stop
- `sandboxTools` — Sandbox tools fail closed without a configured backend and forward arguments to handlers
- `macrosAreInertAnnotations` — @ArchonGraph, @AgentNode, and #Tool are accepted and leave annotated declarations unchanged

### `VerificationToolsTests.swift` — suite "Verification: tool definitions, authorization, and effect ledger" (`VerificationToolsTests`, 11 tests)

- `effectLedgerLifecycle` — InMemoryToolEffectLedger reserves once, replays recorded receipts, and releases failed calls
- `effectLedgerConcurrency` — Concurrent reservations of one call id grant exactly one execution
- `dispatcherLedgerReplay` — ToolDispatcher with an effect ledger executes a side effect once and replays duplicates
- `authorizationPolicy` — Authorization policy is fail-closed: read-only allowed, side-effecting needs allowlist, allowAll opens everything
- `builtinToolAuthorizationAndDefinitions` — Every built-in side-effecting tool requires explicit approval and exposes its stable definition name
- `toolDefinitionValidation` — ToolDefinition validates arguments against its schema and reports precise validation errors
- `closureToolAndDispatcherErrors` — ClosureTool forwards raw arguments and dispatcher surfaces validation, unknown-tool, and handler failures safely
- `untrustedContextApproval` — Untrusted conversation content gates side-effecting tools until the host approves the call
- `fileSystemTool` — FileSystemTool lists the sandbox root, reports UTF-8 byte counts, and rejects escapes
- `webSearchTool` — WebSearchTool fails closed without a provider, uses handlers, and never fabricates mock hits
- `deviceInfoTool` — DeviceInfoTool reports the host's real OS, memory, and processor count

## Bugs fixed in the first verification pass

### 1. Sandbox root path rejected as an escape

- **Source:** `Sources/ArchonAgent/Security/SandboxPathResolver.swift`
- **Reproducing tests:** `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationToolsTests.fileSystemTool`
- **Expected:** listing `"."` (the sandbox root) through `NativeFilesService.listDirectory` or `FileSystemTool` returns the root's entries.
- **Actual:** `GraphError.toolExecutionFailed(toolName: "fileSystem", errorDescription: "Path escapes the configured sandbox root.")`, because the resolver required the candidate's parent to be inside the root as well.
- **Fix:** the resolved root itself is exempt from the parent-containment check. Traversal, absolute and empty paths are still rejected (asserted by `nativeFilesSandboxEscape`).

### 2. File sizes reported in characters, labelled as bytes

- **Source:** `Sources/ArchonAgent/Tools/Builtin/ApplePlatform/ApplePlatformAccessProvider.swift` (`MockFilesService.writeFile`, `MockFilesService.fileMetadata`, `NativeFilesService.writeFile`), `Sources/ArchonAgent/Tools/Builtin/FileSystemTool.swift`
- **Reproducing tests:** `VerificationApplePlatformServicesTests.mockFiles`, `nativeFilesRoundTrip`, `VerificationToolsTests.fileSystemTool`
- **Expected:** writing `"héllo"` reports 6 bytes.
- **Actual:** reported 5 "bytes" (`String.count`).
- **Fix:** use `content.utf8.count`.

### 3. `required` schema fields ignored when the schema has no `properties`

- **Source:** `Sources/ArchonAgent/Tools/ToolDefinition.swift` (`ToolSchemaValidator`)
- **Reproducing test:** `VerificationToolsTests.closureToolAndDispatcherErrors`
- **Expected:** a tool with schema `{"type":"object","required":["v"]}` called with `{}` is refused with `Execution Error in 'echo': Tool arguments are invalid: echo is missing required field v.`
- **Actual:** validation passed and the tool executed with `{}`.
- **Fix:** the `required` check was moved out of the `properties` branch so it applies to any object value.

## Edge cases proven

- Graph: recursion-depth default, branch edges with missing mapping and default target, resume from pinned and stale checkpoints, concurrent `InterruptManager` registration with thread isolation.
- `AnySendable`: primitive, container and custom-Codable round trips; JSON `null` rejected.
- Sandbox paths: root, absolute, empty, `..` and `a/../..` traversal; no file created outside the root.
- Tool schema validation: missing required fields with and without `properties`, invalid JSON, invalid schema.
- Tool effect ledger: 1 execution among concurrent reservations of one call ID, replay of recorded output, call-ID collision, record without reservation.
- Tool authorization: every built-in side-effecting tool requires explicit approval; `userApproved` is neither encoded nor accepted from JSON; untrusted content forces approval.
- Cloud providers: zero-cloud mode refuses before any request leaves; loopback accepted only over HTTP for `localhost`, `127.0.0.1`, `::1`; host-prefix tricks rejected; stream cancellation.
- Checkpoints: encrypted at rest in SwiftData (`ACSP1` prefix, no plaintext field names), step ordering, fork, per-thread delete.
- Evaluation: timeout, cancellation, deterministic seeded ordering, metric errors recorded as failures.
- Observability: duplicate and missing span/run endings, 100 concurrent spans.
- Realtime: every `RealtimeTurnPolicy` bound at and just outside its limit, `RealtimeFrame` at exactly 8 MB and 1 byte over, empty and wrong-MIME frames, input before start, double start, restart after stop.
- Sandbox tools: fail closed with no backend, `maxTokens` at 0, 64000, 64001 and -1.
- Handoffs and guardrails: unknown target, allowlist, required reason, chain depth, first-denial ordering, pattern count and length bounds.

## Evidence from the first verification pass (historical)

All commands were run with `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer` on a macOS 26.6.2 host. The package targets macOS/iOS/visionOS 27.

#### Required builds

| Command | Result |
|---|---|
| `swift build --target ArchonAgent` | `Build complete!`, exit 0 |
| `swift build --target ArchonAgentTests` | `Build complete!`, exit 0 |

#### Host run (macOS 26.6.2, direct bundle execution)

`swift test` cannot load the bundle on this host because `CoreAI.framework`, and macOS 27 symbols in `AppIntents` and `FoundationModels`, do not exist on macOS 26. The bundle was therefore built with the affected frameworks weak-linked through command-line linker flags only (no manifest change) and executed with the toolchain's `swiftpm-testing-helper`:

```
swift build --target ArchonAgentTests --enable-code-coverage -Xlinker -weak_framework -Xlinker CoreAI [further -weak_framework flags]
swiftpm-testing-helper --test-bundle-path .build/out/Products/Debug/ArchonAgentTests.xctest/Contents/MacOS/ArchonAgentTests --testing-library swift-testing --no-parallel --skip <23 CoreAI tests>
```

Result: `Test run with 341 tests in 49 suites passed` — **341 passed, 0 failed**. 23 pre-existing tests were excluded because they abort the process on a missing CoreAI symbol; they are not counted as passes on the host:


`selectsCoreAICandidateWhenRequested`, `coreAIInitialization`, `modelSourceVariants`, `coreAIGeneration`, `coreAIStreaming`, `coreAIToolDispatch`, `emptyPromptValidation`, `onDeviceRoutesToCoreAI`, `onDeviceExplicitCoreAISource`, `staticFactoryMethods`, `explicitTextGenerationAdapter`, `missingTextGenerationAdapter`, `unsupportedModelIdentifier`, `rejectsUncataloguedCoreAIAssetBeforePreparation`, `whitespacePromptFailsClosed`, `invalidOptionsFailClosed`, `contextWindowExceeded`, `streamRejectsToolsWithoutAdapter`, `streamValidatesBeforeAdapter`, `rejectsNonCoreAIArtifact`, `acceptsCoreAIBundleArtifact`, `routesToCoreAIWhenExplicitlyPreferred`, `resolvesCoreAI`.

All 95 added tests pass on the host, including the SwiftData and Keychain tests (the host Keychain is usable).

#### iOS 27 simulator run (iPhone 17 simulator)

```
xcodebuild test -scheme ArchonKit-Package -destination 'platform=iOS Simulator,id=<iPhone 17, iOS 27>' -only-testing:ArchonAgentTests -parallel-testing-enabled NO -skipMacroValidation -skipPackagePluginValidation
```

Result: `Test run with 367 tests in 49 suites failed ... with 8 issues` — **360 passed, 6 failed, 1 skipped**. The 23 CoreAI tests excluded on the host ran and passed here.

| Failed test | File | Cause |
|---|---|---|
| SQLiteCheckpointer file persistence | `CheckpointerTests.swift` (existing) | `Keychain write error: -34018` |
| SQLite crash and reopen resumes the interrupted thread to completion | `GraphDurabilityTests.swift` (existing) | No checkpoint was stored; this test failed identically in the baseline run before any change, alongside the two Keychain failures, and passes on the host where the Keychain works |
| Checkpoint state protection encrypts and round-trips state | `ToolDispatcherTests.swift` (existing) | `Keychain write error: -34018` |
| SwiftDataCheckpointer persists encrypted checkpoints in step order, forks, and deletes per thread | `VerificationPersistencePolicyTests.swift` (new) | `Keychain write error: -34018` |
| A graph checkpointed through SwiftData resumes state across graph instances | `VerificationPersistencePolicyTests.swift` (new) | `Keychain write error: -34018` |
| KeychainStorage round-trips, overwrites, isolates services, and deletes secrets | `VerificationPersistencePolicyTests.swift` (new) | `Keychain write error: -34018` |

`-34018` (`errSecMissingEntitlement`) is the unhosted-test-bundle Keychain limitation. All six tests pass on the host. Skipped: "OnDeviceProvider generates with Apple Foundation Model when available" (existing test, skips itself when the model is unavailable).

Baseline before any change: host 246 passed / 0 failed / 23 excluded; simulator 273 tests, 270 passed, 3 failed (the three existing tests above).

## Coverage matrix by source file

| Source file | Symbols | Direct | Fixture only | None |
|---|---|---|---|---|
| `Core/AgentEdge.swift` | 12 | 12 | 0 | 0 |
| `Core/AgentNode.swift` | 21 | 21 | 0 | 0 |
| `Core/AgentState.swift` | 15 | 13 | 0 | 2 |
| `Core/ExecutionContext.swift` | 11 | 11 | 0 | 0 |
| `Core/Graph.swift` | 20 | 20 | 0 | 0 |
| `Core/GraphBuilder.swift` | 14 | 14 | 0 | 0 |
| `Core/NodeDispatcher.swift` | 18 | 18 | 0 | 0 |
| `Core/StateReducer.swift` | 23 | 23 | 0 | 0 |
| `Evaluation/ABTestingHarness.swift` | 20 | 20 | 0 | 0 |
| `Evaluation/AgentEvalHarness.swift` | 27 | 27 | 0 | 0 |
| `Evaluation/EvalBudgetMetrics.swift` | 21 | 21 | 0 | 0 |
| `Evaluation/EvalMetric.swift` | 33 | 33 | 0 | 0 |
| `Evaluation/EvalScenario.swift` | 19 | 19 | 0 | 0 |
| `Evaluation/ModelPreparationBenchmark.swift` | 25 | 25 | 0 | 0 |
| `Exports.swift` | 3 | 0 | 3 | 0 |
| `Guardrails/AgentGuardrails.swift` | 36 | 36 | 0 | 0 |
| `Interrupts/GraphInterrupt.swift` | 18 | 18 | 0 | 0 |
| `Models/ModelRouting.swift` | 19 | 19 | 0 | 0 |
| `MultiAgent/Handoff.swift` | 34 | 34 | 0 | 0 |
| `MultiAgent/SubgraphNode.swift` | 10 | 10 | 0 | 0 |
| `MultiAgent/SupervisorAgent.swift` | 15 | 15 | 0 | 0 |
| `Observability/ExecutionTracer.swift` | 58 | 58 | 0 | 0 |
| `Observability/TokenAccounting.swift` | 37 | 37 | 0 | 0 |
| `Observability/TraceDebugger.swift` | 17 | 17 | 0 | 0 |
| `Persistence/CheckpointRecord.swift` | 26 | 26 | 0 | 0 |
| `Persistence/InMemoryCheckpointer.swift` | 7 | 7 | 0 | 0 |
| `Persistence/SQLiteCheckpointer.swift` | 7 | 7 | 0 | 0 |
| `Persistence/StateCheckpointer.swift` | 6 | 6 | 0 | 0 |
| `Persistence/SwiftDataCheckpointer.swift` | 26 | 25 | 0 | 1 |
| `Persistence/TimeTravelEngine.swift` | 5 | 5 | 0 | 0 |
| `Providers/AdaptiveModelCatalog.swift` | 34 | 34 | 0 | 0 |
| `Providers/AnthropicProvider.swift` | 8 | 8 | 0 | 0 |
| `Providers/AppleFoundationModelProvider.swift` | 25 | 25 | 0 | 0 |
| `Providers/ChatMessage.swift` | 47 | 46 | 0 | 1 |
| `Providers/CloudInferenceProviders.swift` | 114 | 114 | 0 | 0 |
| `Providers/CoreAIModelRuntime.swift` | 30 | 30 | 0 | 0 |
| `Providers/CoreAIProvider.swift` | 45 | 45 | 0 | 0 |
| `Providers/DeviceHardwareProfile.swift` | 35 | 35 | 0 | 0 |
| `Providers/FoundationModelsBridge.swift` | 4 | 4 | 0 | 0 |
| `Providers/FoundationModelsRuntime.swift` | 5 | 5 | 0 | 0 |
| `Providers/GemmaModelCatalog.swift` | 31 | 31 | 0 | 0 |
| `Providers/GoogleGeminiProvider.swift` | 8 | 8 | 0 | 0 |
| `Providers/LLMProvider.swift` | 49 | 49 | 0 | 0 |
| `Providers/LMStudioProvider.swift` | 9 | 9 | 0 | 0 |
| `Providers/MLXLocalProvider.swift` | 32 | 32 | 0 | 0 |
| `Providers/OllamaProvider.swift` | 26 | 26 | 0 | 0 |
| `Providers/OnDeviceProvider.swift` | 37 | 37 | 0 | 0 |
| `Providers/OpenAIProvider.swift` | 8 | 8 | 0 | 0 |
| `Providers/PrivateCloudComputeProvider.swift` | 30 | 30 | 0 | 0 |
| `Providers/UnifiedAIProvider.swift` | 63 | 63 | 0 | 0 |
| `Realtime/RealtimeMedia.swift` | 24 | 24 | 0 | 0 |
| `Realtime/RealtimeSession.swift` | 28 | 28 | 0 | 0 |
| `Realtime/RealtimeSpeech.swift` | 28 | 28 | 0 | 0 |
| `Realtime/RealtimeTurnPolicy.swift` | 11 | 11 | 0 | 0 |
| `Realtime/VoiceActivityDetector.swift` | 8 | 8 | 0 | 0 |
| `Security/ZeroCloudMode.swift` | 15 | 15 | 0 | 0 |
| `SwiftUI/AgentChatView.swift` | 15 | 15 | 0 | 0 |
| `SwiftUI/AgentViewModel.swift` | 14 | 14 | 0 | 0 |
| `Tools/ArchonEcosystemCapabilities.swift` | 5 | 5 | 0 | 0 |
| `Tools/Builtin/ApplePlatform/ApplePlatformAccessProvider.swift` | 178 | 176 | 0 | 2 |
| `Tools/Builtin/ApplePlatform/ApplePlatformTools.swift` | 36 | 36 | 0 | 0 |
| `Tools/Builtin/CalculatorTool.swift` | 4 | 4 | 0 | 0 |
| `Tools/Builtin/FileSystemTool.swift` | 15 | 15 | 0 | 0 |
| `Tools/Builtin/MemoryTools.swift` | 16 | 16 | 0 | 0 |
| `Tools/Builtin/SandboxTools.swift` | 17 | 17 | 0 | 0 |
| `Tools/Builtin/SearchTools.swift` | 13 | 13 | 0 | 0 |
| `Tools/MCP/MCPToolAdapter.swift` | 19 | 19 | 0 | 0 |
| `Tools/ToolAuthorization.swift` | 24 | 24 | 0 | 0 |
| `Tools/ToolDefinition.swift` | 22 | 22 | 0 | 0 |
| `Tools/ToolDispatcher.swift` | 13 | 13 | 0 | 0 |
| `Tools/ToolEffectLedger.swift` | 23 | 23 | 0 | 0 |
| `Sources/ArchonAgentMacros` | 6 | 6 | 0 | 0 |
| **Total** | **1777** | **1768** | **3** | **6** |

## Coverage matrix by symbol

Tests are listed as `Suite.function`; at most 3 are shown per symbol (gap-closure tests first), with the count of further referencing tests.

### `Core/AgentEdge.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `EdgeType` | enum | direct | `GapClosureCoreTests.edgeTypeValues` |
| `EdgeType.direct(target:)` | enum.case | direct | `GapClosureCoreTests.edgeTypeValues`, `VerificationCoreTests.agentEdgeResolution` |
| `EdgeType.conditional` | enum.case | direct | `VerificationCoreTests.agentEdgeResolution` |
| `EdgeType.branch(mapping:defaultTarget:)` | enum.case | direct | `GapClosureCoreTests.edgeTypeValues`, `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge` | struct | direct | `GapClosureCoreTests.edgeTypeValues`, `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentABExperimentComparison` (+6 more) |
| `AgentEdge.from` | property | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.type` | property | direct | `GapClosureCoreTests.edgeTypeValues`, `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.init(from:to:)` | init | direct | `GapClosureCoreTests.edgeTypeValues`, `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentABExperimentComparison` (+6 more) |
| `AgentEdge.init(from:condition:)` | init | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.init(from:conditionWithContext:)` | init | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.init(from:path:mapping:defaultTarget:)` | init | direct | `GapClosureCoreTests.edgeTypeValues`, `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.resolveNext(state:context:)` | method | direct | `VerificationCoreTests.agentEdgeResolution` |

### `Core/AgentNode.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `StartNode` | enum | direct | `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `VerificationCoreTests.executionContextLifecycle` |
| `StartNode.id` | type.property | direct | `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `VerificationCoreTests.executionContextLifecycle` |
| `EndNode` | enum | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureCoreTests.graphEventSequence`, `GapClosureOnDeviceTests.agentViewModelLifecycle` (+44 more) |
| `EndNode.id` | type.property | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureCoreTests.graphEventSequence`, `GapClosureOnDeviceTests.agentViewModelLifecycle` (+44 more) |
| `NodeResult` | enum | direct | `AgentViewModelTests.testAgentViewModelLifecycle`, `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke` (+5 more) |
| `NodeResult.state(_:)` | enum.case | direct | `GapClosureCoreTests.agentNodeExistentials`, `AgentViewModelTests.testAgentViewModelLifecycle`, `GuardrailTests.guardrailNode` (+4 more) |
| `NodeResult.mutate(_:)` | enum.case | direct | `VerificationCoreTests.customAgentNodeProtocol`, `VerificationPersistencePolicyTests.guardrailNode` |
| `NodeResult.dictionary(_:)` | enum.case | direct | `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `CoreGraphTests.testReducerRegistrationIsSynchronous`, `VerificationCoreTests.closureNodeFlavors` (+2 more) |
| `NodeResult.unchanged` | enum.case | direct | `ArchonAgentCoverageTests.unchangedNodeResult`, `HandoffTests.cancellation`, `HumanInTheLoopTests.testResumeStreamPreservesResponseChunks` (+4 more) |
| `AgentNode` | protocol | direct | `GapClosureCoreTests.agentNodeExistentials`, `VerificationCoreTests.graphDesignatedInit` |
| `AgentNode.State` | associatedtype | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `AgentNode.id` | property | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `AgentNode.description` | property | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `AgentNode.execute(state:context:)` | method | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `ClosureNode` | struct | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation` (+5 more) |
| `ClosureNode.id` | property | direct | `VerificationCoreTests.closureNodeFlavors` |
| `ClosureNode.description` | property | direct | `VerificationCoreTests.closureNodeFlavors` |
| `ClosureNode.init(id:description:action:)` | init | direct | `HandoffTests.cancellation`, `VerificationCoreTests.closureNodeFlavors`, `VerificationCoreTests.graphDesignatedInit` (+1 more) |
| `ClosureNode.init(id:description:simpleAction:)` | init | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation` (+1 more) |
| `ClosureNode.init(id:description:mutationAction:)` | init | direct | `VerificationCoreTests.closureNodeFlavors` |
| `ClosureNode.execute(state:context:)` | method | direct | `VerificationCoreTests.closureNodeFlavors` |

### `Core/AgentState.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentState` | protocol | direct | `ObservabilityTests.stepInspectorDiff`, `VerificationCoreTests.agentStateDefaultInit` |
| `AgentState.init()` | init | direct | `VerificationCoreTests.agentStateDefaultInit` |
| `AnySendable` | struct | direct | `GapClosureCoreTests.anySendableCodable`, `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `ArchonAgentCoverageTests.anySendableEdgeCases` (+13 more) |
| `AnySendable.value` | property | direct | `GapClosureCoreTests.anySendableCodable`, `VerificationCoreTests.anySendableRoundTrip` |
| `AnySendable.init(_:)` | init | direct | `GapClosureCoreTests.anySendableCodable`, `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `ArchonAgentCoverageTests.anySendableEdgeCases` (+13 more) |
| `AnySendable.init(from:)` | init | none | — (not visible to the index: invoked by `JSONDecoder` through the `Decodable` witness in `GapClosureCoreTests.anySendableCodable` and `ArchonAgentCoverageTests`) |
| `AnySendable.encode(to:)` | method | none | — (not visible to the index: invoked by `JSONEncoder` through the `Encodable` witness in `GapClosureCoreTests.anySendableCodable`) |
| `AnySendable.==(_:_:)` | func.op | direct | `GapClosureCoreTests.anySendableCodable`, `ArchonAgentCoverageTests.anySendableRoundTrip`, `ToolDispatcherTests.nestedAnySendableRoundTrip` (+1 more) |
| `EmptyState` | struct | direct | `ArchonAgentCoverageTests.emptyStateCodable`, `VerificationCoreTests.agentStateDefaultInit` |
| `EmptyState.init()` | init | direct | `ArchonAgentCoverageTests.emptyStateCodable`, `VerificationCoreTests.agentStateDefaultInit` |
| `DictionaryState` | struct | direct | `ArchonAgentCoverageTests.dictionaryStateSubscript`, `VerificationCoreTests.agentStateDefaultInit`, `VerificationCoreTests.dictionaryStateStorage` |
| `DictionaryState.storage` | property | direct | `VerificationCoreTests.agentStateDefaultInit`, `VerificationCoreTests.dictionaryStateStorage` |
| `DictionaryState.init()` | init | direct | `ArchonAgentCoverageTests.dictionaryStateSubscript` |
| `DictionaryState.init(storage:)` | init | direct | `VerificationCoreTests.dictionaryStateStorage` |
| `DictionaryState.subscript(_:)` | subscript | direct | `ArchonAgentCoverageTests.dictionaryStateSubscript`, `VerificationCoreTests.dictionaryStateStorage` |

### `Core/ExecutionContext.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ExecutionContext` | struct | direct | `GapClosureCoreTests.agentNodeExistentials`, `AgentViewModelTests.testAgentViewModelLifecycle`, `ArchonAgentCoverageTests.dictionaryResultWithReducer` (+15 more) |
| `ExecutionContext.threadId` | property | direct | `GapClosureCoreTests.agentNodeExistentials`, `VerificationCoreTests.closureNodeFlavors`, `VerificationCoreTests.executionContextLifecycle` (+1 more) |
| `ExecutionContext.runId` | property | direct | `VerificationCoreTests.executionContextLifecycle`, `VerificationPersistencePolicyTests.guardrailNode` |
| `ExecutionContext.currentNodeId` | property | direct | `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.stepIndex` | property | direct | `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.timestamp` | property | direct | `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.metadata` | property | direct | `VerificationCoreTests.agentEdgeResolution`, `VerificationCoreTests.conditionalEdgeWithContext`, `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.init(threadId:runId:currentNodeId:stepIndex:timestamp:metadata:responseChunkEmitter:)` | init | direct | `GapClosureCoreTests.agentNodeExistentials`, `GuardrailTests.guardrailNode`, `VerificationCoreTests.agentEdgeResolution` (+7 more) |
| `ExecutionContext.emit(_:)` | method | direct | `AgentViewModelTests.testAgentViewModelLifecycle`, `HumanInTheLoopTests.testResumeStreamPreservesResponseChunks`, `StreamingTests.testGraphStreamResponseChunks` (+1 more) |
| `ExecutionContext.advancing(to:)` | method | direct | `VerificationCoreTests.executionContextEmit`, `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.setting(key:value:)` | method | direct | `VerificationCoreTests.executionContextLifecycle` |

### `Core/Graph.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphEvent` | enum | direct | `GapClosureCoreTests.graphEventSequence` |
| `GraphEvent.started(threadId:runId:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `ArchonAgentCoverageTests.streamLifecycleEvents` |
| `GraphEvent.nodeStarted(nodeId:state:step:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `StreamingTests.testGraphStreamLifecycle` |
| `GraphEvent.nodeCompleted(nodeId:state:duration:step:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints` |
| `GraphEvent.modelResponseChunk(nodeId:chunk:step:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `HumanInTheLoopTests.testResumeStreamPreservesResponseChunks`, `StreamingTests.testGraphStreamResponseChunks` |
| `GraphEvent.edgeEvaluated(from:to:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `VerificationCoreTests.graphStreamEdgeAndCheckpointEvents` |
| `GraphEvent.interrupted(interrupt:state:nodeId:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent` |
| `GraphEvent.checkpointSaved(checkpointId:nodeId:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `VerificationCoreTests.graphStreamEdgeAndCheckpointEvents` |
| `GraphEvent.completed(finalState:totalSteps:)` | enum.case | direct | `GapClosureCoreTests.graphEventSequence`, `ArchonAgentCoverageTests.streamLifecycleEvents`, `StreamingTests.testGraphStreamLifecycle` (+2 more) |
| `Graph` | class | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `VerificationCoreTests.graphDesignatedInit` |
| `Graph.entryPoint` | property | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.maxRecursionDepth` | property | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.checkpointer` | property | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.init(entryPoint:nodes:edges:maxRecursionDepth:checkpointer:dispatcher:)` | init | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.invoke(initialState:threadId:metadata:)` | method | direct | `GapClosureCoreTests.supervisorWorkers`, `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.checkpointerIntegration` (+34 more) |
| `Graph.stream(initialState:threadId:metadata:)` | method | direct | `GapClosureCoreTests.graphEventSequence`, `ArchonAgentCoverageTests.streamLifecycleEvents`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent` (+4 more) |
| `Graph.resume(threadId:with:approval:)` | method | direct | `ArchonAgentCoverageTests.resumeWithoutCheckpointerThrows`, `GraphDurabilityTests.testApprovalRejectionLeavesThreadResumable`, `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints` (+3 more) |
| `Graph.resumeStream(threadId:with:approval:)` | method | direct | `HumanInTheLoopTests.testResumeStreamPreservesResponseChunks` |
| `Graph.resumeStream(threadId:fromCheckpointId:with:approval:)` | method | direct | `VerificationCoreTests.resumeStreamPinned` |
| `Graph.resume(threadId:fromCheckpointId:with:approval:)` | method | direct | `GraphDurabilityTests.testStalePinnedResumeFailsClosed` |

### `Core/GraphBuilder.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphBuilder` | class | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders` (+49 more) |
| `GraphBuilder.init()` | init | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders` (+49 more) |
| `GraphBuilder.addNode(_:description:action:)` | method | direct | `AgentViewModelTests.testAgentViewModelLifecycle`, `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke` (+6 more) |
| `GraphBuilder.addNode(_:description:simpleAction:)` | method | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders` (+29 more) |
| `GraphBuilder.addNode(_:description:mutationAction:)` | method | direct | `ArchonAgentCoverageTests.mutationActionNode`, `VerificationCoreTests.conditionalEdgeWithContext`, `VerificationCoreTests.graphStreamEdgeAndCheckpointEvents` (+2 more) |
| `GraphBuilder.addNode(_:)` | method | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation` (+7 more) |
| `GraphBuilder.addEdge(from:to:)` | method | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders` (+37 more) |
| `GraphBuilder.addEdge(_:)` | method | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation` (+3 more) |
| `GraphBuilder.addConditionalEdge(from:condition:)` | method | direct | `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.recursionLimitExceeded`, `ArchonAgentCoverageTests.throwingConditionPropagates` (+1 more) |
| `GraphBuilder.addConditionalEdge(from:conditionWithContext:)` | method | direct | `VerificationCoreTests.conditionalEdgeWithContext` |
| `GraphBuilder.addBranchEdge(from:path:mapping:defaultTarget:)` | method | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.unresolvedBranchThrows`, `CoreGraphTests.testBranchEdgeRouting` |
| `GraphBuilder.setEntryPoint(_:)` | method | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders` (+48 more) |
| `GraphBuilder.addReducer(forKey:reducer:)` | method | direct | `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `CoreGraphTests.testReducerRegistrationIsSynchronous` |
| `GraphBuilder.compile(checkpointer:maxRecursionDepth:)` | method | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders` (+49 more) |

### `Core/NodeDispatcher.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphError` | enum | direct | `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `GapClosureCoreTests.agentNodeExistentials`, `GapClosureCoreTests.benchmarkRunnerLifecycle` (+45 more) |
| `GraphError.nodeNotFound(nodeId:)` | enum.case | direct | `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphDesignatedInit` (+1 more) |
| `GraphError.entryPointNotSet` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.recursionLimitExceeded(limit:currentNodeId:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.missingCondition(nodeId:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.unresolvedBranch(from:key:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.agentEdgeResolution`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.invalidGraph(_:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.graphHalted(reason:)` | enum.case | direct | `GapClosureCoreTests.agentNodeExistentials`, `GapClosureCoreTests.benchmarkRunnerLifecycle`, `GapClosureCoreTests.sqliteForkAndDelete` (+6 more) |
| `GraphError.interrupted(message:threadId:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `VerificationCoreTests.graphErrorDescriptions` (+1 more) |
| `GraphError.stateDeserializationFailed(_:)` | enum.case | direct | `GapClosureFirstPartyProviderTests.anthropicFailures`, `GapClosureFirstPartyProviderTests.geminiFailures`, `GapClosureFirstPartyProviderTests.ollamaFailures` (+3 more) |
| `GraphError.staleCheckpoint(expected:latest:)` | enum.case | direct | `GraphDurabilityTests.testStalePinnedResumeFailsClosed`, `VerificationCoreTests.graphErrorDescriptions`, `VerificationCoreTests.resumeStreamPinned` |
| `GraphError.zeroCloudViolation(_:)` | enum.case | direct | `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `GapClosureFirstPartyProviderTests.anthropicFailures`, `GapClosureFirstPartyProviderTests.geminiFailures` (+6 more) |
| `GraphError.toolExecutionFailed(toolName:errorDescription:)` | enum.case | direct | `GapClosureFirstPartyProviderTests.anthropicFailures`, `GapClosureFirstPartyProviderTests.geminiFailures`, `GapClosureFirstPartyProviderTests.ollamaFailures` (+7 more) |
| `GraphError.errorDescription` | property | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `NodeDispatcher` | class | direct | `VerificationCoreTests.graphDesignatedInit`, `VerificationCoreTests.nodeDispatcherResults` |
| `NodeDispatcher.init()` | init | direct | `VerificationCoreTests.graphDesignatedInit`, `VerificationCoreTests.nodeDispatcherResults` |
| `NodeDispatcher.registerReducer(forKey:reducer:)` | method | direct | `VerificationCoreTests.graphDesignatedInit`, `VerificationCoreTests.nodeDispatcherResults` |
| `NodeDispatcher.dispatch(node:state:context:)` | method | direct | `VerificationCoreTests.nodeDispatcherResults` |

### `Core/StateReducer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `StateReducer` | protocol | direct | `GapClosureCoreTests.stateReducerExistential` |
| `StateReducer.State` | associatedtype | direct | `GapClosureCoreTests.stateReducerExistential` |
| `StateReducer.Update` | associatedtype | direct | `GapClosureCoreTests.stateReducerExistential` |
| `StateReducer.reduce(state:update:)` | method | direct | `GapClosureCoreTests.stateReducerExistential` |
| `AnyReducer` | struct | direct | `GapClosureCoreTests.stateReducerExistential`, `ArchonAgentCoverageTests.anyReducerCustom`, `VerificationCoreTests.stateReducerProtocol` |
| `AnyReducer.init(_:)` | init | direct | `GapClosureCoreTests.stateReducerExistential`, `ArchonAgentCoverageTests.anyReducerCustom`, `VerificationCoreTests.stateReducerProtocol` |
| `AnyReducer.reduce(state:update:)` | method | direct | `ArchonAgentCoverageTests.anyReducerCustom` |
| `AppendReducer` | struct | direct | `ArchonAgentCoverageTests.appendReducer`, `StateReducerTests.testAppendReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `AppendReducer.Update` | typealias | direct | `VerificationCoreTests.stateReducerProtocol` |
| `AppendReducer.init(keyPath:)` | init | direct | `ArchonAgentCoverageTests.appendReducer`, `StateReducerTests.testAppendReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `AppendReducer.reduce(state:update:)` | method | direct | `ArchonAgentCoverageTests.appendReducer`, `StateReducerTests.testAppendReducer` |
| `OverwriteReducer` | struct | direct | `ArchonAgentCoverageTests.overwriteReducer`, `StateReducerTests.testOverwriteReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `OverwriteReducer.Update` | typealias | direct | `VerificationCoreTests.stateReducerProtocol` |
| `OverwriteReducer.init(keyPath:)` | init | direct | `ArchonAgentCoverageTests.overwriteReducer`, `StateReducerTests.testOverwriteReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `OverwriteReducer.reduce(state:update:)` | method | direct | `ArchonAgentCoverageTests.overwriteReducer`, `StateReducerTests.testOverwriteReducer` |
| `MergeDictionaryReducer` | struct | direct | `ArchonAgentCoverageTests.mergeDictionaryReducer`, `StateReducerTests.testMergeDictionaryReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `MergeDictionaryReducer.Update` | typealias | direct | `VerificationCoreTests.stateReducerProtocol` |
| `MergeDictionaryReducer.init(keyPath:)` | init | direct | `ArchonAgentCoverageTests.mergeDictionaryReducer`, `StateReducerTests.testMergeDictionaryReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `MergeDictionaryReducer.reduce(state:update:)` | method | direct | `ArchonAgentCoverageTests.mergeDictionaryReducer`, `StateReducerTests.testMergeDictionaryReducer` |
| `NumericAddReducer` | struct | direct | `ArchonAgentCoverageTests.numericAddReducer`, `StateReducerTests.testNumericAddReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `NumericAddReducer.Update` | typealias | direct | `VerificationCoreTests.stateReducerProtocol` |
| `NumericAddReducer.init(keyPath:)` | init | direct | `ArchonAgentCoverageTests.numericAddReducer`, `StateReducerTests.testNumericAddReducer`, `VerificationCoreTests.stateReducerProtocol` |
| `NumericAddReducer.reduce(state:update:)` | method | direct | `ArchonAgentCoverageTests.numericAddReducer`, `StateReducerTests.testNumericAddReducer` |

### `Evaluation/ABTestingHarness.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ABExperimentComparison` | struct | direct | `VerificationEvaluationTests.abComparisonMath` |
| `ABExperimentComparison.experimentName` | property | direct | `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.variantAName` | property | direct | `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.variantBName` | property | direct | `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.reportA` | property | direct | `EvaluationTests.agentABExperimentComparison`, `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.reportB` | property | direct | `EvaluationTests.agentABExperimentComparison`, `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.winRateA` | property | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.winRateB` | property | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.latencyDeltaPercent` | property | direct | `VerificationEvaluationTests.abComparisonMath` |
| `ABExperimentComparison.costDeltaPercent` | property | direct | `VerificationEvaluationTests.abComparisonMath` |
| `ABExperimentComparison.winningVariant` | property | direct | `EvaluationTests.agentABExperimentComparison`, `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.abExperiment` |
| `ABExperimentComparison.init(experimentName:variantAName:variantBName:reportA:reportB:)` | init | direct | `VerificationEvaluationTests.abComparisonMath` |
| `ABExperimentComparison.formattedReport()` | method | direct | `EvaluationTests.agentABExperimentComparison`, `VerificationEvaluationTests.abExperiment` |
| `AgentABExperiment` | struct | direct | `EvaluationTests.agentABExperimentComparison`, `VerificationEvaluationTests.abExperiment` |
| `AgentABExperiment.name` | property | direct | `VerificationEvaluationTests.abExperiment` |
| `AgentABExperiment.variantAName` | property | direct | `VerificationEvaluationTests.abExperiment` |
| `AgentABExperiment.variantBName` | property | direct | `VerificationEvaluationTests.abExperiment` |
| `AgentABExperiment.runner` | property | direct | `VerificationEvaluationTests.abExperiment` |
| `AgentABExperiment.init(name:variantAName:variantBName:runner:)` | init | direct | `EvaluationTests.agentABExperimentComparison`, `VerificationEvaluationTests.abExperiment` |
| `AgentABExperiment.compare(graphA:graphB:dataset:)` | method | direct | `EvaluationTests.agentABExperimentComparison`, `VerificationEvaluationTests.abExperiment` |

### `Evaluation/AgentEvalHarness.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ScenarioEvalResult` | struct | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.scenarioId` | property | direct | `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.scenarioName` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.finalState` | property | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationEvaluationTests.runnerFailurePaths` |
| `ScenarioEvalResult.trace` | property | direct | `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerAndReport`, `VerificationEvaluationTests.runnerFailurePaths` |
| `ScenarioEvalResult.scores` | property | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerFailurePaths` |
| `ScenarioEvalResult.isPassing` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.duration` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.costUSD` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.init(scenarioId:scenarioName:finalState:trace:scores:)` | init | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport` | struct | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.datasetName` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.totalScenarios` | property | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentEvalRunnerEvaluation`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.passedScenarios` | property | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvaluationTests.agentEvalRunnerEvaluation`, `VerificationEvaluationTests.abExperiment` (+3 more) |
| `EvalReport.passRatePercentage` | property | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.averageScore` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.averageDuration` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.totalTokens` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.totalCostUSD` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.scenarioResults` | property | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runOptions` (+2 more) |
| `EvalReport.timestamp` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.init(datasetName:scenarioResults:)` | init | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.formattedSummary()` | method | direct | `EvaluationTests.agentEvalRunnerEvaluation`, `VerificationEvaluationTests.runnerAndReport` |
| `AgentEvalRunner` | struct | direct | `EvalBudgetMetricsTests.jsonRoundTrip`, `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast` (+6 more) |
| `AgentEvalRunner.metrics` | property | direct | `VerificationEvaluationTests.abExperiment`, `VerificationEvaluationTests.runnerAndReport` |
| `AgentEvalRunner.init(metrics:)` | init | direct | `EvalBudgetMetricsTests.jsonRoundTrip`, `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast` (+6 more) |
| `AgentEvalRunner.run(graph:dataset:tracer:)` | method | direct | `EvalBudgetMetricsTests.jsonRoundTrip`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `EvaluationTests.agentEvalRunnerEvaluation` (+2 more) |

### `Evaluation/EvalBudgetMetrics.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolOrderEvaluator` | struct | direct | `EvalBudgetMetricsTests.toolOrder`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.name` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.expectedOrder` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.init(expectedOrder:)` | init | direct | `EvalBudgetMetricsTests.toolOrder`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `EvalBudgetMetricsTests.toolOrder`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator` | struct | direct | `EvalBudgetMetricsTests.tokenBudget`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.name` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.maxTokens` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.init(maxTokens:)` | init | direct | `EvalBudgetMetricsTests.tokenBudget`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `EvalBudgetMetricsTests.tokenBudget`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `EvalRunOptions` | struct | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runCancellation` (+1 more) |
| `EvalRunOptions.perScenarioTimeout` | property | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunOptions.failFast` | property | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunOptions.seed` | property | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunOptions.init(perScenarioTimeout:failFast:seed:)` | init | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runCancellation` (+1 more) |
| `EvalRunError` | enum | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunError.scenarioTimeout(scenarioId:)` | enum.case | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunError.errorDescription` | property | direct | `VerificationEvaluationTests.runOptions` |
| `AgentEvalRunner.run(graph:dataset:tracer:options:)` | method | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runCancellation` (+1 more) |
| `AgentEvalRunner.orderedScenarios(_:seed:)` | type.method | direct | `VerificationEvaluationTests.runOptions` |
| `EvalReport.jsonData()` | method | direct | `EvalBudgetMetricsTests.jsonRoundTrip`, `VerificationEvaluationTests.runnerAndReport` |

### `Evaluation/EvalMetric.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `EvalScore` | struct | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.llmAsJudge` (+1 more) |
| `EvalScore.metricName` | property | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `VerificationEvaluationTests.runnerFailurePaths` |
| `EvalScore.score` | property | direct | `EvalBudgetMetricsTests.toolOrder`, `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.toolCallSequenceEvaluator` (+3 more) |
| `EvalScore.isPassing` | property | direct | `GapClosureCoreTests.evalMetricExistential`, `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.tokenBudget` (+8 more) |
| `EvalScore.reason` | property | direct | `EvalBudgetMetricsTests.perScenarioTimeout`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.runnerFailurePaths` |
| `EvalScore.init(metricName:score:isPassing:reason:)` | init | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.llmAsJudge` |
| `EvalScore.pass(metric:score:reason:)` | type.method | direct | `VerificationEvaluationTests.containsEvaluator`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.latencyAndCostEvaluators` (+4 more) |
| `EvalScore.fail(metric:score:reason:)` | type.method | direct | `VerificationEvaluationTests.containsEvaluator`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.latencyAndCostEvaluators` (+4 more) |
| `EvalMetric` | protocol | direct | `GapClosureCoreTests.evalMetricExistential` |
| `EvalMetric.State` | associatedtype | direct | `GapClosureCoreTests.evalMetricExistential` |
| `EvalMetric.name` | property | direct | `GapClosureCoreTests.evalMetricExistential`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalMetric.evaluate(scenario:finalState:trace:)` | method | direct | `GapClosureCoreTests.evalMetricExistential` |
| `ContainsEvaluator` | struct | direct | `GapClosureCoreTests.evalMetricExistential`, `EvalBudgetMetricsTests.jsonRoundTrip`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast` (+5 more) |
| `ContainsEvaluator.name` | property | direct | `VerificationEvaluationTests.containsEvaluator` |
| `ContainsEvaluator.init()` | init | direct | `GapClosureCoreTests.evalMetricExistential`, `EvalBudgetMetricsTests.jsonRoundTrip`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast` (+5 more) |
| `ContainsEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `EvaluationTests.containsEvaluatorPassing`, `VerificationEvaluationTests.containsEvaluator` |
| `ToolCallSequenceEvaluator` | struct | direct | `EvaluationTests.toolCallSequenceEvaluator`, `VerificationEvaluationTests.toolCallSequenceEvaluator` |
| `ToolCallSequenceEvaluator.name` | property | direct | `VerificationEvaluationTests.toolCallSequenceEvaluator` |
| `ToolCallSequenceEvaluator.init()` | init | direct | `EvaluationTests.toolCallSequenceEvaluator`, `VerificationEvaluationTests.toolCallSequenceEvaluator` |
| `ToolCallSequenceEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `EvaluationTests.toolCallSequenceEvaluator`, `VerificationEvaluationTests.toolCallSequenceEvaluator` |
| `LatencyEvaluator` | struct | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `LatencyEvaluator.name` | property | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `LatencyEvaluator.init()` | init | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `LatencyEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `CostBudgetEvaluator` | struct | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `CostBudgetEvaluator.name` | property | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `CostBudgetEvaluator.init()` | init | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `CostBudgetEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `VerificationEvaluationTests.latencyAndCostEvaluators` |
| `LLMAsJudgeEvaluator` | struct | direct | `GapClosureCoreTests.evalMetricExistential`, `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.name` | property | direct | `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.judgeProvider` | property | direct | `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.init(judgeProvider:)` | init | direct | `GapClosureCoreTests.evalMetricExistential`, `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `VerificationEvaluationTests.llmAsJudge` |

### `Evaluation/EvalScenario.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `EvalScenario` | struct | direct | `GapClosureCoreTests.evalMetricExistential`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `EvaluationTests.agentABExperimentComparison` (+14 more) |
| `EvalScenario.id` | property | direct | `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.name` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.description` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.inputState` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.expectedOutputSubstrings` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.expectedToolCalls` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.prohibitedToolCalls` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.rubricCriteria` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.maxCostBudgetUSD` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.maxLatencySeconds` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.tags` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.metadata` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalScenario.init(id:name:description:inputState:expectedOutputSubstrings:expectedToolCalls:prohibitedToolCalls:rubricCriteria:maxCostBudgetUSD:maxLatencySeconds:tags:metadata:)` | init | direct | `GapClosureCoreTests.evalMetricExistential`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast`, `EvaluationTests.agentABExperimentComparison` (+14 more) |
| `EvalDataset` | struct | direct | `EvalBudgetMetricsTests.jsonRoundTrip`, `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast` (+8 more) |
| `EvalDataset.name` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalDataset.scenarios` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalDataset.init(name:scenarios:)` | init | direct | `EvalBudgetMetricsTests.jsonRoundTrip`, `EvalBudgetMetricsTests.perScenarioTimeout`, `EvalBudgetMetricsTests.seededDeterminismAndFailFast` (+8 more) |
| `EvalDataset.filtered(byTag:)` | method | direct | `VerificationEvaluationTests.scenarioAndDataset` |

### `Evaluation/ModelPreparationBenchmark.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ModelPreparationBenchmarkAdapter` | protocol | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle` |
| `ModelPreparationBenchmarkAdapter.runtimeName` | property | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle` |
| `ModelPreparationBenchmarkAdapter.artifactIdentifier` | property | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle` |
| `ModelPreparationBenchmarkAdapter.prepare()` | method | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle` |
| `ModelPreparationBenchmarkAdapter.unload()` | method | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle` |
| `ModelPreparationBenchmarkConfiguration` | struct | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.clampsConfiguration`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkConfiguration.iterations` | property | direct | `ModelPreparationBenchmarkTests.clampsConfiguration` |
| `ModelPreparationBenchmarkConfiguration.warmupIterations` | property | direct | `ModelPreparationBenchmarkTests.clampsConfiguration` |
| `ModelPreparationBenchmarkConfiguration.init(iterations:warmupIterations:)` | init | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.clampsConfiguration`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport` | struct | direct | `GapClosureCoreTests.benchmarkReportStatistics` |
| `ModelPreparationBenchmarkReport.runtimeName` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.artifactIdentifier` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.warmupIterations` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.iterations` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.sampleSeconds` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.minimumSeconds` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.medianSeconds` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.maximumSeconds` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics`, `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.init(runtimeName:artifactIdentifier:warmupIterations:iterations:sampleSeconds:)` | init | direct | `GapClosureCoreTests.benchmarkReportStatistics` |
| `ModelPreparationBenchmarkError` | enum | direct | `GapClosureCoreTests.benchmarkReportStatistics` |
| `ModelPreparationBenchmarkError.noSamples` | enum.case | direct | `GapClosureCoreTests.benchmarkReportStatistics` |
| `ModelPreparationBenchmarkError.errorDescription` | property | direct | `GapClosureCoreTests.benchmarkReportStatistics` |
| `ModelPreparationBenchmarkRunner` | struct | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkRunner.init()` | init | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkRunner.run(adapter:configuration:)` | method | direct | `GapClosureCoreTests.benchmarkRunnerLifecycle`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |

### `Exports.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `Tool(description:)` | macro | fixture | — (attached in fixture `VRMacroGraph` asserted by `VerificationRealtimeSandboxMacroTests.macrosAreInertAnnotations`; expansion asserted by `GapClosureMacroExpansionTests.toolMacroExpansion`) |
| `ArchonGraph()` | macro | fixture | — (attached in fixture `VRMacroGraph` asserted by `macrosAreInertAnnotations`; expansion asserted by `GapClosureMacroExpansionTests.archonGraphMacroExpansion`) |
| `AgentNode(id:description:)` | macro | fixture | — (attached in fixture `VRMacroGraph` asserted by `macrosAreInertAnnotations`; expansion asserted by `GapClosureMacroExpansionTests.agentNodeMacroExpansion`) |

### `Guardrails/AgentGuardrails.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GuardrailDecision` | enum | direct | `GapClosureCoreTests.guardrailExistential`, `VerificationPersistencePolicyTests.guardrailChain` |
| `GuardrailDecision.allow` | enum.case | direct | `GapClosureCoreTests.guardrailExistential`, `GuardrailTests.allowAllPasses`, `GuardrailTests.dispatcherParity` (+4 more) |
| `GuardrailDecision.deny(reason:)` | enum.case | direct | `GapClosureCoreTests.guardrailExistential`, `GuardrailTests.dispatcherParity`, `GuardrailTests.firstDenyWins` (+4 more) |
| `AgentGuardrail` | protocol | direct | `GapClosureCoreTests.guardrailExistential` |
| `AgentGuardrail.State` | associatedtype | direct | `GapClosureCoreTests.guardrailExistential` |
| `AgentGuardrail.id` | property | direct | `GapClosureCoreTests.guardrailExistential` |
| `AgentGuardrail.check(state:trace:)` | method | direct | `GapClosureCoreTests.guardrailExistential` |
| `GuardrailError` | enum | direct | `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.guardrailChain` (+1 more) |
| `GuardrailError.denied(id:reason:)` | enum.case | direct | `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.guardrailChain` (+1 more) |
| `GuardrailError.errorDescription` | property | direct | `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.guardrailChain` |
| `GuardrailChain` | struct | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode` (+2 more) |
| `GuardrailChain.init(_:)` | init | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode` (+2 more) |
| `GuardrailChain.ids` | property | direct | `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.guardrailChain` |
| `GuardrailChain.evaluate(state:trace:)` | method | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.guardrailChain` |
| `GuardrailChain.enforce(state:trace:)` | method | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.guardrailChain` |
| `OutputLengthGuardrail` | struct | direct | `GapClosureCoreTests.guardrailExistential`, `GuardrailTests.guardrailNode`, `GuardrailTests.outputLength` (+1 more) |
| `OutputLengthGuardrail.id` | property | direct | `VerificationPersistencePolicyTests.builtinGuardrails` |
| `OutputLengthGuardrail.maxCharacters` | property | direct | `VerificationPersistencePolicyTests.builtinGuardrails` |
| `OutputLengthGuardrail.init(id:maxCharacters:textExtractor:)` | init | direct | `GapClosureCoreTests.guardrailExistential`, `GuardrailTests.guardrailNode`, `GuardrailTests.outputLength` (+1 more) |
| `OutputLengthGuardrail.check(state:trace:)` | method | direct | `GuardrailTests.outputLength`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ToolAllowlistGuardrail` | struct | direct | `GuardrailTests.dispatcherParity`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ToolAllowlistGuardrail.id` | property | direct | `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ToolAllowlistGuardrail.init(id:policy:registry:)` | init | direct | `GuardrailTests.dispatcherParity`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ToolAllowlistGuardrail.check(state:trace:)` | method | direct | `GuardrailTests.dispatcherParity`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ProhibitedPatternGuardrail` | struct | direct | `GapClosureCoreTests.guardrailExistential`, `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.builtinGuardrails` (+1 more) |
| `ProhibitedPatternGuardrail.maximumPatterns` | type.property | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ProhibitedPatternGuardrail.maximumPatternLength` | type.property | direct | `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ProhibitedPatternGuardrail.id` | property | direct | `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ProhibitedPatternGuardrail.patterns` | property | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `ProhibitedPatternGuardrail.init(id:patterns:textExtractor:)` | init | direct | `GapClosureCoreTests.guardrailExistential`, `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.builtinGuardrails` (+1 more) |
| `ProhibitedPatternGuardrail.check(state:trace:)` | method | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `GuardrailNode` | struct | direct | `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.guardrailNode` |
| `GuardrailNode.id` | property | direct | `VerificationPersistencePolicyTests.guardrailNode` |
| `GuardrailNode.description` | property | direct | `VerificationPersistencePolicyTests.guardrailNode` |
| `GuardrailNode.init(id:description:chain:traceProvider:child:)` | init | direct | `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.guardrailNode` |
| `GuardrailNode.execute(state:context:)` | method | direct | `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.guardrailNode` |

### `Interrupts/GraphInterrupt.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphInterrupt` | struct | direct | `GapClosureSwiftUITests.agentChatViewRenders`, `GapClosureSwiftUITests.approvalBannerAndInspector`, `AgentViewModelTests.testAgentViewModelResume` (+7 more) |
| `GraphInterrupt.message` | property | direct | `GapClosureSwiftUITests.agentChatViewRenders`, `GapClosureSwiftUITests.approvalBannerAndInspector`, `ArchonAgentCoverageTests.interruptManagerLifecycle` (+3 more) |
| `GraphInterrupt.actionName` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector`, `VerificationCoreTests.interruptValues` |
| `GraphInterrupt.payload` | property | direct | `VerificationCoreTests.interruptValues` |
| `GraphInterrupt.isApprovalRequired` | property | direct | `ArchonAgentCoverageTests.streamYieldsInterruptedEvent`, `VerificationCoreTests.interruptValues` |
| `GraphInterrupt.init(message:actionName:payload:isApprovalRequired:)` | init | direct | `GapClosureSwiftUITests.agentChatViewRenders`, `GapClosureSwiftUITests.approvalBannerAndInspector`, `ArchonAgentCoverageTests.interruptManagerLifecycle` |
| `GraphInterrupt.approvalRequired(message:actionName:payload:)` | type.method | direct | `AgentViewModelTests.testAgentViewModelResume`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `HumanInTheLoopTests.testHumanInTheLoopApproval` (+3 more) |
| `GraphInterrupt.clarification(question:)` | type.method | direct | `ArchonAgentCoverageTests.streamYieldsInterruptedEvent`, `VerificationCoreTests.interruptManagerConcurrency`, `VerificationCoreTests.interruptValues` |
| `ResumePayload` | struct | direct | `VerificationCoreTests.interruptValues` |
| `ResumePayload.isApproved` | property | direct | `VerificationCoreTests.interruptValues` |
| `ResumePayload.updatedState` | property | direct | `VerificationCoreTests.interruptValues` |
| `ResumePayload.feedback` | property | direct | `VerificationCoreTests.interruptValues` |
| `ResumePayload.init(isApproved:updatedState:feedback:)` | init | direct | `VerificationCoreTests.interruptValues` |
| `InterruptManager` | class | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle`, `VerificationCoreTests.interruptManagerConcurrency` |
| `InterruptManager.init()` | init | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle`, `VerificationCoreTests.interruptManagerConcurrency` |
| `InterruptManager.register(threadId:interrupt:)` | method | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle`, `VerificationCoreTests.interruptManagerConcurrency` |
| `InterruptManager.getPending(threadId:)` | method | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle`, `VerificationCoreTests.interruptManagerConcurrency` |
| `InterruptManager.clear(threadId:)` | method | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle`, `VerificationCoreTests.interruptManagerConcurrency` |

### `Models/ModelRouting.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ModelPrivacyPolicy` | enum | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `ModelPrivacyPolicy.localOnly` | enum.case | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.enforcesFullCapabilityContract`, `ModelRoutingTests.explicitFoundationModelsPreference` (+5 more) |
| `ModelPrivacyPolicy.preferLocal` | enum.case | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.prefersAppleSystemModel`, `ModelRoutingTests.unavailableMessagesDistinguishRemoteFallback` (+1 more) |
| `ModelPrivacyPolicy.appleOnly` | enum.case | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.fastPathNegotiatesFullRequirements` |
| `ModelPrivacyPolicy.customLocalOnly` | enum.case | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `ModelPrivacyPolicy.cloudAllowed` | enum.case | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `ModelPolicy` | struct | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract` (+8 more) |
| `ModelPolicy.privacy` | property | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `ModelPolicy.capability` | property | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `ModelPolicy.preferredRuntime` | property | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `ModelPolicy.requirements` | property | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `ModelPolicy.init(privacy:capability:preferredRuntime:requirements:)` | init | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract` (+8 more) |
| `AgentModelSelection` | enum | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection` |
| `AgentModelSelection.appleFoundationModel` | enum.case | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.explicitFoundationModelsPreference`, `ModelRoutingTests.fastPathNegotiatesFullRequirements` (+2 more) |
| `AgentModelSelection.installed(_:)` | enum.case | direct | `ModelRoutingTests.visionRequirementsSkipSystemModel` |
| `AgentModelSelection.downloadRequired(_:)` | enum.case | direct | `ModelRoutingTests.findsCompatibleCatalogVariant` |
| `AgentModelSelection.unavailable(_:)` | enum.case | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract` (+2 more) |
| `AgentModelRouter` | enum | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract` (+8 more) |
| `AgentModelRouter.select(policy:device:installed:candidates:)` | type.method | direct | `GapClosurePlatformCatalogTests.modelPolicyAndSelection`, `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract` (+8 more) |

### `MultiAgent/Handoff.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `HandoffRequest` | struct | direct | `HandoffTests.auditTrail`, `HandoffTests.cancellation`, `HandoffTests.chainDepth` (+5 more) |
| `HandoffRequest.target` | property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffRequest.state` | property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffRequest.reason` | property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffRequest.maxChainDepth` | property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffRequest.init(target:state:reason:maxChainDepth:)` | init | direct | `HandoffTests.auditTrail`, `HandoffTests.cancellation`, `HandoffTests.chainDepth` (+5 more) |
| `HandoffPolicy` | struct | direct | `HandoffTests.chainDepth`, `HandoffTests.missingReason`, `HandoffTests.notAllowed` (+1 more) |
| `HandoffPolicy.allowedTargets` | property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffPolicy.maxChainDepth` | property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffPolicy.requireReason` | property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffPolicy.init(allowedTargets:maxChainDepth:requireReason:)` | init | direct | `HandoffTests.chainDepth`, `HandoffTests.missingReason`, `HandoffTests.notAllowed` (+1 more) |
| `HandoffError` | enum | direct | `HandoffTests.cancellation`, `HandoffTests.chainDepth`, `HandoffTests.missingReason` (+4 more) |
| `HandoffError.unknownTarget(_:)` | enum.case | direct | `HandoffTests.unknownTarget`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool`, `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffError.notAllowed(_:)` | enum.case | direct | `HandoffTests.notAllowed`, `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffError.chainTooDeep(_:)` | enum.case | direct | `HandoffTests.chainDepth`, `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffError.missingReason(_:)` | enum.case | direct | `HandoffTests.missingReason`, `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffError.cancelled` | enum.case | direct | `HandoffTests.cancellation`, `VerificationPersistencePolicyTests.handoffPolicy` |
| `HandoffError.errorDescription` | property | direct | `HandoffTests.unknownTarget`, `VerificationPersistencePolicyTests.handoffPolicy` |
| `SwarmOrchestrator.handoffThreadMarker` | type.property | direct | `VerificationPersistencePolicyTests.handoffPolicy` |
| `SwarmOrchestrator.handoffDepth(of:)` | type.method | direct | `HandoffTests.chainDepth`, `VerificationPersistencePolicyTests.handoffPolicy` |
| `SwarmOrchestrator.handoff(_:threadId:policy:audit:)` | method | direct | `HandoffTests.auditTrail`, `HandoffTests.cancellation`, `HandoffTests.chainDepth` (+5 more) |
| `HandoffNode` | struct | direct | `HandoffTests.handoffNode`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `HandoffNode.id` | property | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `HandoffNode.description` | property | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `HandoffNode.init(id:description:orchestrator:target:policy:reason:maxChainDepth:)` | init | direct | `HandoffTests.handoffNode`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `HandoffNode.execute(state:context:)` | method | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode` | struct | direct | `HandoffTests.agentAsToolBound`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode.id` | property | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode.description` | property | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode.definition` | property | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode.authorizationRequirement` | property | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode.init(id:description:toolName:childGraph:maxOutputCharacters:)` | init | direct | `HandoffTests.agentAsToolBound`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode.execute(state:context:)` | method | direct | `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |
| `AgentAsToolNode.call(argumentsJSON:)` | method | direct | `HandoffTests.agentAsToolBound`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` |

### `MultiAgent/SubgraphNode.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SubgraphNode` | struct | direct | `GapClosureCoreTests.agentNodeExistentials`, `MultiAgentTests.testSubgraphNodeExecution` |
| `SubgraphNode.id` | property | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `SubgraphNode.description` | property | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `SubgraphNode.init(id:description:childGraph:stateToChild:childToState:)` | init | direct | `GapClosureCoreTests.agentNodeExistentials`, `MultiAgentTests.testSubgraphNodeExecution` |
| `SubgraphNode.execute(state:context:)` | method | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `ParallelNode` | struct | direct | `GapClosureCoreTests.agentNodeExistentials`, `MultiAgentTests.testParallelNodeExecution` |
| `ParallelNode.id` | property | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `ParallelNode.description` | property | direct | `GapClosureCoreTests.agentNodeExistentials` |
| `ParallelNode.init(id:description:branches:reducer:)` | init | direct | `GapClosureCoreTests.agentNodeExistentials`, `MultiAgentTests.testParallelNodeExecution` |
| `ParallelNode.execute(state:context:)` | method | direct | `GapClosureCoreTests.agentNodeExistentials` |

### `MultiAgent/SupervisorAgent.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentWorker` | struct | direct | `GapClosureCoreTests.supervisorWorkers`, `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `AgentWorker.name` | property | direct | `GapClosureCoreTests.supervisorWorkers`, `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `AgentWorker.roleDescription` | property | direct | `GapClosureCoreTests.supervisorWorkers` |
| `AgentWorker.graph` | property | direct | `GapClosureCoreTests.supervisorWorkers` |
| `AgentWorker.init(name:roleDescription:graph:)` | init | direct | `GapClosureCoreTests.supervisorWorkers`, `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent` | class | direct | `GapClosureCoreTests.supervisorWorkers`, `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent.workers` | property | direct | `GapClosureCoreTests.supervisorWorkers` |
| `SupervisorAgent.provider` | property | direct | `GapClosureCoreTests.supervisorWorkers` |
| `SupervisorAgent.init(workers:provider:)` | init | direct | `GapClosureCoreTests.supervisorWorkers`, `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent.selectWorker(taskDescription:)` | method | direct | `GapClosureCoreTests.supervisorWorkers`, `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent.run(initialState:taskDescription:threadId:)` | method | direct | `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `SwarmOrchestrator` | class | direct | `HandoffTests.cancellation`, `HandoffTests.chainDepth`, `SupervisorAndSwarmTests.testSwarmHandoff` (+2 more) |
| `SwarmOrchestrator.init()` | init | direct | `HandoffTests.cancellation`, `SupervisorAndSwarmTests.testSwarmHandoff`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` (+1 more) |
| `SwarmOrchestrator.register(agentName:graph:)` | method | direct | `HandoffTests.cancellation`, `SupervisorAndSwarmTests.testSwarmHandoff`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool` (+1 more) |
| `SwarmOrchestrator.handoff(from:to:state:threadId:)` | method | direct | `SupervisorAndSwarmTests.testSwarmHandoff` |

### `Observability/ExecutionTracer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SpanKind` | enum | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.graph` | enum.case | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.node` | enum.case | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender` (+2 more) |
| `SpanKind.tool` | enum.case | direct | `EvaluationTests.toolCallSequenceEvaluator`, `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency` (+3 more) |
| `SpanKind.llm` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues`, `VerificationObservabilityTests.traceSpanComplete`, `VerificationPersistencePolicyTests.builtinGuardrails` |
| `SpanKind.subgraph` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.checkpointer` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.interrupt` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanStatus` | enum | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanStatus.pending` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues`, `VerificationObservabilityTests.traceSpanComplete` |
| `SpanStatus.running` | enum.case | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.spanEnumsRawValues` (+1 more) |
| `SpanStatus.completed` | enum.case | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.executionTracerLifecycle` (+3 more) |
| `SpanStatus.failed` | enum.case | direct | `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerFailurePaths`, `VerificationObservabilityTests.executionTracerLifecycle` (+3 more) |
| `SpanStatus.interrupted` | enum.case | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.spanEnumsRawValues` |
| `TraceSpan` | struct | direct | `EvaluationTests.toolCallSequenceEvaluator`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.traceSpanComplete` (+1 more) |
| `TraceSpan.id` | property | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` (+2 more) |
| `TraceSpan.parentSpanId` | property | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.name` | property | direct | `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.kind` | property | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.status` | property | direct | `VerificationEvaluationTests.runnerFailurePaths`, `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.startTime` | property | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.endTime` | property | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.duration` | property | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.attributes` | property | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.inputStateSnapshot` | property | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.outputStateSnapshot` | property | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.tokenUsage` | property | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.estimatedCostUSD` | property | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.errorMessage` | property | direct | `VerificationEvaluationTests.runnerFailurePaths`, `VerificationObservabilityTests.traceSpanComplete` |
| `TraceSpan.init(id:parentSpanId:name:kind:status:startTime:endTime:duration:attributes:inputStateSnapshot:outputStateSnapshot:tokenUsage:estimatedCostUSD:errorMessage:)` | init | direct | `EvaluationTests.toolCallSequenceEvaluator`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.traceSpanComplete` (+1 more) |
| `TraceSpan.complete(status:output:tokens:costUSD:error:)` | method | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `RunTrace` | struct | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.toolCallSequenceEvaluator`, `GuardrailTests.allowAllPasses` (+7 more) |
| `RunTrace.id` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.threadId` | property | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.runId` | property | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.entryPoint` | property | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.startTime` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.endTime` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.totalDuration` | property | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.status` | property | direct | `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerAndReport`, `VerificationEvaluationTests.runnerFailurePaths` (+2 more) |
| `RunTrace.spans` | property | direct | `EvaluationTests.toolCallSequenceEvaluator`, `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationEvaluationTests.runnerAndReport` (+4 more) |
| `RunTrace.totalTokens` | property | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` (+1 more) |
| `RunTrace.totalCostUSD` | property | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` (+1 more) |
| `RunTrace.metadata` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.init(id:threadId:runId:entryPoint:startTime:endTime:totalDuration:status:spans:totalTokens:totalCostUSD:metadata:)` | init | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.toolCallSequenceEvaluator`, `GuardrailTests.allowAllPasses` (+7 more) |
| `RunTrace.finalize(status:)` | method | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.renderDAG()` | method | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.renderMermaid()` | method | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.exportJSON()` | method | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `ExecutionTracer` | class | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.init()` | init | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.startRun(threadId:runId:entryPoint:metadata:)` | method | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.startSpan(runId:name:kind:parentSpanId:inputSnapshot:attributes:)` | method | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.endSpan(spanId:runId:status:outputSnapshot:tokens:costUSD:errorMessage:)` | method | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.endRun(runId:status:)` | method | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.getTrace(runId:)` | method | direct | `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.allCompletedTraces()` | method | direct | `VerificationObservabilityTests.executionTracerLifecycle` |
| `ExecutionTracer.reset()` | method | direct | `VerificationObservabilityTests.executionTracerLifecycle` |

### `Observability/TokenAccounting.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ModelPricing` | struct | direct | `ArchonAgentCoverageTests.modelPricingCost`, `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.costCalculator` (+2 more) |
| `ModelPricing.modelId` | property | direct | `ObservabilityTests.modelPricingCalculations` |
| `ModelPricing.inputCostPer1M` | property | direct | `VerificationObservabilityTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.outputCostPer1M` | property | direct | `VerificationObservabilityTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.cachedInputCostPer1M` | property | direct | `VerificationObservabilityTests.modelPricingCost` |
| `ModelPricing.init(modelId:inputCostPer1M:outputCostPer1M:cachedInputCostPer1M:)` | init | direct | `ArchonAgentCoverageTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.calculateCost(promptTokens:completionTokens:cachedTokens:)` | method | direct | `ArchonAgentCoverageTests.modelPricingCost`, `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.costCalculator` (+1 more) |
| `ModelPricing.geminiFlash` | type.property | direct | `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.geminiPro` | type.property | direct | `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.claudeSonnet` | type.property | direct | `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.claudeHaiku` | type.property | direct | `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.gpt4o` | type.property | direct | `VerificationObservabilityTests.costCalculator`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.gpt4oMini` | type.property | direct | `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.appleFoundation` | type.property | direct | `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.ollamaLocal` | type.property | direct | `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.resolve(for:)` | type.method | direct | `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.modelPricingResolve` |
| `CostCalculator` | struct | direct | `VerificationObservabilityTests.costCalculator` |
| `CostCalculator.init()` | init | direct | `VerificationObservabilityTests.costCalculator` |
| `CostCalculator.calculate(usage:modelId:cachedTokens:)` | type.method | direct | `VerificationObservabilityTests.costCalculator` |
| `ProviderCostBreakdown` | struct | direct | `GapClosureOnDeviceTests.providerValueTypes`, `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.id` | property | direct | `GapClosureOnDeviceTests.providerValueTypes`, `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.providerId` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.totalCalls` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.promptTokens` | property | direct | `GapClosureOnDeviceTests.providerValueTypes` |
| `ProviderCostBreakdown.completionTokens` | property | direct | `GapClosureOnDeviceTests.providerValueTypes` |
| `ProviderCostBreakdown.totalTokens` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.totalCostUSD` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.init(providerId:totalCalls:promptTokens:completionTokens:totalTokens:totalCostUSD:)` | init | direct | `GapClosureOnDeviceTests.providerValueTypes`, `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.record(usage:costUSD:)` | method | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger` | class | direct | `ObservabilityTests.tokenLedgerAccounting`, `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger.init()` | init | direct | `ObservabilityTests.tokenLedgerAccounting`, `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger.record(providerId:usage:modelId:nodeId:toolName:cachedTokens:)` | method | direct | `ObservabilityTests.tokenLedgerAccounting`, `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger.totalCostUSD()` | method | direct | `ObservabilityTests.tokenLedgerAccounting`, `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger.allBreakdowns()` | method | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger.usage(forNode:)` | method | direct | `ObservabilityTests.tokenLedgerAccounting`, `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger.usage(forTool:)` | method | direct | `ObservabilityTests.tokenLedgerAccounting`, `VerificationObservabilityTests.ledgerAttribution` |
| `TokenLedger.reset()` | method | direct | `VerificationObservabilityTests.ledgerAttribution` |

### `Observability/TraceDebugger.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `StepDiff` | struct | direct | `VerificationObservabilityTests.stepInspectorDiff` |
| `StepDiff.fromStep` | property | direct | `VerificationObservabilityTests.stepInspectorDiff` |
| `StepDiff.toStep` | property | direct | `VerificationObservabilityTests.stepInspectorDiff` |
| `StepDiff.fromNodeId` | property | direct | `VerificationObservabilityTests.replayEngine`, `VerificationObservabilityTests.stepInspectorDiff` |
| `StepDiff.toNodeId` | property | direct | `VerificationObservabilityTests.replayEngine`, `VerificationObservabilityTests.stepInspectorDiff` |
| `StepDiff.changedKeys` | property | direct | `ObservabilityTests.stepInspectorDiff`, `VerificationObservabilityTests.replayEngine`, `VerificationObservabilityTests.stepInspectorDiff` |
| `StepDiff.stateDiffSummary` | property | direct | `ObservabilityTests.stepInspectorDiff`, `VerificationObservabilityTests.replayEngine`, `VerificationObservabilityTests.stepInspectorDiff` |
| `StepDiff.init(fromStep:toStep:fromNodeId:toNodeId:changedKeys:stateDiffSummary:)` | init | direct | `VerificationObservabilityTests.stepInspectorDiff` |
| `StepInspector` | struct | direct | `VerificationObservabilityTests.stepInspectorDiff` |
| `StepInspector.init()` | init | direct | `VerificationObservabilityTests.stepInspectorDiff` |
| `StepInspector.diff(fromState:toState:fromStep:toStep:fromNode:toNode:)` | method | direct | `VerificationObservabilityTests.stepInspectorDiff` |
| `ReplayEngine` | class | direct | `ObservabilityTests.stepInspectorDiff`, `VerificationObservabilityTests.replayEngine` |
| `ReplayEngine.init(checkpointer:)` | init | direct | `ObservabilityTests.stepInspectorDiff`, `VerificationObservabilityTests.replayEngine` |
| `ReplayEngine.loadHistory(threadId:)` | method | direct | `VerificationObservabilityTests.replayEngine` |
| `ReplayEngine.generateStepDiffs(threadId:)` | method | direct | `ObservabilityTests.stepInspectorDiff`, `VerificationObservabilityTests.replayEngine` |
| `ReplayEngine.reconstructState(threadId:stepIndex:as:)` | method | direct | `VerificationObservabilityTests.replayEngine` |
| `ReplayEngine.fork(threadId:atStepIndex:newThreadId:)` | method | direct | `VerificationObservabilityTests.replayEngine` |

### `Persistence/CheckpointRecord.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CheckpointRecord` | struct | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer` (+10 more) |
| `CheckpointRecord.id` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.checkpointId` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.approvalBannerAndInspector` (+8 more) |
| `CheckpointRecord.threadId` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer` (+6 more) |
| `CheckpointRecord.runId` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.nodeId` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `GraphDurabilityTests.testStalePinnedResumeFailsClosed` (+1 more) |
| `CheckpointRecord.stepIndex` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `VerificationObservabilityTests.replayEngine` (+2 more) |
| `CheckpointRecord.timestamp` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointRecord.stateData` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.isInterrupted` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GraphDurabilityTests.testForkReplayDeterministicAndIsolated`, `GraphDurabilityTests.testSQLiteCrashReopenResume` (+2 more) |
| `CheckpointRecord.interruptMessage` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `VerificationPersistencePolicyTests.checkpointRecord`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointRecord.metadata` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointRecord.init(checkpointId:threadId:runId:nodeId:stepIndex:timestamp:state:isInterrupted:interruptMessage:metadata:)` | init | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer` (+10 more) |
| `CheckpointRecord.init(checkpointId:threadId:runId:nodeId:stepIndex:timestamp:stateData:isInterrupted:interruptMessage:metadata:)` | init | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.decodeState(as:)` | method | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `VerificationObservabilityTests.replayEngine`, `VerificationPersistencePolicyTests.checkpointRecord` (+1 more) |
| `TypedCheckpoint` | struct | direct | `GapClosureCoreTests.sqliteForkAndDelete` |
| `TypedCheckpoint.checkpointId` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationCoreTests.resumeStreamPinned` (+2 more) |
| `TypedCheckpoint.threadId` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.runId` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.nodeId` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.stepIndex` | property | direct | `CheckpointerTests.testInMemoryCheckpointer`, `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.timestamp` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.state` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `ArchonAgentCoverageTests.checkpointerFork` (+6 more) |
| `TypedCheckpoint.isInterrupted` | property | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `VerificationCoreTests.resumeStreamPinned`, `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` (+1 more) |
| `TypedCheckpoint.interruptMessage` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.metadata` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |

### `Persistence/InMemoryCheckpointer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `InMemoryCheckpointer` | class | direct | `AgentViewModelTests.testAgentViewModelResume`, `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork` (+17 more) |
| `InMemoryCheckpointer.init()` | init | direct | `AgentViewModelTests.testAgentViewModelResume`, `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork` (+17 more) |
| `InMemoryCheckpointer.save(record:)` | method | direct | `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer`, `ObservabilityTests.stepInspectorDiff` (+2 more) |
| `InMemoryCheckpointer.getLatest(threadId:as:)` | method | direct | `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer` (+2 more) |
| `InMemoryCheckpointer.getHistory(threadId:)` | method | direct | `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork`, `ArchonAgentCoverageTests.checkpointerIntegration` (+6 more) |
| `InMemoryCheckpointer.deleteThread(threadId:)` | method | direct | `ArchonAgentCoverageTests.checkpointerFork` |
| `InMemoryCheckpointer.fork(threadId:fromCheckpointId:newThreadId:)` | method | direct | `ArchonAgentCoverageTests.checkpointerFork`, `ArchonAgentCoverageTests.checkpointerForkMissing`, `CheckpointerTests.testInMemoryCheckpointer` (+1 more) |

### `Persistence/SQLiteCheckpointer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SQLiteCheckpointer` | class | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `CheckpointerTests.testSQLiteCheckpointer`, `GraphDurabilityTests.testSQLiteCrashReopenResume` |
| `SQLiteCheckpointer.init(databasePath:)` | init | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `CheckpointerTests.testSQLiteCheckpointer`, `GraphDurabilityTests.testSQLiteCrashReopenResume` |
| `SQLiteCheckpointer.save(record:)` | method | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `CheckpointerTests.testSQLiteCheckpointer` |
| `SQLiteCheckpointer.getLatest(threadId:as:)` | method | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `CheckpointerTests.testSQLiteCheckpointer` |
| `SQLiteCheckpointer.getHistory(threadId:)` | method | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `GraphDurabilityTests.testSQLiteCrashReopenResume` |
| `SQLiteCheckpointer.deleteThread(threadId:)` | method | direct | `GapClosureCoreTests.sqliteForkAndDelete` |
| `SQLiteCheckpointer.fork(threadId:fromCheckpointId:newThreadId:)` | method | direct | `GapClosureCoreTests.sqliteForkAndDelete` |

### `Persistence/StateCheckpointer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `StateCheckpointer` | protocol | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `StateCheckpointer.save(record:)` | method | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `StateCheckpointer.getLatest(threadId:as:)` | method | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `StateCheckpointer.getHistory(threadId:)` | method | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `StateCheckpointer.deleteThread(threadId:)` | method | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `StateCheckpointer.fork(threadId:fromCheckpointId:newThreadId:)` | method | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |

### `Persistence/SwiftDataCheckpointer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CheckpointEntity.persistentBackingData` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema` |
| `CheckpointEntity.schemaMetadata` | type.property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema` |
| `CheckpointEntity.init(backingData:)` | init | none | — (`@Model`-synthesized; only SwiftData can call it. It runs when `GapClosureSwiftDataTests.checkpointEntitySchema` fetches the row in a second `ModelContext`) |
| `CheckpointEntity` | class | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.id` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.checkpointId` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.threadId` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.runId` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.nodeId` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.stepIndex` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.timestamp` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.stateData` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointEntity.isInterrupted` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.interruptMessage` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.metadataJSON` | property | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.init(id:checkpointId:threadId:runId:nodeId:stepIndex:timestamp:stateData:isInterrupted:interruptMessage:metadataJSON:)` | init | direct | `GapClosureSwiftDataTests.checkpointEntitySchema`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `SwiftDataCheckpointer.modelExecutor` | property | direct | `GapClosureSwiftDataTests.checkpointerUsesGivenContainer` |
| `SwiftDataCheckpointer.modelContainer` | property | direct | `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.init(modelContainer:)` | init | direct | `GapClosureSwiftDataTests.checkpointerUsesGivenContainer` |
| `SwiftDataCheckpointer` | class | direct | `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.swiftDataCheckpointer`, `VerificationPersistencePolicyTests.swiftDataGraphIntegration` |
| `SwiftDataCheckpointer.inMemory()` | type.method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer`, `VerificationPersistencePolicyTests.swiftDataGraphIntegration` |
| `SwiftDataCheckpointer.save(record:)` | method | direct | `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.getLatest(threadId:as:)` | method | direct | `GapClosureSwiftDataTests.checkpointerUsesGivenContainer`, `VerificationPersistencePolicyTests.swiftDataCheckpointer`, `VerificationPersistencePolicyTests.swiftDataGraphIntegration` |
| `SwiftDataCheckpointer.getHistory(threadId:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.deleteThread(threadId:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.fork(threadId:fromCheckpointId:newThreadId:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |

### `Persistence/TimeTravelEngine.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `TimeTravelEngine` | class | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `TimeTravelTests.testTimeTravelAndFork` |
| `TimeTravelEngine.init(checkpointer:)` | init | direct | `GapClosureCoreTests.sqliteForkAndDelete`, `TimeTravelTests.testTimeTravelAndFork` |
| `TimeTravelEngine.fetchHistory(threadId:)` | method | direct | `GapClosureCoreTests.sqliteForkAndDelete` |
| `TimeTravelEngine.inspectState(at:threadId:as:)` | method | direct | `TimeTravelTests.testTimeTravelAndFork` |
| `TimeTravelEngine.branch(fromCheckpointId:onThread:newThreadId:)` | method | direct | `TimeTravelTests.testTimeTravelAndFork` |

### `Providers/AdaptiveModelCatalog.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AdaptiveModelSource` | enum | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelSource.mlx(source:extraEOSTokens:)` | enum.case | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` (+5 more) |
| `AdaptiveModelSource.coreAI(source:computeUnit:)` | enum.case | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` (+1 more) |
| `AdaptiveModelSelectionError` | enum | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `OnDeviceRoutingHardeningTests.explicitGemmaRespectsAvailableHeadroom` (+1 more) |
| `AdaptiveModelSelectionError.noCompatibleCandidate` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending` |
| `AdaptiveModelSelectionError.errorDescription` | property | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending` |
| `AdaptiveModelCandidate` | struct | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` (+5 more) |
| `AdaptiveModelCandidate.id` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` (+4 more) |
| `AdaptiveModelCandidate.name` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `OnDeviceRoutingHardeningTests.duplicateIdentifiersKeepFirst` |
| `AdaptiveModelCandidate.family` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.loadsFromCatalogProvider` (+1 more) |
| `AdaptiveModelCandidate.source` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` (+1 more) |
| `AdaptiveModelCandidate.capabilities` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.estimatedMemoryBytes` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.modelSizeBytes` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.parameterCount` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` |
| `AdaptiveModelCandidate.maxContextTokens` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.minimumSystemRAMGB` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.estimatedQualityScore` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.estimatedTokensPerSecond` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.estimatedPromptTokensPerSecond` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.estimatedEnergyEfficiencyScore` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.estimatedThermalScore` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.supportedPlatforms` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.licenseIdentifier` | property | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata` |
| `AdaptiveModelCandidate.init(id:name:family:source:capabilities:estimatedMemoryBytes:modelSizeBytes:parameterCount:maxContextTokens:minimumSystemRAMGB:estimatedQualityScore:estimatedTokensPerSecond:estimatedPromptTokensPerSecond:estimatedEnergyEfficiencyScore:estimatedThermalScore:supportedPlatforms:licenseIdentifier:)` | init | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit` (+4 more) |
| `AdaptiveModelCandidate.init(descriptor:variant:extraEOSTokens:)` | init | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor` |
| `AdaptiveModelCatalog` | struct | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` (+7 more) |
| `AdaptiveModelCatalog.candidates` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.loadsFromCatalogProvider` (+1 more) |
| `AdaptiveModelCatalog.init(candidates:)` | init | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` (+4 more) |
| `AdaptiveModelCatalog.init(descriptors:extraEOSTokensByModelID:)` | init | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` |
| `AdaptiveModelCatalog.load(from:request:extraEOSTokensByModelID:)` | type.method | direct | `AdaptiveModelCatalogTests.loadsFromCatalogProvider` |
| `AdaptiveModelCatalog.builtIn` | type.property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending` |
| `AdaptiveModelCatalog.appending(_:)` | method | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending` |
| `AdaptiveModelCatalog.resolve(for:preference:runtime:minimumContextTokens:)` | method | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` |

### `Providers/AnthropicProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AnthropicProvider` | class | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.anthropicFailures`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+1 more) |
| `AnthropicProvider.id` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `ProvidersExtendedTests.testProviderConfigurations` |
| `AnthropicProvider.capabilities` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `ProvidersExtendedTests.testProviderConfigurations` |
| `AnthropicProvider.endpoint` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete` |
| `AnthropicProvider.model` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete` |
| `AnthropicProvider.init(apiKey:model:endpoint:capabilities:urlSession:)` | init | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.anthropicFailures`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+1 more) |
| `AnthropicProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.anthropicFailures` |
| `AnthropicProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.anthropicFailures` |

### `Providers/AppleFoundationModelProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AppleFoundationModelError` | enum | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed`, `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` (+6 more) |
| `AppleFoundationModelError.modelUnavailable` | enum.case | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed`, `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions` |
| `AppleFoundationModelError.hardwareAccelerationFailed(_:)` | enum.case | direct | `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelError.contextWindowExceeded` | enum.case | direct | `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions`, `AppleFoundationHardeningTests.contextWindowExceededBeforeRuntime`, `AppleFoundationHardeningTests.streamRejectsOversizedPrompt` |
| `AppleFoundationModelError.emptyPrompt` | enum.case | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed`, `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` (+2 more) |
| `AppleFoundationModelError.toolCallingUnsupported` | enum.case | direct | `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelError.invalidOptions(_:)` | enum.case | direct | `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions`, `AppleFoundationHardeningTests.invalidOptionsFailClosed` |
| `AppleFoundationModelError.errorDescription` | property | direct | `GapClosureOnDeviceTests.appleFoundationModelErrorDescriptions` |
| `AppleFoundationModelRuntimeResponse` | struct | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `AppleFoundationHardeningTests.contextWindowExceededBeforeRuntime`, `AppleFoundationHardeningTests.invalidOptionsFailClosed` (+3 more) |
| `AppleFoundationModelRuntimeResponse.text` | property | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelRuntimeResponse.usage` | property | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelRuntimeResponse.init(text:usage:)` | init | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `AppleFoundationHardeningTests.contextWindowExceededBeforeRuntime`, `AppleFoundationHardeningTests.invalidOptionsFailClosed` (+3 more) |
| `AppleFoundationModelRuntime` | protocol | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelRuntime.isAvailable` | property | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelRuntime.respond(systemInstructions:prompt:options:)` | method | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelRuntime.stream(systemInstructions:prompt:options:)` | method | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelProvider` | class | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.onDeviceProviderDefaults` (+10 more) |
| `AppleFoundationModelProvider.id` | property | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting` |
| `AppleFoundationModelProvider.capabilities` | property | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `AppleFoundationModelProvider.default` | type.property | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting` |
| `AppleFoundationModelProvider.isAvailable` | type.property | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed` |
| `AppleFoundationModelProvider.init(id:capabilities:simulatedDelay:mockResponses:runtime:)` | init | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `AppleFoundationHardeningTests.contextWindowExceededBeforeRuntime` (+8 more) |
| `AppleFoundationModelProvider.registerMockResponse(forPromptContaining:response:)` | method | direct | `MultiProviderTests.testAppleFoundationModelGeneration`, `SupervisorAndSwarmTests.testSupervisorSelectionAndRun` |
| `AppleFoundationModelProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `AppleFoundationHardeningTests.invalidOptionsFailClosed` (+1 more) |
| `AppleFoundationModelProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `AppleFoundationHardeningTests.invalidOptionsFailClosed` |

### `Providers/ChatMessage.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MessageRole` | enum | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageRole.system` | enum.case | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `VerificationEvaluationTests.llmAsJudge`, `VerificationPersistencePolicyTests.chatMessages` (+1 more) |
| `MessageRole.developer` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageRole.user` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `ArchonAgentCoverageTests.chatMessageFactories`, `RealtimeSessionTests.geminiAttachmentParts` (+4 more) |
| `MessageRole.assistant` | enum.case | direct | `AgentViewModelTests.testAgentViewModelLifecycle`, `ArchonAgentCoverageTests.chatMessageFactories`, `RealtimeSessionTests.textBargeIn` (+4 more) |
| `MessageRole.tool` | enum.case | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall` | struct | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed` (+22 more) |
| `ToolCall.id` | property | direct | `ToolDispatcherTests.untrustedContextRequiresApproval`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall.name` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.ollamaConcrete`, `ToolDispatcherTests.untrustedContextRequiresApproval` (+1 more) |
| `ToolCall.arguments` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.ollamaConcrete`, `ToolDispatcherTests.untrustedContextRequiresApproval` (+1 more) |
| `ToolCall.userApproved` | property | direct | `ToolDispatcherTests.serializedApprovalIsIgnored`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall.init(id:name:arguments:userApproved:)` | init | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed` (+22 more) |
| `ToolCall.init(from:)` | init | none | — (not visible to the index: invoked by `JSONDecoder` in `VerificationPersistencePolicyTests` (forged `userApproved` is dropped, missing keys throw `DecodingError`) and `ToolDispatcherTests`) |
| `ToolCallChunk` | struct | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureOnDeviceTests.providerValueTypes`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.index` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.name` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.argumentsDelta` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.init(index:id:name:argumentsDelta:)` | init | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureOnDeviceTests.providerValueTypes`, `VerificationPersistencePolicyTests.chatMessages` |
| `MessageAttachment` | struct | direct | `RealtimeSessionTests.geminiAttachmentParts`, `RealtimeSessionTests.openAIAttachmentBody`, `VerificationPersistencePolicyTests.chatMessages` (+1 more) |
| `MessageAttachment.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageAttachment.kind` | property | direct | `RealtimeSessionTests.framesToVisionProvider`, `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.mimeType` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.data` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.capturedAt` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.init(id:kind:mimeType:data:capturedAt:)` | init | direct | `RealtimeSessionTests.geminiAttachmentParts`, `RealtimeSessionTests.openAIAttachmentBody`, `VerificationPersistencePolicyTests.chatMessages` (+1 more) |
| `MessageProvenance` | enum | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.system` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.user` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.assistant` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.tool` | enum.case | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `VerificationPersistencePolicyTests.chatMessages`, `VerificationToolsTests.authorizationPolicy` (+1 more) |
| `MessageProvenance.untrustedExternal` | enum.case | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `ToolDispatcherTests.importedMCPToolsAreUntrusted`, `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls` (+7 more) |
| `ChatMessage` | struct | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime`, `ArchonAgentCoverageTests.chatMessageFactories`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+10 more) |
| `ChatMessage.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.role` | property | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `AgentViewModelTests.testAgentViewModelLifecycle`, `ArchonAgentCoverageTests.chatMessageFactories` (+6 more) |
| `ChatMessage.content` | property | direct | `GapClosureCoreTests.supervisorWorkers`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `AgentViewModelTests.testAgentViewModelLifecycle` (+28 more) |
| `ChatMessage.toolCalls` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.toolCallId` | property | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` (+1 more) |
| `ChatMessage.attachments` | property | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.provenance` | property | direct | `ToolDispatcherTests.importedMCPToolsAreUntrusted`, `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls`, `ToolDispatcherTests.webSearchResultsAreUntrusted` (+3 more) |
| `ChatMessage.timestamp` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.init(id:role:content:toolCalls:toolCallId:attachments:provenance:timestamp:)` | init | direct | `RealtimeSessionTests.geminiAttachmentParts`, `RealtimeSessionTests.openAIAttachmentBody`, `VerificationPersistencePolicyTests.chatMessages` (+1 more) |
| `ChatMessage.isUntrustedExternalContent` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ChatMessage.system(_:)` | type.method | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` (+5 more) |
| `ChatMessage.user(_:)` | type.method | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+83 more) |
| `ChatMessage.assistant(_:toolCalls:)` | type.method | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureSwiftUITests.agentChatViewRenders` (+3 more) |
| `ChatMessage.toolResult(_:toolCallId:provenance:)` | type.method | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `ToolDispatcherTests.untrustedContextRequiresApproval`, `VerificationPersistencePolicyTests.chatMessages` (+1 more) |

### `Providers/CloudInferenceProviders.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CerebrasProvider` | class | direct | `GapClosureCloudProviderTests.cerebrasProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `CerebrasProvider.id` | property | direct | `GapClosureCloudProviderTests.cerebrasProviderConcrete` |
| `CerebrasProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.cerebrasProviderConcrete` |
| `CerebrasProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `CerebrasProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.cerebrasProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `CerebrasProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.cerebrasProviderConcrete` |
| `CerebrasProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.cerebrasProviderConcrete` |
| `SambaNovaProvider` | class | direct | `GapClosureCloudProviderTests.sambaNovaProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `SambaNovaProvider.id` | property | direct | `GapClosureCloudProviderTests.sambaNovaProviderConcrete` |
| `SambaNovaProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.sambaNovaProviderConcrete` |
| `SambaNovaProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `SambaNovaProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.sambaNovaProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `SambaNovaProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.sambaNovaProviderConcrete` |
| `SambaNovaProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.sambaNovaProviderConcrete` |
| `GroqProvider` | class | direct | `GapClosureCloudProviderTests.groqProviderConcrete`, `CloudInferenceProvidersTests.bearerDefault`, `CloudInferenceProvidersTests.factoryCoverage` (+3 more) |
| `GroqProvider.id` | property | direct | `GapClosureCloudProviderTests.groqProviderConcrete` |
| `GroqProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.groqProviderConcrete` |
| `GroqProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `GroqProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.groqProviderConcrete`, `CloudInferenceProvidersTests.bearerDefault`, `CloudInferenceProvidersTests.fixedEndpoints` (+2 more) |
| `GroqProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.groqProviderConcrete`, `CloudInferenceProvidersTests.bearerDefault`, `CloudInferenceProvidersTests.zeroCloudRefusal` |
| `GroqProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.groqProviderConcrete`, `VerificationCloudProvidersTests.streamCancellation` |
| `AzureOpenAIProvider` | class | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `CloudInferenceProvidersTests.azureEndpoint`, `CloudInferenceProvidersTests.azureHeader` |
| `AzureOpenAIProvider.id` | property | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `CloudInferenceProvidersTests.azureEndpoint` |
| `AzureOpenAIProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete` |
| `AzureOpenAIProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.azureEndpoint` |
| `AzureOpenAIProvider.init(apiKey:resource:deployment:model:apiVersion:urlSession:)` | init | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `CloudInferenceProvidersTests.azureEndpoint`, `CloudInferenceProvidersTests.azureHeader` |
| `AzureOpenAIProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `CloudInferenceProvidersTests.azureHeader` |
| `AzureOpenAIProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete` |
| `DeepInfraProvider` | class | direct | `GapClosureCloudProviderTests.deepInfraDefaultModel`, `GapClosureCloudProviderTests.deepInfraProviderConcrete`, `CloudInferenceProvidersTests.deepInfraTiers` (+2 more) |
| `DeepInfraProvider.turboDefaultModel` | type.property | direct | `CloudInferenceProvidersTests.deepInfraTiers`, `CloudInferenceProvidersTests.factoryCoverage` |
| `DeepInfraProvider.baseDefaultModel` | type.property | direct | `GapClosureCloudProviderTests.deepInfraDefaultModel`, `GapClosureCloudProviderTests.deepInfraProviderConcrete` |
| `DeepInfraProvider.id` | property | direct | `GapClosureCloudProviderTests.deepInfraProviderConcrete`, `CloudInferenceProvidersTests.deepInfraTiers` |
| `DeepInfraProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.deepInfraProviderConcrete` |
| `DeepInfraProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.deepInfraTiers`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `DeepInfraProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.deepInfraDefaultModel`, `GapClosureCloudProviderTests.deepInfraProviderConcrete`, `CloudInferenceProvidersTests.deepInfraTiers` (+1 more) |
| `DeepInfraProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.deepInfraDefaultModel`, `GapClosureCloudProviderTests.deepInfraProviderConcrete` |
| `DeepInfraProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.deepInfraProviderConcrete` |
| `CrusoeProvider` | class | direct | `GapClosureCloudProviderTests.crusoeProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `CrusoeProvider.id` | property | direct | `GapClosureCloudProviderTests.crusoeProviderConcrete` |
| `CrusoeProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.crusoeProviderConcrete` |
| `CrusoeProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `CrusoeProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.crusoeProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `CrusoeProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.crusoeProviderConcrete` |
| `CrusoeProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.crusoeProviderConcrete` |
| `NebiusProvider` | class | direct | `GapClosureCloudProviderTests.nebiusProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `NebiusProvider.id` | property | direct | `GapClosureCloudProviderTests.nebiusProviderConcrete` |
| `NebiusProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.nebiusProviderConcrete` |
| `NebiusProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `NebiusProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.nebiusProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `NebiusProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.nebiusProviderConcrete` |
| `NebiusProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.nebiusProviderConcrete` |
| `BasetenProvider` | class | direct | `GapClosureCloudProviderTests.basetenProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `BasetenProvider.id` | property | direct | `GapClosureCloudProviderTests.basetenProviderConcrete` |
| `BasetenProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.basetenProviderConcrete` |
| `BasetenProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `BasetenProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.basetenProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `BasetenProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.basetenProviderConcrete` |
| `BasetenProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.basetenProviderConcrete` |
| `GoogleVertexProvider` | class | direct | `CloudInferenceProvidersTests.vertexEndpoint`, `CloudInferenceProvidersTests.zeroCloudRefusal`, `VerificationCloudProvidersTests.vertexGenerateAndStream` (+1 more) |
| `GoogleVertexProvider.id` | property | direct | `CloudInferenceProvidersTests.vertexEndpoint`, `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `GoogleVertexProvider.capabilities` | property | direct | `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `GoogleVertexProvider.baseURL` | property | direct | `CloudInferenceProvidersTests.vertexEndpoint` |
| `GoogleVertexProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.vertexEndpoint`, `CloudInferenceProvidersTests.zeroCloudRefusal`, `VerificationCloudProvidersTests.vertexGenerateAndStream` (+1 more) |
| `GoogleVertexProvider.generate(prompt:tools:options:)` | method | direct | `CloudInferenceProvidersTests.zeroCloudRefusal`, `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `GoogleVertexProvider.stream(prompt:tools:options:)` | method | direct | `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `ParasailProvider` | class | direct | `GapClosureCloudProviderTests.parasailProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `ParasailProvider.id` | property | direct | `GapClosureCloudProviderTests.parasailProviderConcrete` |
| `ParasailProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.parasailProviderConcrete` |
| `ParasailProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `ParasailProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.parasailProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `ParasailProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.parasailProviderConcrete` |
| `ParasailProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.parasailProviderConcrete` |
| `BedrockProvider` | class | direct | `GapClosureCloudProviderTests.bedrockProviderConcrete`, `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.id` | property | direct | `GapClosureCloudProviderTests.bedrockProviderConcrete`, `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.bedrockProviderConcrete` |
| `BedrockProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.init(apiKey:model:region:urlSession:)` | init | direct | `GapClosureCloudProviderTests.bedrockProviderConcrete`, `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.bedrockProviderConcrete` |
| `BedrockProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.bedrockProviderConcrete` |
| `TogetherProvider` | class | direct | `GapClosureCloudProviderTests.togetherProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `TogetherProvider.id` | property | direct | `GapClosureCloudProviderTests.togetherProviderConcrete` |
| `TogetherProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.togetherProviderConcrete` |
| `TogetherProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `TogetherProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.togetherProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `TogetherProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.togetherProviderConcrete` |
| `TogetherProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.togetherProviderConcrete` |
| `ScalewayProvider` | class | direct | `GapClosureCloudProviderTests.scalewayProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `ScalewayProvider.id` | property | direct | `GapClosureCloudProviderTests.scalewayProviderConcrete` |
| `ScalewayProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.scalewayProviderConcrete` |
| `ScalewayProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `ScalewayProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.scalewayProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `ScalewayProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.scalewayProviderConcrete` |
| `ScalewayProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.scalewayProviderConcrete` |
| `NovitaProvider` | class | direct | `GapClosureCloudProviderTests.novitaProviderConcrete`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `NovitaProvider.id` | property | direct | `GapClosureCloudProviderTests.novitaProviderConcrete` |
| `NovitaProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.novitaProviderConcrete` |
| `NovitaProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `NovitaProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.novitaProviderConcrete`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `NovitaProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.novitaProviderConcrete` |
| `NovitaProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.novitaProviderConcrete` |
| `CoreWeaveProvider` | class | direct | `GapClosureCloudProviderTests.coreWeaveProviderConcrete`, `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.id` | property | direct | `GapClosureCloudProviderTests.coreWeaveProviderConcrete`, `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.coreWeaveProviderConcrete` |
| `CoreWeaveProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.init(apiKey:model:endpoint:urlSession:)` | init | direct | `GapClosureCloudProviderTests.coreWeaveProviderConcrete`, `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.coreWeaveProviderConcrete` |
| `CoreWeaveProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.coreWeaveProviderConcrete` |
| `CloudflareProvider` | class | direct | `GapClosureCloudProviderTests.cloudflareProviderConcrete`, `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.id` | property | direct | `GapClosureCloudProviderTests.cloudflareProviderConcrete`, `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.cloudflareProviderConcrete` |
| `CloudflareProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.init(apiKey:accountID:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.cloudflareProviderConcrete`, `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.cloudflareProviderConcrete` |
| `CloudflareProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.cloudflareProviderConcrete` |

### `Providers/CoreAIModelRuntime.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CoreAIModelFunctionDescriptor` | struct | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelFunctionDescriptor.name` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelFunctionDescriptor.inputNames` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelFunctionDescriptor.stateNames` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelFunctionDescriptor.outputNames` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelFunctionDescriptor.init(name:inputNames:stateNames:outputNames:)` | init | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelMetadata` | struct | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelMetadata.author` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelMetadata.license` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelMetadata.description` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelMetadata.creationDate` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelMetadata.init(author:license:description:creationDate:)` | init | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelInspection` | struct | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelInspection.sourceIdentifier` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelInspection.resolvedURL` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelInspection.metadata` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelInspection.functions` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelInspection.loadedFunctionNames` | property | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelInspection.init(sourceIdentifier:resolvedURL:metadata:functions:loadedFunctionNames:)` | init | direct | `GapClosureOnDeviceTests.coreAIInspectionValueTypes` |
| `CoreAIModelRuntime` | class | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |
| `CoreAIModelRuntime.init()` | init | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |
| `CoreAIModelRuntime.isAvailable` | property | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |
| `CoreAIModelRuntime.inspect(source:)` | method | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |
| `CoreAIModelRuntime.prepare(source:computeUnit:)` | method | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |
| `CoreAIModelRuntime.loadFunction(named:source:computeUnit:)` | method | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |
| `CoreAIModelRuntime.unload(source:)` | method | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |
| `CoreAIModelRuntimeAdapter` | class | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `ModelRoutingTests.acceptsCoreAIBundleArtifact`, `ModelRoutingTests.rejectsNonCoreAIArtifact` |
| `CoreAIModelRuntimeAdapter.init(runtime:computeUnit:)` | init | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `ModelRoutingTests.acceptsCoreAIBundleArtifact`, `ModelRoutingTests.rejectsNonCoreAIArtifact` |
| `CoreAIModelRuntimeAdapter.load(model:)` | method | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `ModelRoutingTests.acceptsCoreAIBundleArtifact`, `ModelRoutingTests.rejectsNonCoreAIArtifact` |
| `CoreAIModelRuntimeAdapter.unload(model:)` | method | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed` |

### `Providers/CoreAIProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CoreAIComputeUnit` | enum | direct | `GapClosureOnDeviceTests.coreAIComputeUnitAndSource` |
| `CoreAIComputeUnit.neuralEngineFirst` | enum.case | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIComputeUnitAndSource` (+5 more) |
| `CoreAIComputeUnit.gpuFirst` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRouting` (+2 more) |
| `CoreAIComputeUnit.all` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed` (+1 more) |
| `CoreAIModelSource` | enum | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRouting` (+1 more) |
| `CoreAIModelSource.bundledAsset(named:)` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRouting`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed` (+4 more) |
| `CoreAIModelSource.localDirectory(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIComputeUnitAndSource` (+2 more) |
| `CoreAIModelSource.modelIdentifier(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIComputeUnitAndSource` (+8 more) |
| `CoreAIModelSource.identifier` | property | direct | `GapClosureOnDeviceTests.coreAIComputeUnitAndSource` |
| `CoreAIProviderError` | enum | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRouting` (+13 more) |
| `CoreAIProviderError.modelNotFound(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` |
| `CoreAIProviderError.invalidModelAsset(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` |
| `CoreAIProviderError.compilationFailed(_:)` | enum.case | direct | `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` |
| `CoreAIProviderError.functionNotFound(_:)` | enum.case | direct | `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` |
| `CoreAIProviderError.contextWindowExceeded(_:_:)` | enum.case | direct | `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions`, `CoreAIHardeningTests.contextWindowExceeded` |
| `CoreAIProviderError.emptyPrompt` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` (+2 more) |
| `CoreAIProviderError.sourceUnsupported(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions`, `CoreAIProviderTests.unsupportedModelIdentifier` |
| `CoreAIProviderError.runtimeUnavailable(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` |
| `CoreAIProviderError.memoryEstimateUnavailable` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` (+1 more) |
| `CoreAIProviderError.insufficientMemory(predictedPeakBytes:availableBudgetBytes:)` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRuntimeFailsClosed`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` |
| `CoreAIProviderError.textGenerationAdapterRequired` | enum.case | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` (+1 more) |
| `CoreAIProviderError.toolCallingUnsupported` | enum.case | direct | `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions`, `CoreAIHardeningTests.streamRejectsToolsWithoutAdapter` |
| `CoreAIProviderError.invalidOptions(_:)` | enum.case | direct | `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions`, `CoreAIHardeningTests.invalidOptionsFailClosed` |
| `CoreAIProviderError.errorDescription` | property | direct | `GapClosureOnDeviceTests.coreAIProviderErrorDescriptions` |
| `CoreAITextGenerationAdapter` | protocol | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter` |
| `CoreAITextGenerationAdapter.generate(source:computeUnit:runtime:prompt:tools:options:)` | method | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter` |
| `CoreAITextGenerationAdapter.stream(source:computeUnit:runtime:prompt:tools:options:)` | method | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter` |
| `CoreAIProvider` | class | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOS27Tests.coreAIRouting` (+15 more) |
| `CoreAIProvider.id` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `CoreAIProviderTests.coreAIInitialization`, `CoreAIProviderTests.modelSourceVariants` |
| `CoreAIProvider.capabilities` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `CoreAIProviderTests.coreAIInitialization` |
| `CoreAIProvider.modelSource` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRouting` |
| `CoreAIProvider.computeUnit` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRouting`, `CoreAIProviderTests.coreAIInitialization` |
| `CoreAIProvider.modelRuntime` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration` |
| `CoreAIProvider.predictedPeakMemoryBytes` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRouting` |
| `CoreAIProvider.default` | type.property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration` |
| `CoreAIProvider.isAvailable` | type.property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration` |
| `CoreAIProvider.init(model:computeUnit:capabilities:simulatedDelay:mockResponses:textGenerationAdapter:modelRuntime:predictedPeakMemoryBytes:)` | init | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `CoreAIHardeningTests.invalidOptionsFailClosed`, `CoreAIHardeningTests.streamRejectsToolsWithoutAdapter` (+8 more) |
| `CoreAIProvider.init(source:computeUnit:capabilities:simulatedDelay:mockResponses:textGenerationAdapter:modelRuntime:predictedPeakMemoryBytes:)` | init | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `CoreAIHardeningTests.contextWindowExceeded` (+4 more) |
| `CoreAIProvider.init(variant:computeUnit:simulatedDelay:)` | init | direct | `GapClosureOS27Tests.coreAIProviderConfiguration` |
| `CoreAIProvider.registerMockResponse(forPromptContaining:response:)` | method | direct | `CoreAIHardeningTests.invalidOptionsFailClosed`, `CoreAIProviderTests.coreAIGeneration`, `CoreAIProviderTests.coreAIStreaming` |
| `CoreAIProvider.inspectAsset()` | method | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `CoreAIProviderTests.unsupportedModelIdentifier` |
| `CoreAIProvider.prepare()` | method | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `CoreAIProviderTests.rejectsUncataloguedCoreAIAssetBeforePreparation` |
| `CoreAIProvider.unload()` | method | direct | `GapClosureOS27Tests.coreAIProviderConfiguration` |
| `CoreAIProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `CoreAIHardeningTests.invalidOptionsFailClosed` (+3 more) |
| `CoreAIProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `CoreAIHardeningTests.streamRejectsToolsWithoutAdapter` |

### `Providers/DeviceHardwareProfile.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ApplePlatformKind` | enum | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata`, `OnDeviceModelSelectorTests.classifiesVisionOS` |
| `ApplePlatformKind.iOS` | enum.case | direct | `GapClosurePlatformCatalogTests.hardwareProfile`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+2 more) |
| `ApplePlatformKind.iPadOS` | enum.case | direct | `GapClosurePlatformCatalogTests.hardwareProfile`, `OnDeviceModelSelectorTests.iPadOSPlatformRouting` |
| `ApplePlatformKind.macOS` | enum.case | direct | `GapClosurePlatformCatalogTests.adaptiveCandidateFromDescriptor`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata`, `GapClosurePlatformCatalogTests.gemmaResolveByBudget` (+8 more) |
| `ApplePlatformKind.visionOS` | enum.case | direct | `OnDeviceModelSelectorTests.classifiesVisionOS` |
| `HardwareMemoryTier` | enum | direct | `GapClosurePlatformCatalogTests.hardwareProfile` |
| `HardwareMemoryTier.ultraLight` | enum.case | direct | `GapClosurePlatformCatalogTests.hardwareProfile`, `OnDeviceModelSelectorTests.classifiesIPhone12Base`, `OnDeviceModelSelectorTests.ultraLightTierSizing` |
| `HardwareMemoryTier.balanced` | enum.case | direct | `GapClosurePlatformCatalogTests.hardwareProfile`, `OnDeviceModelSelectorTests.balancedTierSizing`, `OnDeviceModelSelectorTests.classifiesIPhone14Pro` |
| `HardwareMemoryTier.performance` | enum.case | direct | `GapClosurePlatformCatalogTests.hardwareProfile`, `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesVisionOS` (+2 more) |
| `DeviceHardwareProfile` | struct | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosurePlatformCatalogTests.gemmaResolveByBudget` (+14 more) |
| `DeviceHardwareProfile.platform` | property | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosurePlatformCatalogTests.hardwareProfile`, `OnDeviceModelSelectorTests.classifiesVisionOS` (+2 more) |
| `DeviceHardwareProfile.physicalMemoryBytes` | property | direct | `GapClosurePlatformCatalogTests.hardwareProfile` |
| `DeviceHardwareProfile.physicalMemoryGB` | property | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesIPhone12Base`, `OnDeviceModelSelectorTests.classifiesIPhone14Pro` (+1 more) |
| `DeviceHardwareProfile.appProcessMemoryLimitBytes` | property | direct | `GapClosurePlatformCatalogTests.hardwareProfile` |
| `DeviceHardwareProfile.appProcessMemoryLimitGB` | property | direct | `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `DeviceHardwareProfile.availableProcessMemoryBytes` | property | direct | `GapClosurePlatformCatalogTests.hardwareProfile` |
| `DeviceHardwareProfile.modelMemoryBudgetFraction` | property | direct | `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `DeviceHardwareProfile.safeModelMemoryBudgetBytes` | property | direct | `GapClosurePlatformCatalogTests.hardwareProfile`, `OnDeviceModelSelectorTests.keepsIPhone16LoadGateConsistentWithCatalogPreflight` |
| `DeviceHardwareProfile.safeModelMemoryBudgetMB` | property | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists`, `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `DeviceHardwareProfile.effectiveModelMemoryBudgetBytes(dynamicRecommendationBytes:profile:)` | type.method | direct | `OnDeviceModelSelectorTests.keepsIPhone16LoadGateConsistentWithCatalogPreflight` |
| `DeviceHardwareProfile.currentEffectiveModelMemoryBudgetBytes` | type.property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosurePlatformCatalogTests.hardwareProfile` |
| `DeviceHardwareProfile.processorCount` | property | direct | `GapClosurePlatformCatalogTests.hardwareProfile` |
| `DeviceHardwareProfile.memoryTier` | property | direct | `GapClosurePlatformCatalogTests.hardwareProfile`, `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesIPhone12Base` (+3 more) |
| `DeviceHardwareProfile.isAppleFoundationModelSupported` | property | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesIPhone12Base`, `OnDeviceModelSelectorTests.classifiesIPhone14Pro` |
| `DeviceHardwareProfile.isCoreAISupported` | property | direct | `GapClosurePlatformCatalogTests.hardwareProfile` |
| `DeviceHardwareProfile.init(platform:physicalMemoryBytes:appProcessMemoryLimitBytes:availableProcessMemoryBytes:modelMemoryBudgetFraction:processorCount:isAppleFoundationModelSupported:isCoreAISupported:)` | init | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `GapClosurePlatformCatalogTests.hardwareProfile`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` (+7 more) |
| `DeviceHardwareProfile.current` | type.property | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosurePlatformCatalogTests.hardwareProfile` |
| `DeviceHardwareProfile.iPhone12Base` | type.property | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` (+8 more) |
| `DeviceHardwareProfile.iPhone14Pro` | type.property | direct | `OnDeviceModelSelectorTests.classifiesIPhone14Pro`, `OnDeviceModelSelectorTests.processMemoryHeadroomBudget`, `OnDeviceModelSelectorTests.routesToMLXGemma4OnIPhone14Pro` |
| `DeviceHardwareProfile.iPhone15Pro` | type.property | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.generationWithAppleFoundationModel`, `OnDeviceModelSelectorTests.keepsIPhone16LoadGateConsistentWithCatalogPreflight` (+1 more) |
| `DeviceHardwareProfile.iPhone17Pro` | type.property | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` |
| `DeviceHardwareProfile.iPadEntry` | type.property | direct | `OnDeviceModelSelectorTests.iPadOSPlatformRouting` |
| `DeviceHardwareProfile.iPadProM2` | type.property | direct | `OnDeviceModelSelectorTests.iPadOSPlatformRouting` |
| `DeviceHardwareProfile.macIntelLegacy` | type.property | direct | `OnDeviceModelSelectorTests.macOSPlatformRouting` |
| `DeviceHardwareProfile.macAppleSilicon` | type.property | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderRouting`, `CoreAIProviderTests.staticFactoryMethods` (+3 more) |

### `Providers/FoundationModelsBridge.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `FoundationModelsBridge` | class | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `UnifiedAIProviderTests.foundationModelsBridgeFormatting` |
| `FoundationModelsBridge.describe(provider:)` | type.method | direct | `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` |
| `FoundationModelsBridge.formatTranscript(for:)` | type.method | direct | `UnifiedAIProviderTests.foundationModelsBridgeFormatting` |
| `FoundationModelsBridge.exportToolsSchema(from:)` | type.method | direct | `UnifiedAIProviderTests.foundationModelsBridgeFormatting` |

### `Providers/FoundationModelsRuntime.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `FoundationModelsRuntime` | struct | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed` |
| `FoundationModelsRuntime.init()` | init | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed` |
| `FoundationModelsRuntime.isAvailable` | property | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed` |
| `FoundationModelsRuntime.respond(systemInstructions:prompt:options:)` | method | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed` |
| `FoundationModelsRuntime.stream(systemInstructions:prompt:options:)` | method | direct | `GapClosureOS27Tests.foundationModelsRuntimeFailsClosed` |

### `Providers/GemmaModelCatalog.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OnDeviceOptimizationPreference` | enum | direct | `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `OnDeviceOptimizationPreference.adaptive` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues`, `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` (+15 more) |
| `OnDeviceOptimizationPreference.speedFirst` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosureOnDeviceTests.onDeviceStrategyValues`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+3 more) |
| `OnDeviceOptimizationPreference.balanced` | enum.case | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+2 more) |
| `OnDeviceOptimizationPreference.intelligenceFirst` | enum.case | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` (+5 more) |
| `GemmaVariant` | struct | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.name` | property | direct | `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.huggingFaceID` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` (+7 more) |
| `GemmaVariant.coreAIModelIdentifier` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.revision` | property | direct | `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.parameterCount` | property | direct | `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.quantization` | property | direct | `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.estimatedMemoryMB` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` (+5 more) |
| `GemmaVariant.minSystemRAMGB` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.maxContextTokens` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending` (+2 more) |
| `GemmaVariant.extraEOSTokens` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.init(name:huggingFaceID:coreAIModelIdentifier:revision:parameterCount:quantization:estimatedMemoryMB:minSystemRAMGB:maxContextTokens:extraEOSTokens:)` | init | direct | `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaVariant.asModelSource` | property | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending` (+1 more) |
| `GemmaVariant.asCoreAISource` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaModelCatalog` | enum | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` (+15 more) |
| `GemmaModelCatalog.gemma4_e2b_4bit` | type.property | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+4 more) |
| `GemmaModelCatalog.gemma4_e4b_4bit` | type.property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `GapClosurePlatformCatalogTests.gemmaResolveByBudget` (+1 more) |
| `GemmaModelCatalog.gemma4_4b_4bit` | type.property | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog`, `CoreAIProviderTests.staticFactoryMethods` (+1 more) |
| `GemmaModelCatalog.gemma4_9b_4bit` | type.property | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog`, `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` |
| `GemmaModelCatalog.gemma4_26b_a4b_4bit` | type.property | direct | `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaModelCatalog.defaultVariant` | type.property | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaModelCatalog.allVariants` | type.property | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `GapClosurePlatformCatalogTests.gemmaVariantAndCatalog` |
| `GemmaModelCatalog.resolve(for:preference:)` | type.method | direct | `GapClosurePlatformCatalogTests.gemmaResolveByBudget` |
| `GemmaModelCatalog.safeResolve(for:preference:)` | type.method | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists`, `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `GemmaModelCatalog.fits(_:on:)` | type.method | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` |
| `GemmaModelCatalog.resolve(for:preference:)` | type.method | direct | `OnDeviceModelSelectorTests.balancedTierSizing`, `OnDeviceModelSelectorTests.performanceTierSizing`, `OnDeviceModelSelectorTests.ultraLightTierSizing` |

### `Providers/GoogleGeminiProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GoogleGeminiProvider` | class | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.geminiFailures`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+2 more) |
| `GoogleGeminiProvider.id` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `ProvidersExtendedTests.testProviderConfigurations` |
| `GoogleGeminiProvider.capabilities` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `ProvidersExtendedTests.testProviderConfigurations` |
| `GoogleGeminiProvider.model` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete` |
| `GoogleGeminiProvider.baseURL` | property | direct | `GapClosureFirstPartyProviderTests.geminiConcrete` |
| `GoogleGeminiProvider.init(apiKey:model:capabilities:urlSession:baseURL:)` | init | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.geminiFailures`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+1 more) |
| `GoogleGeminiProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.geminiFailures` |
| `GoogleGeminiProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.geminiFailures` |

### `Providers/LLMProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ModelCapabilities` | struct | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` (+3 more) |
| `ModelCapabilities.supportsStreaming` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.ollamaConcrete` (+10 more) |
| `ModelCapabilities.supportsToolCalling` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints`, `CoreAIProviderTests.coreAIInitialization`, `MLXProviderTests.defaultModelConfiguration` (+3 more) |
| `ModelCapabilities.supportsVision` | property | direct | `GapClosureOnDeviceTests.providerValueTypes`, `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ModelCapabilities.supportsJSONSchema` | property | direct | `GapClosurePlatformCatalogTests.adaptiveBuiltInAndAppending`, `ArchonAgentCoverageTests.modelCapabilities` |
| `ModelCapabilities.maxContextTokens` | property | direct | `GapClosureOS27Tests.coreAIProviderConfiguration`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` (+4 more) |
| `ModelCapabilities.isOnDevice` | property | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+35 more) |
| `ModelCapabilities.init(supportsStreaming:supportsToolCalling:supportsVision:supportsJSONSchema:maxContextTokens:isOnDevice:)` | init | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.providerValueTypes`, `RealtimeSessionTests.framesWithoutVision` |
| `ModelCapabilities.appleFoundation` | type.property | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `AppleFoundationHardeningTests.usageTotalsNormalized` (+1 more) |
| `ModelCapabilities.privateCloudCompute` | type.property | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `ModelCapabilities.coreAI` | type.property | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` |
| `ModelCapabilities.mlxLocal` | type.property | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosurePlatformCatalogTests.adaptiveCandidateMetadata`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+1 more) |
| `ModelCapabilities.cloudStandard` | type.property | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+17 more) |
| `ModelCapabilities.withStreaming(_:)` | method | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `ArchonAgentCoverageTests.modelCapabilities` |
| `GenerationOptions` | struct | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+63 more) |
| `GenerationOptions.temperature` | property | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `GenerationOptions.topP` | property | direct | `GapClosureOnDeviceTests.providerValueTypes` |
| `GenerationOptions.maxTokens` | property | direct | `GapClosureOnDeviceTests.providerValueTypes` |
| `GenerationOptions.stopSequences` | property | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `GenerationOptions.responseFormatJSON` | property | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `GenerationOptions.init(temperature:topP:maxTokens:stopSequences:responseFormatJSON:)` | init | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+63 more) |
| `TokenUsage` | struct | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+30 more) |
| `TokenUsage.promptTokens` | property | direct | `AppleFoundationHardeningTests.usageTotalsNormalized` |
| `TokenUsage.completionTokens` | property | direct | `AppleFoundationHardeningTests.usageTotalsNormalized` |
| `TokenUsage.totalTokens` | property | direct | `GapClosurePlatformCatalogTests.pccErrors`, `AppleFoundationHardeningTests.usageTotalsNormalized`, `ArchonAgentCoverageTests.generationDefaults` (+12 more) |
| `TokenUsage.init(promptTokens:completionTokens:totalTokens:)` | init | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+30 more) |
| `ModelResponse` | struct | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+16 more) |
| `ModelResponse.text` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.ollamaConcrete` (+14 more) |
| `ModelResponse.toolCalls` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureFirstPartyProviderTests.ollamaConcrete` (+2 more) |
| `ModelResponse.finishReason` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureFirstPartyProviderTests.geminiConcrete`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime` (+7 more) |
| `ModelResponse.usage` | property | direct | `GapClosureFirstPartyProviderTests.anthropicConcrete`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime` (+7 more) |
| `ModelResponse.init(text:toolCalls:finishReason:usage:)` | init | direct | `GapClosureCloudProviderTests.azureOpenAIProviderConcrete`, `GapClosureCloudProviderTests.basetenProviderConcrete`, `GapClosureCloudProviderTests.bedrockProviderConcrete` (+16 more) |
| `ModelResponseChunk` | struct | direct | `GapClosureOnDeviceTests.providerValueTypes`, `AgentViewModelTests.testAgentViewModelLifecycle`, `ArchonAgentCoverageTests.generationDefaults` (+5 more) |
| `ModelResponseChunk.deltaText` | property | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.providerValueTypes` (+9 more) |
| `ModelResponseChunk.toolCallChunks` | property | direct | `GapClosureOnDeviceTests.providerValueTypes` |
| `ModelResponseChunk.isFinished` | property | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.providerValueTypes` (+5 more) |
| `ModelResponseChunk.init(deltaText:toolCallChunks:isFinished:)` | init | direct | `GapClosureOnDeviceTests.providerValueTypes`, `AgentViewModelTests.testAgentViewModelLifecycle`, `ArchonAgentCoverageTests.generationDefaults` (+5 more) |
| `LLMProvider` | protocol | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `LLMProvider.id` | property | direct | `GapClosureCoreTests.supervisorWorkers`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `CloudInferenceProvidersTests.bedrockEndpoint` (+18 more) |
| `LLMProvider.capabilities` | property | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets`, `CloudInferenceProvidersTests.fixedEndpoints`, `OpenAICompatibleStreamingTests.openRouterFactory` (+6 more) |
| `LLMProvider.generate(prompt:tools:options:)` | method | direct | `VerificationCloudProvidersTests.generateRoutesToVendorEndpoint`, `VerificationCloudProvidersTests.zeroCloudBlocksAllAdapters` |
| `LLMProvider.stream(prompt:tools:options:)` | method | direct | `VerificationCloudProvidersTests.streamRoutesToVendorEndpoint`, `VerificationCloudProvidersTests.zeroCloudBlocksAllAdapters` |
| `LocalRequestValidation` | enum | direct | `LocalRequestValidationTests.blankPromptsAreEmpty`, `LocalRequestValidationTests.estimateIsDeterministic`, `LocalRequestValidationTests.invalidOptionsReported` |
| `LocalRequestValidation.estimatedTokenCount(for:)` | type.method | direct | `LocalRequestValidationTests.estimateIsDeterministic` |
| `LocalRequestValidation.isEffectivelyEmpty(_:)` | type.method | direct | `LocalRequestValidationTests.blankPromptsAreEmpty` |
| `LocalRequestValidation.optionsProblem(_:)` | type.method | direct | `LocalRequestValidationTests.invalidOptionsReported` |
| `LLMProvider.generateStructuredOutput(prompt:responseSchema:)` | method | direct | `GapClosureOnDeviceTests.structuredOutputDecoding` |
| `LLMProvider.generate(prompt:)` | method | direct | `AppleFoundationHardeningTests.contextWindowExceededBeforeRuntime`, `AppleFoundationHardeningTests.usageTotalsNormalized`, `AppleFoundationHardeningTests.whitespacePromptFailsClosed` (+12 more) |
| `LLMProvider.stream(prompt:)` | method | direct | `AppleFoundationHardeningTests.streamRejectsOversizedPrompt`, `AppleFoundationHardeningTests.whitespacePromptFailsClosed`, `CoreAIHardeningTests.streamValidatesBeforeAdapter` (+5 more) |

### `Providers/LMStudioProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `LMStudioProvider` | class | direct | `GapClosureFirstPartyProviderTests.lmStudioConcrete`, `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults` (+4 more) |
| `LMStudioProvider.defaultBaseURL` | type.property | direct | `GapClosureFirstPartyProviderTests.lmStudioConcrete` |
| `LMStudioProvider.id` | property | direct | `GapClosureFirstPartyProviderTests.lmStudioConcrete`, `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults` |
| `LMStudioProvider.capabilities` | property | direct | `LMStudioProviderTests.defaults` |
| `LMStudioProvider.endpoint` | property | direct | `GapClosureFirstPartyProviderTests.lmStudioConcrete`, `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults` |
| `LMStudioProvider.model` | property | direct | `GapClosureFirstPartyProviderTests.lmStudioConcrete` |
| `LMStudioProvider.init(model:baseURL:apiKey:capabilities:urlSession:)` | init | direct | `GapClosureFirstPartyProviderTests.lmStudioConcrete`, `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults` (+3 more) |
| `LMStudioProvider.generate(prompt:tools:options:)` | method | direct | `LMStudioProviderTests.generatePostsChatCompletions`, `LMStudioProviderTests.zeroCloudAllowsLoopback`, `LMStudioProviderTests.zeroCloudRejectsNonLoopback` |
| `LMStudioProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.lmStudioConcrete` |

### `Providers/MLXLocalProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MLXModelSource` | enum | direct | `GapClosureOnDeviceTests.mlxSourceAndErrors`, `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `MLXModelSource.huggingFace(id:revision:)` | enum.case | direct | `GapClosureOnDeviceTests.mlxSourceAndErrors`, `GapClosureOnDeviceTests.onDeviceStrategyValues`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+9 more) |
| `MLXModelSource.localDirectory(_:)` | enum.case | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.mlxSourceAndErrors`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+2 more) |
| `MLXModelSource.isLocal` | property | direct | `GapClosureOnDeviceTests.mlxSourceAndErrors`, `MLXProviderTests.modelSourceConfiguration` |
| `MLXModelSource.identifier` | property | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.mlxSourceAndErrors`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` (+1 more) |
| `MLXLocalProviderError` | enum | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.mlxSourceAndErrors`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+6 more) |
| `MLXLocalProviderError.emptyPrompt` | enum.case | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.mlxSourceAndErrors`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+2 more) |
| `MLXLocalProviderError.memoryEstimateUnavailable` | enum.case | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.mlxSourceAndErrors`, `MLXProviderTests.rejectsUncataloguedSourceBeforeDownload` |
| `MLXLocalProviderError.insufficientMemory(predictedPeakBytes:availableBudgetBytes:)` | enum.case | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.mlxSourceAndErrors` |
| `MLXLocalProviderError.unavailableOnPlatform` | enum.case | direct | `GapClosureOnDeviceTests.mlxSourceAndErrors` |
| `MLXLocalProviderError.contextWindowExceeded(_:_:)` | enum.case | direct | `GapClosureOnDeviceTests.mlxSourceAndErrors`, `MLXHardeningTests.contextWindowExceeded` |
| `MLXLocalProviderError.invalidOptions(_:)` | enum.case | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.mlxSourceAndErrors`, `MLXHardeningTests.invalidOptionsFailClosed` |
| `MLXLocalProviderError.errorDescription` | property | direct | `GapClosureOnDeviceTests.mlxSourceAndErrors` |
| `MLXLocalProvider` | class | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `MLXHardeningTests.contextWindowExceeded` (+8 more) |
| `MLXLocalProvider.defaultModelID` | type.property | direct | `MLXProviderTests.defaultModelConfiguration` |
| `MLXLocalProvider.id` | property | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `MLXProviderTests.defaultModelConfiguration` |
| `MLXLocalProvider.capabilities` | property | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `MLXProviderTests.defaultModelConfiguration` |
| `MLXLocalProvider.source` | property | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `MLXProviderTests.defaultModelConfiguration` (+1 more) |
| `MLXLocalProvider.predictedPeakMemoryBytes` | property | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `MLXLocalProvider.init(variant:capabilities:)` | init | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` |
| `MLXLocalProvider.init(model:revision:capabilities:extraEOSTokens:)` | init | direct | `MLXHardeningTests.contextWindowExceeded`, `MLXHardeningTests.emptyPromptFirst`, `MLXHardeningTests.invalidOptionsFailClosed` (+6 more) |
| `MLXLocalProvider.init(localModelDirectory:capabilities:extraEOSTokens:predictedPeakMemoryBytes:)` | init | direct | `MLXProviderTests.modelSourceConfiguration` |
| `MLXLocalProvider.init(source:capabilities:extraEOSTokens:predictedPeakMemoryBytes:)` | init | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` |
| `MLXLocalProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `MLXHardeningTests.emptyPromptFirst`, `MLXHardeningTests.invalidOptionsFailClosed` (+2 more) |
| `MLXLocalProvider.prepare()` | method | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation`, `MLXProviderTests.rejectsUncataloguedSourceBeforeDownload` |
| `MLXLocalProvider.unload()` | method | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` |
| `MLXLocalProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureOnDeviceTests.mlxProviderConfigurationAndValidation` |
| `MLXModelRuntimeAdapter` | class | direct | `GapClosureOnDeviceTests.mlxRuntimeAdapterLifecycle`, `ModelRoutingTests.rejectsNonMLXArtifact` |
| `MLXModelRuntimeAdapter.init()` | init | direct | `GapClosureOnDeviceTests.mlxRuntimeAdapterLifecycle`, `ModelRoutingTests.rejectsNonMLXArtifact` |
| `MLXModelRuntimeAdapter.load(model:)` | method | direct | `ModelRoutingTests.rejectsNonMLXArtifact` |
| `MLXModelRuntimeAdapter.unload(model:)` | method | direct | `GapClosureOnDeviceTests.mlxRuntimeAdapterLifecycle` |
| `MLXModelRuntimeAdapter.provider(for:)` | method | direct | `GapClosureOnDeviceTests.mlxRuntimeAdapterLifecycle` |

### `Providers/OllamaProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OllamaProvider` | class | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureFirstPartyProviderTests.ollamaFailures`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+1 more) |
| `OllamaProvider.id` | property | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `ProvidersExtendedTests.testProviderConfigurations` |
| `OllamaProvider.capabilities` | property | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete` |
| `OllamaProvider.endpoint` | property | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `OllamaProvider.model` | property | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `OllamaProvider.init(model:endpoint:capabilities:urlSession:)` | init | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureFirstPartyProviderTests.ollamaFailures`, `ProvidersExtendedTests.testProviderConfigurations` |
| `OllamaProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureFirstPartyProviderTests.ollamaFailures` |
| `OllamaProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.ollamaConcrete`, `GapClosureFirstPartyProviderTests.ollamaFailures` |
| `MistralProvider` | class | direct | `GapClosureCloudProviderTests.mistralProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `OpenAICompatibleStreamingTests.mistralDefaults` (+2 more) |
| `MistralProvider.id` | property | direct | `GapClosureCloudProviderTests.mistralProviderConcrete`, `OpenAICompatibleStreamingTests.mistralDefaults` |
| `MistralProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.mistralProviderConcrete`, `OpenAICompatibleStreamingTests.mistralDefaults`, `OpenAICompatibleStreamingTests.streamingCapabilities` |
| `MistralProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.mistralProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `OpenAICompatibleStreamingTests.mistralDefaults` (+1 more) |
| `MistralProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.mistralProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud` |
| `MistralProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.mistralProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud` |
| `GrokProvider` | class | direct | `GapClosureCloudProviderTests.grokProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `OpenAICompatibleStreamingTests.streamingCapabilities` |
| `GrokProvider.id` | property | direct | `GapClosureCloudProviderTests.grokProviderConcrete` |
| `GrokProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.grokProviderConcrete`, `OpenAICompatibleStreamingTests.streamingCapabilities` |
| `GrokProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.grokProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `OpenAICompatibleStreamingTests.streamingCapabilities` |
| `GrokProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.grokProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud` |
| `GrokProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.grokProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud` |
| `OpenRouterProvider` | class | direct | `GapClosureCloudProviderTests.openRouterProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `OpenAICompatibleStreamingTests.openRouterDefaults` (+2 more) |
| `OpenRouterProvider.id` | property | direct | `GapClosureCloudProviderTests.openRouterProviderConcrete`, `OpenAICompatibleStreamingTests.openRouterDefaults` |
| `OpenRouterProvider.capabilities` | property | direct | `GapClosureCloudProviderTests.openRouterProviderConcrete`, `OpenAICompatibleStreamingTests.openRouterDefaults`, `OpenAICompatibleStreamingTests.streamingCapabilities` |
| `OpenRouterProvider.init(apiKey:model:urlSession:)` | init | direct | `GapClosureCloudProviderTests.openRouterProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `OpenAICompatibleStreamingTests.openRouterDefaults` (+1 more) |
| `OpenRouterProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.openRouterProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud` |
| `OpenRouterProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureCloudProviderTests.openRouterProviderConcrete`, `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud` |

### `Providers/OnDeviceProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OnDeviceBackend` | enum | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets`, `CoreAIProviderTests.onDeviceExplicitCoreAISource`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+3 more) |
| `OnDeviceBackend.appleFoundationModel` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+4 more) |
| `OnDeviceBackend.coreAI` | enum.case | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` (+4 more) |
| `OnDeviceBackend.mlx` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+5 more) |
| `OnDeviceBackend.unavailable` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+7 more) |
| `OnDeviceRuntimePreference` | enum | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues` |
| `OnDeviceRuntimePreference.auto` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues`, `OnDeviceModelSelectorTests.automaticRoutingKeepsMLXWithoutCoreAIArtifact` |
| `OnDeviceRuntimePreference.preferCoreAI` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+1 more) |
| `OnDeviceRuntimePreference.preferMLX` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosureOnDeviceTests.onDeviceStrategyValues`, `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` (+4 more) |
| `OnDeviceRuntimePreference.appleFoundationModelOnly` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosureOnDeviceTests.onDeviceStrategyValues`, `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `OnDeviceStrategy` | enum | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues` |
| `OnDeviceStrategy.adaptive(preference:runtime:)` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `GapClosureOnDeviceTests.onDeviceStrategyValues`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit` (+13 more) |
| `OnDeviceStrategy.gemma(_:runtime:)` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues`, `OnDeviceModelSelectorTests.explicitStrategyOverrides`, `OnDeviceRoutingHardeningTests.explicitGemmaRespectsAvailableHeadroom` (+1 more) |
| `OnDeviceStrategy.coreAI(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceStrategyValues` |
| `OnDeviceStrategy.explicitMLXSource(_:)` | enum.case | direct | `GapClosureOnDeviceTests.onDeviceStrategyValues`, `OnDeviceModelSelectorTests.explicitStrategyOverrides` |
| `OnDeviceProvider` | class | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+21 more) |
| `OnDeviceProvider.default` | type.property | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults` |
| `OnDeviceProvider.id` | property | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+9 more) |
| `OnDeviceProvider.capabilities` | property | direct | `CoreAIProviderTests.onDeviceRoutesToCoreAI`, `CoreAIProviderTests.staticFactoryMethods`, `OnDeviceModelSelectorTests.routesToAppleFoundationModelOnSupportedHardware` (+2 more) |
| `OnDeviceProvider.backend` | property | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+20 more) |
| `OnDeviceProvider.hardwareProfile` | property | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting`, `OnDeviceModelSelectorTests.iPadOSPlatformRouting` (+1 more) |
| `OnDeviceProvider.selectedModel` | property | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit` (+2 more) |
| `OnDeviceProvider.selectedGemmaVariant` | property | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+11 more) |
| `OnDeviceProvider.init()` | init | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults` |
| `OnDeviceProvider.init(appleFoundationModelAvailable:)` | init | direct | `OnDeviceProviderTests.selectsAppleFoundationModelWhenAvailable` |
| `OnDeviceProvider.init(strategy:hardwareProfile:appleFoundationModelAvailable:catalog:)` | init | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderRouting`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit` (+16 more) |
| `OnDeviceProvider.init(mlxModel:mlxRevision:appleFoundationModelAvailable:)` | init | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting` |
| `OnDeviceProvider.init(mlxSource:appleFoundationModelAvailable:)` | init | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting` |
| `OnDeviceProvider.init(coreAISource:appleFoundationModelAvailable:)` | init | direct | `CoreAIProviderTests.onDeviceExplicitCoreAISource` |
| `OnDeviceProvider.adaptive(preference:runtime:catalog:hardwareProfile:)` | type.method | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting` |
| `OnDeviceProvider.speedFirst()` | type.method | direct | `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.intelligenceFirst()` | type.method | direct | `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.gemma(_:runtime:hardwareProfile:)` | type.method | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting`, `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.coreAI(model:)` | type.method | direct | `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.coreAI(source:)` | type.method | direct | `GapClosureOS27Tests.coreAIRouting` |
| `OnDeviceProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderRouting` |
| `OnDeviceProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderRouting` |

### `Providers/OpenAIProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OpenAIProvider` | class | direct | `GapClosureFirstPartyProviderTests.openAIConcrete`, `GapClosureFirstPartyProviderTests.openAIHTTPFailure`, `GapClosureOnDeviceTests.builtInToolDefinitions` (+8 more) |
| `OpenAIProvider.id` | property | direct | `GapClosureFirstPartyProviderTests.openAIConcrete`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `ProvidersExtendedTests.testProviderConfigurations` |
| `OpenAIProvider.capabilities` | property | direct | `OpenAICompatibleStreamingTests.streamingCapabilities`, `ProvidersExtendedTests.testProviderConfigurations` |
| `OpenAIProvider.endpoint` | property | direct | `GapClosureFirstPartyProviderTests.openAIConcrete` |
| `OpenAIProvider.model` | property | direct | `GapClosureFirstPartyProviderTests.openAIConcrete` |
| `OpenAIProvider.init(apiKey:model:endpoint:capabilities:urlSession:authHeaderField:authValuePrefix:localServerName:)` | init | direct | `GapClosureFirstPartyProviderTests.openAIConcrete`, `GapClosureFirstPartyProviderTests.openAIHTTPFailure`, `GapClosureOnDeviceTests.unifiedFactoryTargets` (+3 more) |
| `OpenAIProvider.generate(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.openAIHTTPFailure` |
| `OpenAIProvider.stream(prompt:tools:options:)` | method | direct | `GapClosureFirstPartyProviderTests.openAIHTTPFailure` |

### `Providers/PrivateCloudComputeProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `PrivateCloudComputeError` | enum | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.applePCCRuntimeRejectsEmptyPrompts`, `GapClosurePlatformCatalogTests.pccErrors` (+1 more) |
| `PrivateCloudComputeError.serviceUnavailable` | enum.case | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.pccErrors` |
| `PrivateCloudComputeError.cryptographicVerificationFailed(_:)` | enum.case | direct | `GapClosurePlatformCatalogTests.pccErrors` |
| `PrivateCloudComputeError.contextWindowExceeded` | enum.case | direct | `GapClosurePlatformCatalogTests.pccErrors` |
| `PrivateCloudComputeError.networkError(_:)` | enum.case | direct | `GapClosurePlatformCatalogTests.pccErrors`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeError.emptyPrompt` | enum.case | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeRejectsEmptyPrompts`, `GapClosurePlatformCatalogTests.pccErrors`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeError.toolCallingUnsupported` | enum.case | direct | `GapClosurePlatformCatalogTests.pccErrors`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeError.errorDescription` | property | direct | `GapClosurePlatformCatalogTests.pccErrors` |
| `PrivateCloudComputeRuntimeResponse` | struct | direct | `GapClosurePlatformCatalogTests.pccErrors`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeRuntimeResponse.text` | property | direct | `GapClosurePlatformCatalogTests.pccErrors` |
| `PrivateCloudComputeRuntimeResponse.usage` | property | direct | `GapClosurePlatformCatalogTests.pccErrors` |
| `PrivateCloudComputeRuntimeResponse.init(text:usage:)` | init | direct | `GapClosurePlatformCatalogTests.pccErrors`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeRuntime` | protocol | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeRuntime.isAvailable` | property | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeRuntime.respond(systemInstructions:prompt:options:)` | method | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeRuntime.stream(systemInstructions:prompt:options:)` | method | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `ApplePrivateCloudComputeRuntime` | struct | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.applePCCRuntimeRejectsEmptyPrompts` |
| `ApplePrivateCloudComputeRuntime.init()` | init | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.applePCCRuntimeRejectsEmptyPrompts` |
| `ApplePrivateCloudComputeRuntime.isAvailable` | property | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability` |
| `ApplePrivateCloudComputeRuntime.respond(systemInstructions:prompt:options:)` | method | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.applePCCRuntimeRejectsEmptyPrompts` |
| `ApplePrivateCloudComputeRuntime.stream(systemInstructions:prompt:options:)` | method | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.applePCCRuntimeRejectsEmptyPrompts` |
| `PrivateCloudComputeProvider` | class | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime`, `UnifiedAIProviderTests.privateCloudComputeGeneration` |
| `PrivateCloudComputeProvider.id` | property | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeProvider.capabilities` | property | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeProvider.default` | type.property | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeProvider.isAvailable` | type.property | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability` |
| `PrivateCloudComputeProvider.init(id:capabilities:simulatedDelay:mockResponses:runtime:)` | init | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime`, `UnifiedAIProviderTests.privateCloudComputeGeneration` |
| `PrivateCloudComputeProvider.registerMockResponse(forPromptContaining:response:)` | method | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime`, `UnifiedAIProviderTests.privateCloudComputeGeneration` |
| `PrivateCloudComputeProvider.generate(prompt:tools:options:)` | method | direct | `GapClosurePlatformCatalogTests.applePCCRuntimeAvailability`, `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |
| `PrivateCloudComputeProvider.stream(prompt:tools:options:)` | method | direct | `GapClosurePlatformCatalogTests.pccProviderWithRuntime` |

### `Providers/UnifiedAIProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ArchonAIModel` | enum | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAIModel.appleFoundationModel(id:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesAppleFoundation` |
| `ArchonAIModel.privateCloudCompute(id:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesPrivateCloudCompute` |
| `ArchonAIModel.coreAI(variant:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCoreAI` |
| `ArchonAIModel.coreAISource(_:)` | enum.case | direct | `GapClosureOS27Tests.coreAIRouting` |
| `ArchonAIModel.mlx(variant:)` | enum.case | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets`, `UnifiedAIProviderTests.resolvesMLX` |
| `ArchonAIModel.mlxSource(_:)` | enum.case | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAIModel.adaptive(preference:runtime:)` | enum.case | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAIModel.gemini(apiKey:model:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCloudProviders` |
| `ArchonAIModel.claude(apiKey:model:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCloudProviders` |
| `ArchonAIModel.openAI(apiKey:model:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCloudProviders` |
| `ArchonAIModel.mistral(apiKey:model:)` | enum.case | direct | `OpenAICompatibleStreamingTests.mistralFactory` |
| `ArchonAIModel.openrouter(apiKey:model:)` | enum.case | direct | `OpenAICompatibleStreamingTests.openRouterFactory` |
| `ArchonAIModel.cerebras(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.sambaNova(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.groq(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.azure(apiKey:resource:deployment:model:apiVersion:)` | enum.case | direct | `CloudInferenceProvidersTests.azureEndpoint` |
| `ArchonAIModel.deepInfraTurbo(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.deepInfraTiers` |
| `ArchonAIModel.crusoe(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.nebius(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.baseten(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.vertex(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.vertexEndpoint` |
| `ArchonAIModel.parasail(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.bedrock(apiKey:model:region:)` | enum.case | direct | `CloudInferenceProvidersTests.bedrockEndpoint`, `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.together(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.scaleway(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.novita(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.deepInfra(apiKey:model:)` | enum.case | direct | `CloudInferenceProvidersTests.deepInfraTiers`, `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAIModel.coreWeave(apiKey:model:endpoint:)` | enum.case | direct | `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `ArchonAIModel.cloudflare(apiKey:accountID:model:)` | enum.case | direct | `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `ArchonAIModel.ollama(endpoint:model:)` | enum.case | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAIModel.lmStudio(baseURL:model:apiKey:)` | enum.case | direct | `LMStudioProviderTests.factoryCoverage` |
| `ArchonAIModel.custom(_:)` | enum.case | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAI` | enum | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `GapClosureOnDeviceTests.onDeviceProviderRouting` (+17 more) |
| `ArchonAI.model(_:)` | type.method | direct | `GapClosureOS27Tests.coreAIRouting`, `GapClosureOnDeviceTests.unifiedFactoryTargets`, `CloudInferenceProvidersTests.azureEndpoint` (+14 more) |
| `ArchonAI.auto` | type.property | direct | `GapClosureOnDeviceTests.onDeviceProviderDefaults`, `UnifiedAIProviderTests.factoryShortcuts` |
| `ArchonAI.adaptive(preference:runtime:catalog:hardwareProfile:)` | type.method | direct | `GapClosureOnDeviceTests.onDeviceProviderRouting` |
| `ArchonAI.appleFoundation` | type.property | direct | `UnifiedAIProviderTests.factoryShortcuts` |
| `ArchonAI.privateCloudCompute` | type.property | direct | `UnifiedAIProviderTests.factoryShortcuts` |
| `ArchonAI.coreAI(variant:computeUnit:)` | type.method | direct | `GapClosureOS27Tests.coreAIRouting` |
| `ArchonAI.mlx(variant:)` | type.method | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAI.gemini(apiKey:model:)` | type.method | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAI.claude(apiKey:model:)` | type.method | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAI.openAI(apiKey:model:)` | type.method | direct | `GapClosureOnDeviceTests.unifiedFactoryTargets` |
| `ArchonAI.mistral(apiKey:model:)` | type.method | direct | `OpenAICompatibleStreamingTests.mistralFactory` |
| `ArchonAI.openrouter(apiKey:model:)` | type.method | direct | `OpenAICompatibleStreamingTests.openRouterFactory` |
| `ArchonAI.lmStudio(model:baseURL:apiKey:)` | type.method | direct | `LMStudioProviderTests.factoryCoverage` |
| `ArchonAI.cerebras(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.sambaNova(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.groq(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.azure(apiKey:resource:deployment:model:apiVersion:)` | type.method | direct | `CloudInferenceProvidersTests.azureEndpoint` |
| `ArchonAI.deepInfra(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.crusoe(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.nebius(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.baseten(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.vertex(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.vertexEndpoint` |
| `ArchonAI.parasail(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.bedrock(apiKey:model:region:)` | type.method | direct | `CloudInferenceProvidersTests.bedrockEndpoint` |
| `ArchonAI.together(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.scaleway(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.novita(apiKey:model:)` | type.method | direct | `CloudInferenceProvidersTests.factoryCoverage` |
| `ArchonAI.coreWeave(apiKey:model:endpoint:)` | type.method | direct | `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `ArchonAI.cloudflare(apiKey:accountID:model:)` | type.method | direct | `CloudInferenceProvidersTests.cloudflareEndpoint` |

### `Realtime/RealtimeMedia.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `RealtimeError` | enum | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession`, `GapClosurePlatformCatalogTests.speechProtocolExistentials`, `RealtimeSessionTests.inputBounds` (+5 more) |
| `RealtimeError.sessionNotStarted` | enum.case | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession`, `GapClosurePlatformCatalogTests.speechProtocolExistentials`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` (+1 more) |
| `RealtimeError.sessionAlreadyStarted` | enum.case | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession`, `GapClosurePlatformCatalogTests.speechProtocolExistentials`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` (+1 more) |
| `RealtimeError.invalidPolicy(reason:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle`, `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeError.inputRejected(reason:)` | enum.case | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeError.speechUnavailable(reason:)` | enum.case | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeError.generationFailed(reason:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeError.errorDescription` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeFrameSource` | enum | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeFrameSource.camera` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrameSource.screen` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrameSource.image` | enum.case | direct | `RealtimeSessionTests.inputBounds`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` (+1 more) |
| `RealtimeFrame` | struct | direct | `RealtimeSessionTests.inputBounds`, `VerificationRealtimeSandboxMacroTests.realtimeFrame`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeFrame.maximumBytes` | type.property | direct | `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrame.id` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrame.source` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrame.mimeType` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrame.imageData` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrame.capturedAt` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrame.init(id:source:mimeType:imageData:capturedAt:)` | init | direct | `RealtimeSessionTests.inputBounds`, `VerificationRealtimeSandboxMacroTests.realtimeFrame`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeInput` | enum | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeInput.text(_:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeInput.audio(samples:sampleRate:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeInput.frame(_:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeFrame` |

### `Realtime/RealtimeSession.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `RealtimeSessionState` | enum | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSessionState.idle` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeSessionState.listening` | enum.case | direct | `RealtimeSessionTests.textTurn`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSessionState.thinking` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSessionState.speaking` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeInterruptionReason` | enum | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeInterruptionReason.userSpeech` | enum.case | direct | `RealtimeSessionTests.speechBargeIn`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeInterruptionReason.userText` | enum.case | direct | `RealtimeSessionTests.textBargeIn`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeInterruptionReason.stopped` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent` | enum | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.stateChanged(_:)` | enum.case | direct | `RealtimeSessionTests.textTurn`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeEvent.speechStarted` | enum.case | direct | `RealtimeSessionTests.spokenTurn` |
| `RealtimeEvent.partialTranscript(_:)` | enum.case | direct | `RealtimeSessionTests.livePartials`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.finalTranscript(_:)` | enum.case | direct | `RealtimeSessionTests.spokenTurn`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.responseChunk(_:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.responseCompleted(_:interrupted:)` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `RealtimeSessionTests.spokenTurn` (+3 more) |
| `RealtimeEvent.interrupted(_:)` | enum.case | direct | `RealtimeSessionTests.speechBargeIn`, `RealtimeSessionTests.textBargeIn`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.frameBuffered(source:buffered:)` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider` |
| `RealtimeEvent.frameDropped(reason:)` | enum.case | direct | `RealtimeSessionTests.frameBufferBound`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeSession` | class | direct | `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.events` | property | direct | `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.init(provider:recognizer:synthesizer:policy:tools:options:systemPrompt:)` | init | direct | `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.start()` | method | direct | `RealtimeSessionTests.frameBufferBound`, `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision` (+7 more) |
| `RealtimeSession.stop()` | method | direct | `RealtimeSessionTests.inputBounds`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.sendText(_:)` | method | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `RealtimeSessionTests.inputBounds` (+4 more) |
| `RealtimeSession.ingestAudio(samples:sampleRate:)` | method | direct | `RealtimeSessionTests.inputBounds`, `RealtimeSessionTests.speechBargeIn`, `RealtimeSessionTests.spokenTurn` (+1 more) |
| `RealtimeSession.ingestFrame(_:)` | method | direct | `RealtimeSessionTests.frameBufferBound`, `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision` (+2 more) |
| `RealtimeSession.transcript()` | method | direct | `RealtimeSessionTests.textBargeIn`, `RealtimeSessionTests.textTurn`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |

### `Realtime/RealtimeSpeech.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `PartialTranscript` | struct | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `PartialTranscript.text` | property | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `PartialTranscript.isFinal` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `PartialTranscript.init(text:isFinal:)` | init | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `StreamingSpeechRecognizer` | protocol | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `StreamingSpeechRecognizer.id` | property | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `StreamingSpeechRecognizer.supportsOnDevice` | property | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `StreamingSpeechRecognizer.begin()` | method | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `StreamingSpeechRecognizer.append(samples:sampleRate:)` | method | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `StreamingSpeechRecognizer.end()` | method | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `SpeechSynthesizer` | protocol | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `SpeechSynthesizer.id` | property | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `SpeechSynthesizer.speak(text:)` | method | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `SpeechSynthesizer.stop()` | method | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `SpeechSynthesizer.isSpeaking` | property | direct | `GapClosurePlatformCatalogTests.speechProtocolExistentials` |
| `AppleSpeechSynthesizer` | class | direct | `GapClosurePlatformCatalogTests.appleSynthesizerIdle` |
| `AppleSpeechSynthesizer.id` | property | direct | `GapClosurePlatformCatalogTests.appleSynthesizerIdle` |
| `AppleSpeechSynthesizer.init()` | init | direct | `GapClosurePlatformCatalogTests.appleSynthesizerIdle` |
| `AppleSpeechSynthesizer.speak(text:)` | method | direct | `GapClosurePlatformCatalogTests.appleSynthesizerIdle` |
| `AppleSpeechSynthesizer.stop()` | method | direct | `GapClosurePlatformCatalogTests.appleSynthesizerIdle` |
| `AppleSpeechSynthesizer.isSpeaking` | property | direct | `GapClosurePlatformCatalogTests.appleSynthesizerIdle` |
| `AppleSpeechRecognizer` | class | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession` |
| `AppleSpeechRecognizer.id` | property | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession` |
| `AppleSpeechRecognizer.supportsOnDevice` | property | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession` |
| `AppleSpeechRecognizer.init(locale:)` | init | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession` |
| `AppleSpeechRecognizer.begin()` | method | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession` |
| `AppleSpeechRecognizer.append(samples:sampleRate:)` | method | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession` |
| `AppleSpeechRecognizer.end()` | method | direct | `GapClosurePlatformCatalogTests.appleRecognizerWithoutSession` |

### `Realtime/RealtimeTurnPolicy.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `RealtimeTurnPolicy` | struct | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `RealtimeSessionTests.frameBufferBound`, `RealtimeSessionTests.policyValidation` (+5 more) |
| `RealtimeTurnPolicy.sampleRate` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.vadEnergyThreshold` | property | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.minSpeechMs` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.silenceHangoverMs` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.maxUtteranceSeconds` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.bargeInEnabled` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.speakResponsesAloud` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.maxBufferedFrames` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.init(sampleRate:vadEnergyThreshold:minSpeechMs:silenceHangoverMs:maxUtteranceSeconds:bargeInEnabled:speakResponsesAloud:maxBufferedFrames:)` | init | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `RealtimeSessionTests.frameBufferBound`, `RealtimeSessionTests.policyValidation` (+5 more) |
| `RealtimeTurnPolicy.validated()` | method | direct | `RealtimeSessionTests.policyValidation`, `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |

### `Realtime/VoiceActivityDetector.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `VoiceActivityEvent` | enum | direct | `RealtimeSessionTests.vadMaxUtterance` |
| `VoiceActivityEvent.speechStarted` | enum.case | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityEvent.speechEnded(utteranceMs:)` | enum.case | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector` | struct | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector.init(policy:chunkMs:)` | init | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector.rms(_:)` | type.method | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState` |
| `VoiceActivityDetector.ingest(samples:chunkMs:)` | method | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState`, `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector.isInSpeech` | property | direct | `GapClosureOnDeviceTests.voiceActivityEnergyAndState` |

### `Security/ZeroCloudMode.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ZeroCloudMode` | struct | direct | `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `GapClosureFirstPartyProviderTests.anthropicFailures`, `GapClosureFirstPartyProviderTests.geminiFailures` (+9 more) |
| `ZeroCloudMode.isEnabled` | type.property | direct | `ProvidersExtendedTests.testZeroCloudModeToggles`, `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `ZeroCloudMode.withEnabled(_:)` | type.method | direct | `GapClosureCloudProviderTests.wrappersBlockedByZeroCloud`, `GapClosureFirstPartyProviderTests.anthropicFailures`, `GapClosureFirstPartyProviderTests.geminiFailures` (+9 more) |
| `ZeroCloudMode.ensureAllowed(provider:)` | type.method | direct | `ProvidersExtendedTests.testZeroCloudModeToggles`, `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `ZeroCloudMode.ensureLoopbackServerAllowed(_:provider:)` | type.method | direct | `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `ZeroCloudMode.ensureOllamaEndpointAllowed(_:)` | type.method | direct | `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `KeychainStorage` | struct | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.init(service:)` | init | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.save(key:value:)` | method | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.get(key:)` | method | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.delete(key:)` | method | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `PIISanitizer` | struct | direct | `SecurityGuardrailsTests.testPIISanitizer`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `PIISanitizer.init()` | init | direct | `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `PIISanitizer.sanitize(text:)` | type.method | direct | `SecurityGuardrailsTests.testPIISanitizer` |
| `PIISanitizer.sanitize(prompt:)` | type.method | direct | `VerificationPersistencePolicyTests.piiSanitizerPrompt` |

### `SwiftUI/AgentChatView.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentChatView` | struct | direct | `GapClosureSwiftUITests.agentChatViewRenders` |
| `AgentChatView.viewModel` | property | direct | `GapClosureSwiftUITests.agentChatViewRenders` |
| `AgentChatView.init(viewModel:)` | init | direct | `GapClosureSwiftUITests.agentChatViewRenders` |
| `AgentChatView.body` | property | direct | `GapClosureSwiftUITests.agentChatViewRenders` |
| `InterruptApprovalBanner` | struct | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `InterruptApprovalBanner.interrupt` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `InterruptApprovalBanner.onApprove` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `InterruptApprovalBanner.onReject` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `InterruptApprovalBanner.init(interrupt:onApprove:onReject:)` | init | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `InterruptApprovalBanner.body` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `TimeTravelInspectorView` | struct | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `TimeTravelInspectorView.checkpoints` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `TimeTravelInspectorView.onSelect` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `TimeTravelInspectorView.init(checkpoints:onSelect:)` | init | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |
| `TimeTravelInspectorView.body` | property | direct | `GapClosureSwiftUITests.approvalBannerAndInspector` |

### `SwiftUI/AgentViewModel.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentViewModel` | class | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders`, `AgentViewModelTests.testAgentViewModelLifecycle` (+1 more) |
| `AgentViewModel.state` | property | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle`, `AgentViewModelTests.testAgentViewModelLifecycle`, `AgentViewModelTests.testAgentViewModelResume` |
| `AgentViewModel.messages` | property | direct | `GapClosureSwiftUITests.agentChatViewRenders`, `AgentViewModelTests.testAgentViewModelLifecycle` |
| `AgentViewModel.currentNodeId` | property | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle` |
| `AgentViewModel.isExecuting` | property | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders`, `AgentViewModelTests.testAgentViewModelLifecycle` (+1 more) |
| `AgentViewModel.pendingInterrupt` | property | direct | `GapClosureSwiftUITests.agentChatViewRenders`, `AgentViewModelTests.testAgentViewModelResume` |
| `AgentViewModel.checkpoints` | property | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle` |
| `AgentViewModel.executionLog` | property | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle`, `AgentViewModelTests.testAgentViewModelLifecycle`, `AgentViewModelTests.testAgentViewModelResume` |
| `AgentViewModel.activeStreamingText` | property | direct | `AgentViewModelTests.testAgentViewModelLifecycle` |
| `AgentViewModel.threadId` | property | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle` |
| `AgentViewModel.init(graph:initialState:threadId:)` | init | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle`, `GapClosureSwiftUITests.agentChatViewRenders`, `AgentViewModelTests.testAgentViewModelLifecycle` (+1 more) |
| `AgentViewModel.start(with:)` | method | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle`, `AgentViewModelTests.testAgentViewModelLifecycle`, `AgentViewModelTests.testAgentViewModelResume` |
| `AgentViewModel.resume(approved:updatedState:)` | method | direct | `AgentViewModelTests.testAgentViewModelResume` |
| `AgentViewModel.cancel()` | method | direct | `GapClosureOnDeviceTests.agentViewModelLifecycle` |

### `Tools/ArchonEcosystemCapabilities.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolRegistry.registerAllEcosystemCapabilities(memoryTools:sandboxTools:searchTools:applePlatformTools:utilityTools:)` | method | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `EcosystemIntegrationTests.testRegistryEcosystemCapabilities` |
| `ToolRegistry.registerMemoryCapabilities(searchTool:storeTool:coreMemoryTool:)` | method | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration` |
| `ToolRegistry.registerSandboxCapabilities(renderTool:patchTool:inspectDOMTool:)` | method | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration` |
| `ToolRegistry.registerSearchCapabilities(searchTool:contentsTool:researchTool:)` | method | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration` |
| `ToolRegistry.registerApplePlatformCapabilities(services:)` | method | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration` |

### `Tools/Builtin/ApplePlatform/ApplePlatformAccessProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CalendarServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.nativeCalendarValidation`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `CalendarServiceProtocol.listEvents(startDate:endDate:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeCalendarValidation`, `VerificationApplePlatformServicesTests.unavailableBundle` (+1 more) |
| `CalendarServiceProtocol.createEvent(title:startDate:endDate:location:notes:)` | method | direct | `VerificationApplePlatformServicesTests.nativeCalendarValidation`, `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `CalendarServiceProtocol.findFreeSlots(startDate:endDate:slotDurationMinutes:)` | method | direct | `VerificationApplePlatformServicesTests.nativeCalendarValidation`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `RemindersServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `RemindersServiceProtocol.listReminders(completed:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `RemindersServiceProtocol.createReminder(title:dueDate:priority:notes:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `RemindersServiceProtocol.completeReminder(title:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `NotesServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `NotesServiceProtocol.searchNotes(query:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed`, `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `NotesServiceProtocol.createNote(title:body:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `NotesServiceProtocol.readNote(title:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `ContactsServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `ContactsServiceProtocol.searchContacts(query:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `ContactsServiceProtocol.getContactDetails(name:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeValidation`, `VerificationApplePlatformServicesTests.unavailableBundle` (+1 more) |
| `MailServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `MailServiceProtocol.draftEmail(recipient:subject:body:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `MailServiceProtocol.searchMail(query:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeFailClosed`, `VerificationApplePlatformServicesTests.unavailableBundle` (+1 more) |
| `FilesServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `FilesServiceProtocol.readFile(path:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.unavailableBundle` (+1 more) |
| `FilesServiceProtocol.writeFile(path:content:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `FilesServiceProtocol.listDirectory(path:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `FilesServiceProtocol.fileMetadata(path:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `MapsServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `MapsServiceProtocol.searchPlaces(query:near:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeValidation`, `VerificationApplePlatformServicesTests.unavailableBundle` (+1 more) |
| `MapsServiceProtocol.calculateDistance(from:to:)` | method | direct | `VerificationApplePlatformServicesTests.nativeValidation`, `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `SystemControlServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `SystemControlServiceProtocol.getBatteryStatus()` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeFailClosed`, `VerificationApplePlatformServicesTests.unavailableBundle` (+1 more) |
| `SystemControlServiceProtocol.getClipboard()` | method | direct | `VerificationApplePlatformServicesTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `SystemControlServiceProtocol.setClipboard(text:)` | method | direct | `VerificationApplePlatformServicesTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `SystemControlServiceProtocol.setTimer(durationSeconds:label:)` | method | direct | `VerificationApplePlatformServicesTests.unavailableBundle`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `ApplePlatformAccessProvider` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.calendar` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.reminders` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.notes` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.contacts` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.mail` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.files` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.maps` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformAccessProvider.systemControl` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `ApplePlatformServiceError` | enum | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess`, `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed`, `ApplePlatformToolsTests.nativeAdaptersValidateRequests` (+1 more) |
| `ApplePlatformServiceError.unavailable(service:capability:)` | enum.case | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed`, `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `ApplePlatformServiceError.permissionDenied(service:)` | enum.case | direct | `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `ApplePlatformServiceError.invalidRequest(service:reason:)` | enum.case | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess`, `ApplePlatformToolsTests.nativeAdaptersValidateRequests`, `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `ApplePlatformServiceError.errorDescription` | property | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed`, `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `UnavailableApplePlatformService` | class | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.init()` | init | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed`, `VerificationApplePlatformServicesTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.listEvents(startDate:endDate:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.createEvent(title:startDate:endDate:location:notes:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.findFreeSlots(startDate:endDate:slotDurationMinutes:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.listReminders(completed:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.createReminder(title:dueDate:priority:notes:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.completeReminder(title:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.searchNotes(query:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.createNote(title:body:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.readNote(title:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.searchContacts(query:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.getContactDetails(name:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.draftEmail(recipient:subject:body:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.searchMail(query:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.readFile(path:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.writeFile(path:content:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.listDirectory(path:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.fileMetadata(path:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.searchPlaces(query:near:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.calculateDistance(from:to:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.getBatteryStatus()` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.getClipboard()` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.setClipboard(text:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.setTimer(durationSeconds:label:)` | method | direct | `GapClosurePlatformCatalogTests.unavailableServiceFailsClosed` |
| `UnavailableApplePlatformServices` | struct | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.calendar` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.reminders` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.notes` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.contacts` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.mail` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.files` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.maps` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.systemControl` | property | direct | `VerificationApplePlatformServicesTests.unavailableBundle` |
| `UnavailableApplePlatformServices.init()` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `VerificationApplePlatformServicesTests.unavailableBundle` |
| `MockApplePlatformServices` | class | direct | `ApplePlatformToolsTests.calendarToolOperations`, `ApplePlatformToolsTests.contactsAndMailTools`, `ApplePlatformToolsTests.filesMapsSystemTools` (+3 more) |
| `MockApplePlatformServices.calendar` | property | direct | `ApplePlatformToolsTests.calendarToolOperations` |
| `MockApplePlatformServices.reminders` | property | direct | `ApplePlatformToolsTests.remindersToolOperations` |
| `MockApplePlatformServices.notes` | property | direct | `ApplePlatformToolsTests.notesToolOperations` |
| `MockApplePlatformServices.contacts` | property | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `MockApplePlatformServices.mail` | property | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `MockApplePlatformServices.files` | property | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MockApplePlatformServices.maps` | property | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MockApplePlatformServices.systemControl` | property | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MockApplePlatformServices.init(events:reminderItems:noteItems:contactItems:mailItems:fileStorage:mockPlaces:batteryLevel:)` | init | direct | `ApplePlatformToolsTests.calendarToolOperations`, `ApplePlatformToolsTests.contactsAndMailTools`, `ApplePlatformToolsTests.filesMapsSystemTools` (+3 more) |
| `MockCalendarService` | class | direct | `VerificationApplePlatformServicesTests.mockCalendar` |
| `MockCalendarService.init(events:)` | init | direct | `VerificationApplePlatformServicesTests.mockCalendar` |
| `MockCalendarService.listEvents(startDate:endDate:)` | method | direct | `VerificationApplePlatformServicesTests.mockCalendar` |
| `MockCalendarService.createEvent(title:startDate:endDate:location:notes:)` | method | direct | `VerificationApplePlatformServicesTests.mockCalendar` |
| `MockCalendarService.findFreeSlots(startDate:endDate:slotDurationMinutes:)` | method | direct | `VerificationApplePlatformServicesTests.mockCalendar` |
| `MockRemindersService` | class | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockReminders` |
| `MockRemindersService.init(reminders:)` | init | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockReminders` |
| `MockRemindersService.listReminders(completed:)` | method | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockReminders` |
| `MockRemindersService.createReminder(title:dueDate:priority:notes:)` | method | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockReminders` |
| `MockRemindersService.completeReminder(title:)` | method | direct | `VerificationApplePlatformServicesTests.mockReminders` |
| `MockNotesService` | class | direct | `VerificationApplePlatformServicesTests.mockNotes` |
| `MockNotesService.init(notes:)` | init | direct | `VerificationApplePlatformServicesTests.mockNotes` |
| `MockNotesService.searchNotes(query:)` | method | direct | `VerificationApplePlatformServicesTests.mockNotes` |
| `MockNotesService.createNote(title:body:)` | method | direct | `VerificationApplePlatformServicesTests.mockNotes` |
| `MockNotesService.readNote(title:)` | method | direct | `VerificationApplePlatformServicesTests.mockNotes` |
| `MockContactsService` | class | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockContactsService.init(contacts:)` | init | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockContactsService.searchContacts(query:)` | method | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockContactsService.getContactDetails(name:)` | method | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockMailService` | class | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockMailService.init(mails:)` | init | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockMailService.draftEmail(recipient:subject:body:)` | method | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockMailService.searchMail(query:)` | method | direct | `VerificationApplePlatformServicesTests.mockContactsAndMail` |
| `MockFilesService` | class | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockFiles` |
| `MockFilesService.init(storage:)` | init | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockFiles` |
| `MockFilesService.readFile(path:)` | method | direct | `VerificationApplePlatformServicesTests.mockFiles` |
| `MockFilesService.writeFile(path:content:)` | method | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockFiles` |
| `MockFilesService.listDirectory(path:)` | method | direct | `VerificationApplePlatformServicesTests.mockConcurrency`, `VerificationApplePlatformServicesTests.mockFiles` |
| `MockFilesService.fileMetadata(path:)` | method | direct | `VerificationApplePlatformServicesTests.mockFiles` |
| `MockMapsService` | class | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockMapsService.init(places:)` | init | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockMapsService.searchPlaces(query:near:)` | method | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockMapsService.calculateDistance(from:to:)` | method | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockSystemControlService` | class | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockSystemControlService.init(batteryStatus:)` | init | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockSystemControlService.getBatteryStatus()` | method | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockSystemControlService.getClipboard()` | method | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockSystemControlService.setClipboard(text:)` | method | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `MockSystemControlService.setTimer(durationSeconds:label:)` | method | direct | `VerificationApplePlatformServicesTests.mockMapsAndSystem` |
| `NativeApplePlatformServices` | class | direct | `VerificationApplePlatformServicesTests.nativeCalendarValidation`, `VerificationApplePlatformServicesTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.nativeFailClosed` (+2 more) |
| `NativeApplePlatformServices.calendar` | property | direct | `VerificationApplePlatformServicesTests.nativeCalendarValidation` |
| `NativeApplePlatformServices.reminders` | property | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeApplePlatformServices.notes` | property | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeApplePlatformServices.contacts` | property | direct | `VerificationApplePlatformServicesTests.nativeValidation` |
| `NativeApplePlatformServices.mail` | property | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeApplePlatformServices.files` | property | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip` |
| `NativeApplePlatformServices.maps` | property | direct | `VerificationApplePlatformServicesTests.nativeValidation` |
| `NativeApplePlatformServices.systemControl` | property | direct | `VerificationApplePlatformServicesTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeApplePlatformServices.init(rootDirectory:)` | init | direct | `VerificationApplePlatformServicesTests.nativeCalendarValidation`, `VerificationApplePlatformServicesTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.nativeFailClosed` (+2 more) |
| `NativeCalendarService` | class | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess`, `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeCalendarService.init()` | init | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess`, `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeCalendarService.listEvents(startDate:endDate:)` | method | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess` |
| `NativeCalendarService.createEvent(title:startDate:endDate:location:notes:)` | method | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeCalendarService.findFreeSlots(startDate:endDate:slotDurationMinutes:)` | method | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess` |
| `NativeRemindersService` | class | direct | `VerificationApplePlatformServicesTests.nativeValidation` |
| `NativeRemindersService.init()` | init | direct | `VerificationApplePlatformServicesTests.nativeValidation` |
| `NativeRemindersService.listReminders(completed:)` | method | none | — (**untested** — unconditionally requests Reminders access (TCC prompt) and reads the signed-in user's reminders; no injectable store) |
| `NativeRemindersService.createReminder(title:dueDate:priority:notes:)` | method | direct | `VerificationApplePlatformServicesTests.nativeValidation` |
| `NativeRemindersService.completeReminder(title:)` | method | direct | `VerificationApplePlatformServicesTests.nativeValidation` |
| `NativeNotesService` | class | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeNotesService.init()` | init | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeNotesService.searchNotes(query:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeNotesService.createNote(title:body:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeNotesService.readNote(title:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeContactsService` | class | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeContactsService.init()` | init | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeContactsService.searchContacts(query:)` | method | none | — (**untested** — unconditionally requests Contacts access (TCC prompt) and reads the signed-in user's contacts; no injectable store) |
| `NativeContactsService.getContactDetails(name:)` | method | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMailService` | class | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeMailService.init()` | init | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeMailService.draftEmail(recipient:subject:body:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeMailService.searchMail(query:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeFilesService` | class | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.init(rootDirectory:)` | init | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.readFile(path:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.writeFile(path:content:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.listDirectory(path:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.fileMetadata(path:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeMapsService` | class | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess`, `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMapsService.init()` | init | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess`, `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMapsService.searchPlaces(query:near:)` | method | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMapsService.calculateDistance(from:to:)` | method | direct | `GapClosurePlatformCatalogTests.nativeServicesValidateBeforeAccess` |
| `NativeSystemControlService` | class | direct | `GapClosurePlatformCatalogTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeSystemControlService.init()` | init | direct | `GapClosurePlatformCatalogTests.nativeClipboardRoundTrip`, `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeSystemControlService.getBatteryStatus()` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |
| `NativeSystemControlService.getClipboard()` | method | direct | `GapClosurePlatformCatalogTests.nativeClipboardRoundTrip` |
| `NativeSystemControlService.setClipboard(text:)` | method | direct | `GapClosurePlatformCatalogTests.nativeClipboardRoundTrip` |
| `NativeSystemControlService.setTimer(durationSeconds:label:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFailClosed` |

### `Tools/Builtin/ApplePlatform/ApplePlatformTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CalendarTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.calendarToolOperations` (+1 more) |
| `CalendarTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `CalendarTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.calendarToolOperations` (+1 more) |
| `CalendarTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.calendarToolOperations` |
| `RemindersTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.remindersToolOperations` (+1 more) |
| `RemindersTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `RemindersTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.remindersToolOperations` (+1 more) |
| `RemindersTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.remindersToolOperations` |
| `NotesTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.notesToolOperations` (+1 more) |
| `NotesTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `NotesTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.notesToolOperations` (+1 more) |
| `NotesTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.notesToolOperations` |
| `ContactsTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.contactsAndMailTools` (+1 more) |
| `ContactsTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `ContactsTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.contactsAndMailTools` (+1 more) |
| `ContactsTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `MailTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.contactsAndMailTools` (+1 more) |
| `MailTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `MailTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.contactsAndMailTools` (+1 more) |
| `MailTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `FilesTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `FilesTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `FilesTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `FilesTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MapsTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `MapsTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `MapsTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `MapsTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `SystemControlTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `SystemControlTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `SystemControlTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `SystemControlTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `TimerTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `TimerTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `TimerTool.init(service:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ApplePlatformToolsTests.filesMapsSystemTools` (+1 more) |
| `TimerTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |

### `Tools/Builtin/CalculatorTool.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CalculatorTool` | struct | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `MCPToolAdapterTests.mcpToolAdapterConversion`, `MultiProviderTests.testAppleFoundationModelRejectsUnrepresentableTools` (+1 more) |
| `CalculatorTool.definition` | property | direct | `MultiProviderTests.testAppleFoundationModelRejectsUnrepresentableTools` |
| `CalculatorTool.init()` | init | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `MCPToolAdapterTests.mcpToolAdapterConversion`, `MultiProviderTests.testAppleFoundationModelRejectsUnrepresentableTools` (+1 more) |
| `CalculatorTool.call(argumentsJSON:)` | method | direct | `ToolDispatcherTests.testCalculatorTool` |

### `Tools/Builtin/FileSystemTool.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `FileSystemTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ToolDispatcherTests.testFileSystemTool` (+3 more) |
| `FileSystemTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `FileSystemTool.init(rootDirectory:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `ToolDispatcherTests.testFileSystemTool` (+3 more) |
| `FileSystemTool.call(argumentsJSON:)` | method | direct | `ToolDispatcherTests.testFileSystemTool`, `VerificationToolsTests.fileSystemTool` |
| `WebSearchTool` | struct | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `EcosystemIntegrationTests.testSearchTools` (+4 more) |
| `WebSearchTool.definition` | property | direct | `VerificationToolsTests.webSearchTool` |
| `WebSearchTool.init()` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` (+1 more) |
| `WebSearchTool.init(searchHandler:)` | init | direct | `EcosystemIntegrationTests.testSearchTools`, `VerificationToolsTests.webSearchTool` |
| `WebSearchTool.init(mockResults:)` | init | direct | `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls`, `ToolDispatcherTests.webSearchResultsAreUntrusted`, `VerificationToolsTests.webSearchTool` |
| `WebSearchTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSearchTools`, `VerificationToolsTests.webSearchTool` |
| `DeviceInfoTool` | struct | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.deviceInfoTool` |
| `DeviceInfoTool.definition` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.deviceInfoTool` |
| `DeviceInfoTool.init()` | init | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.deviceInfoTool` |
| `DeviceInfoTool.call(argumentsJSON:)` | method | direct | `VerificationToolsTests.deviceInfoTool` |
| `WebSearchTool.outputProvenance` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |

### `Tools/Builtin/MemoryTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MemorySearchTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` (+1 more) |
| `MemorySearchTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `MemorySearchTool.init(searchHandler:)` | init | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `MemorySearchTool.init(mockMemories:)` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` |
| `MemorySearchTool.init()` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` |
| `MemorySearchTool.call(argumentsJSON:)` | method | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `EcosystemIntegrationTests.testMemoryTools` |
| `MemoryStoreTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` (+2 more) |
| `MemoryStoreTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `MemoryStoreTool.init(storeHandler:)` | init | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `MemoryStoreTool.init()` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` (+1 more) |
| `MemoryStoreTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `CoreMemoryTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` (+3 more) |
| `CoreMemoryTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `CoreMemoryTool.init(handler:)` | init | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` |
| `CoreMemoryTool.init(initialBlocks:)` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` (+2 more) |
| `CoreMemoryTool.call(argumentsJSON:)` | method | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `EcosystemIntegrationTests.testCoreMemoryTool` |

### `Tools/Builtin/SandboxTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SandboxRenderTool` | struct | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.definition` | property | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.init(renderHandler:)` | init | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.init()` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxPatchTool` | struct | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `EcosystemIntegrationTests.testSandboxTools` (+2 more) |
| `SandboxPatchTool.definition` | property | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxPatchTool.init(patchHandler:)` | init | direct | `EcosystemIntegrationTests.testSandboxTools` |
| `SandboxPatchTool.init()` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `VerificationRealtimeSandboxMacroTests.sandboxTools` (+1 more) |
| `SandboxPatchTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool` | struct | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.definition` | property | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.init(inspectHandler:)` | init | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.init()` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.init(mockDOM:)` | init | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.outputProvenance` | property | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |

### `Tools/Builtin/SearchTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `WebContentsTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` (+3 more) |
| `WebContentsTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `WebContentsTool.init(fetchHandler:)` | init | direct | `EcosystemIntegrationTests.testSearchTools` |
| `WebContentsTool.init(mockPages:)` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` |
| `WebContentsTool.init()` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` (+1 more) |
| `WebContentsTool.call(argumentsJSON:)` | method | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `EcosystemIntegrationTests.testSearchTools` |
| `DeepResearchAgentTool` | struct | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` (+3 more) |
| `DeepResearchAgentTool.definition` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions` |
| `DeepResearchAgentTool.init(researchHandler:)` | init | direct | `EcosystemIntegrationTests.testSearchTools` |
| `DeepResearchAgentTool.init()` | init | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` (+2 more) |
| `DeepResearchAgentTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSearchTools` |
| `WebContentsTool.outputProvenance` | property | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` |
| `DeepResearchAgentTool.outputProvenance` | property | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` |

### `Tools/MCP/MCPToolAdapter.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MCPToolSchema` | struct | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` (+1 more) |
| `MCPToolSchema.id` | property | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge` |
| `MCPToolSchema.name` | property | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments`, `MCPToolAdapterTests.mcpServerBridgeExecution` (+1 more) |
| `MCPToolSchema.description` | property | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpToolAdapterConversion` |
| `MCPToolSchema.inputSchema` | property | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpToolAdapterConversion` |
| `MCPToolSchema.init(name:description:inputSchema:)` | init | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` (+1 more) |
| `MCPToolSchema.validate(argumentsJSON:)` | method | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge` |
| `MCPToolAdapter` | struct | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpToolAdapterConversion`, `ToolDispatcherTests.importedMCPToolsAreUntrusted` |
| `MCPToolAdapter.init()` | init | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge` |
| `MCPToolAdapter.toMCPSchema(tool:)` | type.method | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpToolAdapterConversion` |
| `MCPToolAdapter.fromMCP(schema:executor:)` | type.method | direct | `ToolDispatcherTests.importedMCPToolsAreUntrusted` |
| `MCPServerBridge` | class | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPServerBridge.registry` | property | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge` |
| `MCPServerBridge.init(registry:)` | init | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPServerBridge.listTools()` | method | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPServerBridge.handleToolCall(name:argumentsJSON:)` | method | direct | `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPClientBridge` | class | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `MCPClientBridge.init(registry:)` | init | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `MCPClientBridge.registerMCPTool(schema:invoker:)` | method | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |

### `Tools/ToolAuthorization.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolAuthorizationRequirement` | enum | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `VerificationToolsTests.authorizationPolicy` |
| `ToolAuthorizationRequirement.readOnly` | enum.case | direct | `VerificationToolsTests.authorizationPolicy` |
| `ToolAuthorizationRequirement.explicitApproval` | enum.case | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool`, `VerificationToolsTests.authorizationPolicy` (+1 more) |
| `ToolAuthorizationPolicy` | struct | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+16 more) |
| `ToolAuthorizationPolicy.init(allowedToolNames:)` | init | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+16 more) |
| `ToolAuthorizationPolicy.allowAll` | type.property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `GuardrailTests.nameOnlyQuery`, `VerificationPersistencePolicyTests.builtinGuardrails` (+3 more) |
| `ToolAuthorizationPolicy.allows(named:)` | method | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `GuardrailTests.nameOnlyQuery`, `VerificationToolsTests.authorizationPolicy` (+1 more) |
| `Tool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `VerificationToolsTests.authorizationPolicy` |
| `FileSystemTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `MemoryStoreTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `CoreMemoryTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `SandboxPatchTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `WebSearchTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `WebContentsTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `DeepResearchAgentTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `CalendarTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `RemindersTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `NotesTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `ContactsTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `MailTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `FilesTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `MapsTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `SystemControlTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |
| `TimerTool.authorizationRequirement` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval` |

### `Tools/ToolDefinition.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolDefinition` | struct | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.builtInToolDefinitions` (+9 more) |
| `ToolDefinition.id` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolDefinition.name` | property | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOnDeviceTests.builtInToolDefinitions`, `GapClosureOnDeviceTests.ecosystemCapabilityRegistration` (+7 more) |
| `ToolDefinition.description` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `VerificationPersistencePolicyTests.handoffNodeAndAgentAsTool`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` (+2 more) |
| `ToolDefinition.parametersJSONSchema` | property | direct | `GapClosureOnDeviceTests.builtInToolDefinitions`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolDefinition.init(name:description:parametersJSONSchema:)` | init | direct | `GapClosureOS27Tests.coreAIProviderUsesAdapter`, `GapClosureOnDeviceTests.appleFoundationProviderWithRuntime`, `GapClosureOnDeviceTests.mcpSchemaAndBridge` (+8 more) |
| `ToolDefinition.validate(argumentsJSON:)` | method | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `VerificationToolsTests.deviceInfoTool`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError` | enum | direct | `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.invalidJSON` | enum.case | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.invalidSchema(_:)` | enum.case | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.invalidArguments(_:)` | enum.case | direct | `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.errorDescription` | property | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `Tool` | protocol | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `Tool.definition` | property | direct | `GapClosurePlatformCatalogTests.builtinToolsRequireExplicitApproval`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `Tool.authorizationRequirement` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `Tool.outputProvenance` | property | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour` |
| `Tool.call(argumentsJSON:)` | method | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `Tool.outputProvenance` | property | direct | `GapClosureOnDeviceTests.memoryAndSearchToolBehaviour`, `VerificationToolsTests.authorizationPolicy`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `ClosureTool` | struct | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+11 more) |
| `ClosureTool.definition` | property | direct | `VerificationToolsTests.closureToolAndDispatcherErrors` |
| `ClosureTool.init(name:description:parametersSchema:handler:)` | init | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+11 more) |
| `ClosureTool.call(argumentsJSON:)` | method | direct | `VerificationToolsTests.closureToolAndDispatcherErrors` |

### `Tools/ToolDispatcher.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolRegistry` | class | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `EcosystemIntegrationTests.testFullEcosystemAgentGraph` (+24 more) |
| `ToolRegistry.init()` | init | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `EcosystemIntegrationTests.testFullEcosystemAgentGraph` (+24 more) |
| `ToolRegistry.register(_:)` | method | direct | `GapClosureOnDeviceTests.mcpSchemaAndBridge`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+19 more) |
| `ToolRegistry.definitions()` | method | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `EcosystemIntegrationTests.testRegistryEcosystemCapabilities`, `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolRegistry.tool(named:)` | method | direct | `GapClosureOnDeviceTests.ecosystemCapabilityRegistration`, `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `ToolDispatcher` | struct | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+18 more) |
| `ToolDispatcher.registry` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.authorizationPolicy` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.effectLedger` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.untrustedContextRequiresApproval` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.init(registry:authorizationPolicy:effectLedger:untrustedContextRequiresApproval:)` | init | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+18 more) |
| `ToolDispatcher.dispatch(toolCalls:conversationHistory:)` | method | direct | `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls` |
| `ToolDispatcher.execute(call:conversationHistory:)` | method | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+17 more) |

### `Tools/ToolEffectLedger.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolEffectReceipt` | struct | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.callID` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.toolName` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.output` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.recordedAt` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.init(callID:toolName:output:recordedAt:)` | init | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReservation` | enum | direct | `GapClosureCoreTests.effectLedgerLifecycle` |
| `ToolEffectReservation.execute` | enum.case | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerConcurrency`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReservation.replay(_:)` | enum.case | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReservation.inFlight` | enum.case | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedger` | protocol | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerConcurrency` |
| `ToolEffectLedger.reserve(callID:toolName:)` | method | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerConcurrency` |
| `ToolEffectLedger.record(_:)` | method | direct | `GapClosureCoreTests.effectLedgerLifecycle` |
| `ToolEffectLedger.release(callID:)` | method | direct | `GapClosureCoreTests.effectLedgerLifecycle` |
| `InMemoryToolEffectLedger` | class | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+5 more) |
| `InMemoryToolEffectLedger.init()` | init | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+5 more) |
| `InMemoryToolEffectLedger.reserve(callID:toolName:)` | method | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `InMemoryToolEffectLedger.record(_:)` | method | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `InMemoryToolEffectLedger.release(callID:)` | method | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError` | enum | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError.callIDCollision(callID:)` | enum.case | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError.unreservedCall(_:)` | enum.case | direct | `GapClosureCoreTests.effectLedgerLifecycle`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError.errorDescription` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |

### `Sources/ArchonAgentMacros`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolMacro` | struct | direct | `GapClosureMacroExpansionTests.toolMacroExpansion`, `GapClosureMacroExpansionTests.macrosCompose`, `GapClosureMacroExpansionTests.expansionEntryPointsReturnNothing` |
| `ToolMacro.expansion(of:in:)` | type.method | direct | `GapClosureMacroExpansionTests.toolMacroExpansion`, `GapClosureMacroExpansionTests.expansionEntryPointsReturnNothing` |
| `ArchonGraphMacro` | struct | direct | `GapClosureMacroExpansionTests.archonGraphMacroExpansion`, `GapClosureMacroExpansionTests.macrosCompose`, `GapClosureMacroExpansionTests.expansionEntryPointsReturnNothing` |
| `ArchonGraphMacro.expansion(of:providingMembersOf:conformingTo:in:)` | type.method | direct | `GapClosureMacroExpansionTests.archonGraphMacroExpansion`, `GapClosureMacroExpansionTests.expansionEntryPointsReturnNothing` |
| `AgentNodeMacro` | struct | direct | `GapClosureMacroExpansionTests.agentNodeMacroExpansion`, `GapClosureMacroExpansionTests.macrosCompose`, `GapClosureMacroExpansionTests.expansionEntryPointsReturnNothing` |
| `AgentNodeMacro.expansion(of:providingPeersOf:in:)` | type.method | direct | `GapClosureMacroExpansionTests.agentNodeMacroExpansion`, `GapClosureMacroExpansionTests.expansionEntryPointsReturnNothing` |
