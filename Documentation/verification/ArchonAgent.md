# ArchonAgent verification report

Branch `devin/verification-archonagent-4b24fe25`, based on commit `4b24fe25ff85d85d7c2a944bd361dc5407a48301`.
Scope: package product `ArchonAgent` (target `ArchonAgent`) plus the `ArchonAgentMacros` implementation target.

**Status: partial.** 1275 of 1771 public `ArchonAgent` symbols are referenced from inside an asserting test function, 98 are referenced only from test fixtures, and 398 have no test reference. Coverage is not exhaustive; the gaps are listed in [Limitations](#limitations) and in the per-symbol matrix.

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

## Tests added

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

## Commands and evidence

All commands were run with `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer` on a macOS 26.6.2 host. The package targets macOS/iOS/visionOS 27.

### Required builds

| Command | Result |
|---|---|
| `swift build --target ArchonAgent` | `Build complete!`, exit 0 |
| `swift build --target ArchonAgentTests` | `Build complete!`, exit 0 |

### Host run (macOS 26.6.2, direct bundle execution)

`swift test` cannot load the bundle on this host because `CoreAI.framework`, and macOS 27 symbols in `AppIntents` and `FoundationModels`, do not exist on macOS 26. The bundle was therefore built with the affected frameworks weak-linked through command-line linker flags only (no manifest change) and executed with the toolchain's `swiftpm-testing-helper`:

```
swift build --target ArchonAgentTests --enable-code-coverage -Xlinker -weak_framework -Xlinker CoreAI [further -weak_framework flags]
swiftpm-testing-helper --test-bundle-path .build/out/Products/Debug/ArchonAgentTests.xctest/Contents/MacOS/ArchonAgentTests --testing-library swift-testing --no-parallel --skip <23 CoreAI tests>
```

Result: `Test run with 341 tests in 49 suites passed` — **341 passed, 0 failed**. 23 pre-existing tests were excluded because they abort the process on a missing CoreAI symbol; they are not counted as passes on the host:


`selectsCoreAICandidateWhenRequested`, `coreAIInitialization`, `modelSourceVariants`, `coreAIGeneration`, `coreAIStreaming`, `coreAIToolDispatch`, `emptyPromptValidation`, `onDeviceRoutesToCoreAI`, `onDeviceExplicitCoreAISource`, `staticFactoryMethods`, `explicitTextGenerationAdapter`, `missingTextGenerationAdapter`, `unsupportedModelIdentifier`, `rejectsUncataloguedCoreAIAssetBeforePreparation`, `whitespacePromptFailsClosed`, `invalidOptionsFailClosed`, `contextWindowExceeded`, `streamRejectsToolsWithoutAdapter`, `streamValidatesBeforeAdapter`, `rejectsNonCoreAIArtifact`, `acceptsCoreAIBundleArtifact`, `routesToCoreAIWhenExplicitlyPreferred`, `resolvesCoreAI`.

All 95 added tests pass on the host, including the SwiftData and Keychain tests (the host Keychain is usable).

### iOS 27 simulator run (iPhone 17 simulator)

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

## Bugs fixed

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

## Observations not changed

- **Macros are no-ops.** `ToolMacro`, `ArchonGraphMacro` and `AgentNodeMacro` each return an empty expansion. `#Tool`, `@ArchonGraph` and `@AgentNode` are accepted by the compiler and generate nothing. Whether that is intended is a product decision, so it was not changed.
- **`LLMAsJudgeEvaluator` fails open.** When the judge output contains no parsable `SCORE`, the evaluator keeps its initial score 1.0 and reports a pass. Asserted as current behaviour in `VerificationEvaluationTests`; not changed because it may be deliberate.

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

## Limitations

- **Not exhaustive.** 398 public symbols have no test reference and 98 are reached only through fixtures. The per-file table below shows where.
- **CoreAI, Foundation Models, Private Cloud Compute** (`CoreAIModelRuntime`, `CoreAIProvider`, `AppleFoundationModelProvider`, `FoundationModelsRuntime`, `PrivateCloudComputeProvider`): macOS 27-only frameworks. On the host their tests abort; on the simulator the existing contract tests pass but no real model is loaded and no inference runs. No new tests were added for these.
- **Speech** (`AppleSpeechSynthesizer`, `AppleSpeechRecognizer`): need microphone/speech permission and audio hardware. Only the `StreamingSpeechRecognizer` and `SpeechSynthesizer` seams are tested, through a scripted recognizer driving the real `RealtimeSession`.
- **EventKit, Contacts, MapKit, Mail, Notes**: native services are tested for input validation and fail-closed behaviour without TCC grants; no real calendar, contact or map data is read.
- **Clipboard**: the real-pasteboard round trip runs on macOS only. In an unhosted simulator bundle `UIPasteboard` has no pasteboard service and the call does not return.
- **Keychain**: fails with `-34018` in the unhosted simulator bundle; verified on the host only.
- **SwiftUI** (`AgentChatView`, parts of `AgentViewModel`): no view rendering tests.
- **Macros**: expansion output cannot be unit-tested from `ArchonAgentTests` because the test target has no dependency on the macro target or `SwiftSyntaxMacrosTestSupport`, and `Package.swift` is outside the edit scope. The macros are tested only as annotations that compile and leave the annotated code unchanged (`macrosAreInertAnnotations`). The 6 `ArchonAgentMacros` symbols are counted as not covered.
- **Local model servers and MLX** (`OllamaProvider`, `LMStudioProvider`, `MLXLocalProvider`, `OnDeviceProvider`, `UnifiedAIProvider`), **model catalogs** (`AdaptiveModelCatalog`, `GemmaModelCatalog`, `ModelRouting`, `DeviceHardwareProfile`): covered in part by existing tests; the remaining unreferenced members are in the matrix.

## Coverage matrix by source file

| Source file | Symbols | Direct | Fixture only | None |
|---|---|---|---|---|
| `Core/AgentEdge.swift` | 12 | 11 | 0 | 1 |
| `Core/AgentNode.swift` | 21 | 17 | 4 | 0 |
| `Core/AgentState.swift` | 15 | 13 | 0 | 2 |
| `Core/ExecutionContext.swift` | 11 | 11 | 0 | 0 |
| `Core/Graph.swift` | 20 | 19 | 0 | 1 |
| `Core/GraphBuilder.swift` | 14 | 14 | 0 | 0 |
| `Core/NodeDispatcher.swift` | 18 | 18 | 0 | 0 |
| `Core/StateReducer.swift` | 23 | 19 | 4 | 0 |
| `Evaluation/ABTestingHarness.swift` | 20 | 20 | 0 | 0 |
| `Evaluation/AgentEvalHarness.swift` | 27 | 27 | 0 | 0 |
| `Evaluation/EvalBudgetMetrics.swift` | 21 | 21 | 0 | 0 |
| `Evaluation/EvalMetric.swift` | 33 | 30 | 3 | 0 |
| `Evaluation/EvalScenario.swift` | 19 | 19 | 0 | 0 |
| `Evaluation/ModelPreparationBenchmark.swift` | 25 | 15 | 5 | 5 |
| `Exports.swift` | 3 | 0 | 3 | 0 |
| `Guardrails/AgentGuardrails.swift` | 36 | 32 | 4 | 0 |
| `Interrupts/GraphInterrupt.swift` | 18 | 18 | 0 | 0 |
| `Models/ModelRouting.swift` | 19 | 11 | 0 | 8 |
| `MultiAgent/Handoff.swift` | 34 | 34 | 0 | 0 |
| `MultiAgent/SubgraphNode.swift` | 10 | 4 | 0 | 6 |
| `MultiAgent/SupervisorAgent.swift` | 15 | 11 | 0 | 4 |
| `Observability/ExecutionTracer.swift` | 58 | 58 | 0 | 0 |
| `Observability/TokenAccounting.swift` | 37 | 35 | 0 | 2 |
| `Observability/TraceDebugger.swift` | 17 | 17 | 0 | 0 |
| `Persistence/CheckpointRecord.swift` | 26 | 25 | 0 | 1 |
| `Persistence/InMemoryCheckpointer.swift` | 7 | 7 | 0 | 0 |
| `Persistence/SQLiteCheckpointer.swift` | 7 | 5 | 0 | 2 |
| `Persistence/StateCheckpointer.swift` | 6 | 6 | 0 | 0 |
| `Persistence/SwiftDataCheckpointer.swift` | 26 | 21 | 0 | 5 |
| `Persistence/TimeTravelEngine.swift` | 5 | 4 | 0 | 1 |
| `Providers/AdaptiveModelCatalog.swift` | 34 | 16 | 0 | 18 |
| `Providers/AnthropicProvider.swift` | 8 | 4 | 0 | 4 |
| `Providers/AppleFoundationModelProvider.swift` | 25 | 11 | 4 | 10 |
| `Providers/ChatMessage.swift` | 47 | 46 | 0 | 1 |
| `Providers/CloudInferenceProviders.swift` | 114 | 61 | 1 | 52 |
| `Providers/CoreAIModelRuntime.swift` | 30 | 3 | 1 | 26 |
| `Providers/CoreAIProvider.swift` | 45 | 23 | 5 | 17 |
| `Providers/DeviceHardwareProfile.swift` | 35 | 27 | 0 | 8 |
| `Providers/FoundationModelsBridge.swift` | 4 | 3 | 0 | 1 |
| `Providers/FoundationModelsRuntime.swift` | 5 | 0 | 0 | 5 |
| `Providers/GemmaModelCatalog.swift` | 31 | 14 | 0 | 17 |
| `Providers/GoogleGeminiProvider.swift` | 8 | 4 | 0 | 4 |
| `Providers/LLMProvider.swift` | 49 | 44 | 1 | 4 |
| `Providers/LMStudioProvider.swift` | 9 | 6 | 0 | 3 |
| `Providers/MLXLocalProvider.swift` | 32 | 21 | 0 | 11 |
| `Providers/OllamaProvider.swift` | 26 | 14 | 0 | 12 |
| `Providers/OnDeviceProvider.swift` | 37 | 25 | 0 | 12 |
| `Providers/OpenAIProvider.swift` | 8 | 4 | 0 | 4 |
| `Providers/PrivateCloudComputeProvider.swift` | 30 | 3 | 0 | 27 |
| `Providers/UnifiedAIProvider.swift` | 63 | 51 | 0 | 12 |
| `Realtime/RealtimeMedia.swift` | 24 | 24 | 0 | 0 |
| `Realtime/RealtimeSession.swift` | 28 | 28 | 0 | 0 |
| `Realtime/RealtimeSpeech.swift` | 28 | 4 | 11 | 13 |
| `Realtime/RealtimeTurnPolicy.swift` | 11 | 11 | 0 | 0 |
| `Realtime/VoiceActivityDetector.swift` | 8 | 6 | 0 | 2 |
| `Security/ZeroCloudMode.swift` | 15 | 15 | 0 | 0 |
| `SwiftUI/AgentChatView.swift` | 15 | 0 | 0 | 15 |
| `SwiftUI/AgentViewModel.swift` | 14 | 10 | 0 | 4 |
| `Tools/ArchonEcosystemCapabilities.swift` | 5 | 1 | 0 | 4 |
| `Tools/Builtin/ApplePlatform/ApplePlatformAccessProvider.swift` | 178 | 97 | 51 | 30 |
| `Tools/Builtin/ApplePlatform/ApplePlatformTools.swift` | 36 | 27 | 0 | 9 |
| `Tools/Builtin/CalculatorTool.swift` | 4 | 4 | 0 | 0 |
| `Tools/Builtin/FileSystemTool.swift` | 15 | 14 | 0 | 1 |
| `Tools/Builtin/MemoryTools.swift` | 16 | 10 | 0 | 6 |
| `Tools/Builtin/SandboxTools.swift` | 17 | 17 | 0 | 0 |
| `Tools/Builtin/SearchTools.swift` | 13 | 8 | 0 | 5 |
| `Tools/MCP/MCPToolAdapter.swift` | 19 | 15 | 0 | 4 |
| `Tools/ToolAuthorization.swift` | 24 | 8 | 0 | 16 |
| `Tools/ToolDefinition.swift` | 22 | 21 | 1 | 0 |
| `Tools/ToolDispatcher.swift` | 13 | 13 | 0 | 0 |
| `Tools/ToolEffectLedger.swift` | 23 | 20 | 0 | 3 |
| `Sources/ArchonAgentMacros` | 6 | 0 | 0 | 6 |
| **Total** | **1777** | **1275** | **98** | **404** |

## Coverage matrix by symbol

Tests are listed as `Suite.function`; at most 3 are shown per symbol, with the count of further referencing tests.

### `Core/AgentEdge.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `EdgeType` | enum | none | — |
| `EdgeType.direct(target:)` | enum.case | direct | `VerificationCoreTests.agentEdgeResolution` |
| `EdgeType.conditional` | enum.case | direct | `VerificationCoreTests.agentEdgeResolution` |
| `EdgeType.branch(mapping:defaultTarget:)` | enum.case | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge` | struct | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout` (+5) |
| `AgentEdge.from` | property | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.type` | property | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.init(from:to:)` | init | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout` (+5) |
| `AgentEdge.init(from:condition:)` | init | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.init(from:conditionWithContext:)` | init | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.init(from:path:mapping:defaultTarget:)` | init | direct | `VerificationCoreTests.agentEdgeResolution` |
| `AgentEdge.resolveNext(state:context:)` | method | direct | `VerificationCoreTests.agentEdgeResolution` |

### `Core/AgentNode.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `StartNode` | enum | direct | `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `VerificationCoreTests.executionContextLifecycle` |
| `StartNode.id` | type.property | direct | `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `VerificationCoreTests.executionContextLifecycle` |
| `EndNode` | enum | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.duplicateNodeFails` (+40) |
| `EndNode.id` | type.property | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.duplicateNodeFails` (+40) |
| `NodeResult` | enum | direct | `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent` (+5) |
| `NodeResult.state(_:)` | enum.case | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `GuardrailTests.guardrailNode`, `VerificationCoreTests.closureNodeFlavors` (+2) |
| `NodeResult.mutate(_:)` | enum.case | direct | `VerificationCoreTests.customAgentNodeProtocol`, `VerificationPersistencePolicyTests.chatMessages` |
| `NodeResult.dictionary(_:)` | enum.case | direct | `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `CoreGraphTests.testReducerRegistrationIsSynchronous`, `VerificationCoreTests.closureNodeFlavors` (+2) |
| `NodeResult.unchanged` | enum.case | direct | `ArchonAgentCoverageTests.unchangedNodeResult`, `HandoffTests.cancellation`, `MultiProviderTests.testGraphStreamResponseChunks` (+4) |
| `AgentNode` | protocol | direct | `VerificationCoreTests.graphDesignatedInit` |
| `AgentNode.State` | associatedtype | fixture | fixture: `VerificationCoreTests:VerificationCoreTests.swift`, `VerificationCoreTests:runNode` |
| `AgentNode.id` | property | fixture | fixture: `VerificationCoreTests:VerificationCoreTests.swift`, `VerificationCoreTests:runNode` |
| `AgentNode.description` | property | fixture | fixture: `VerificationCoreTests:VerificationCoreTests.swift`, `VerificationCoreTests:runNode` |
| `AgentNode.execute(state:context:)` | method | fixture | fixture: `VerificationCoreTests:execute`, `VerificationCoreTests:runNode` |
| `ClosureNode` | struct | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout` (+5) |
| `ClosureNode.id` | property | direct | `VerificationCoreTests.closureNodeFlavors` |
| `ClosureNode.description` | property | direct | `VerificationCoreTests.closureNodeFlavors` |
| `ClosureNode.init(id:description:action:)` | init | direct | `HandoffTests.cancellation`, `VerificationCoreTests.closureNodeFlavors`, `VerificationCoreTests.graphDesignatedInit` (+1) |
| `ClosureNode.init(id:description:simpleAction:)` | init | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout` (+1) |
| `ClosureNode.init(id:description:mutationAction:)` | init | direct | `VerificationCoreTests.closureNodeFlavors` |
| `ClosureNode.execute(state:context:)` | method | direct | `VerificationCoreTests.closureNodeFlavors` |

### `Core/AgentState.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentState` | protocol | direct | `ObservabilityTests.stepInspectorDiff`, `VerificationCoreTests.agentStateDefaultInit` |
| `AgentState.init()` | init | direct | `VerificationCoreTests.agentStateDefaultInit` |
| `AnySendable` | struct | direct | `ArchonAgentCoverageTests.anySendableEdgeCases`, `ArchonAgentCoverageTests.anySendableRoundTrip`, `MCPToolAdapterTests.mcpClientBridgeImport` (+10) |
| `AnySendable.value` | property | direct | `VerificationCoreTests.anySendableRoundTrip` |
| `AnySendable.init(_:)` | init | direct | `ArchonAgentCoverageTests.anySendableEdgeCases`, `ArchonAgentCoverageTests.anySendableRoundTrip`, `MCPToolAdapterTests.mcpClientBridgeImport` (+10) |
| `AnySendable.init(from:)` | init | none | — |
| `AnySendable.encode(to:)` | method | none | — |
| `AnySendable.==(_:_:)` | func.op | direct | `ArchonAgentCoverageTests.anySendableRoundTrip`, `ToolDispatcherTests.nestedAnySendableRoundTrip`, `VerificationCoreTests.anySendableInvalidAndCustom` |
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
| `ExecutionContext` | struct | direct | `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent` (+13) |
| `ExecutionContext.threadId` | property | direct | `VerificationCoreTests.closureNodeFlavors`, `VerificationCoreTests.executionContextLifecycle`, `VerificationPersistencePolicyTests.chatMessages` |
| `ExecutionContext.runId` | property | direct | `VerificationCoreTests.executionContextLifecycle`, `VerificationPersistencePolicyTests.chatMessages` |
| `ExecutionContext.currentNodeId` | property | direct | `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.stepIndex` | property | direct | `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.timestamp` | property | direct | `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.metadata` | property | direct | `VerificationCoreTests.agentEdgeResolution`, `VerificationCoreTests.conditionalEdgeWithContext`, `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.init(threadId:runId:currentNodeId:stepIndex:timestamp:metadata:responseChunkEmitter:)` | init | direct | `GuardrailTests.guardrailNode`, `VerificationCoreTests.agentEdgeResolution`, `VerificationCoreTests.closureNodeFlavors` (+5) |
| `ExecutionContext.emit(_:)` | method | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `MultiProviderTests.testGraphStreamResponseChunks`, `TimeTravelTests.testResumeStreamPreservesResponseChunks` (+1) |
| `ExecutionContext.advancing(to:)` | method | direct | `VerificationCoreTests.executionContextEmit`, `VerificationCoreTests.executionContextLifecycle` |
| `ExecutionContext.setting(key:value:)` | method | direct | `VerificationCoreTests.executionContextLifecycle` |

### `Core/Graph.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphEvent` | enum | none | — |
| `GraphEvent.started(threadId:runId:)` | enum.case | direct | `ArchonAgentCoverageTests.streamLifecycleEvents` |
| `GraphEvent.nodeStarted(nodeId:state:step:)` | enum.case | direct | `MultiProviderTests.testGraphStreamLifecycle` |
| `GraphEvent.nodeCompleted(nodeId:state:duration:step:)` | enum.case | direct | `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints` |
| `GraphEvent.modelResponseChunk(nodeId:chunk:step:)` | enum.case | direct | `MultiProviderTests.testGraphStreamResponseChunks`, `TimeTravelTests.testResumeStreamPreservesResponseChunks` |
| `GraphEvent.edgeEvaluated(from:to:)` | enum.case | direct | `VerificationCoreTests.graphStreamEdgeAndCheckpointEvents` |
| `GraphEvent.interrupted(interrupt:state:nodeId:)` | enum.case | direct | `ArchonAgentCoverageTests.streamYieldsInterruptedEvent` |
| `GraphEvent.checkpointSaved(checkpointId:nodeId:)` | enum.case | direct | `VerificationCoreTests.graphStreamEdgeAndCheckpointEvents` |
| `GraphEvent.completed(finalState:totalSteps:)` | enum.case | direct | `ArchonAgentCoverageTests.streamLifecycleEvents`, `MultiProviderTests.testGraphStreamLifecycle`, `VerificationCoreTests.graphStreamEdgeAndCheckpointEvents` (+1) |
| `Graph` | class | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `VerificationCoreTests.graphDesignatedInit` |
| `Graph.entryPoint` | property | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.maxRecursionDepth` | property | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.checkpointer` | property | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.init(entryPoint:nodes:edges:maxRecursionDepth:checkpointer:dispatcher:)` | init | direct | `VerificationCoreTests.graphDesignatedInit` |
| `Graph.invoke(initialState:threadId:metadata:)` | method | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.checkpointerIntegration`, `ArchonAgentCoverageTests.conditionalUnknownNodeThrows` (+33) |
| `Graph.stream(initialState:threadId:metadata:)` | method | direct | `ArchonAgentCoverageTests.streamLifecycleEvents`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent`, `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints` (+3) |
| `Graph.resume(threadId:with:approval:)` | method | direct | `ArchonAgentCoverageTests.resumeWithoutCheckpointerThrows`, `GraphDurabilityTests.testApprovalRejectionLeavesThreadResumable`, `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints` (+3) |
| `Graph.resumeStream(threadId:with:approval:)` | method | direct | `TimeTravelTests.testResumeStreamPreservesResponseChunks` |
| `Graph.resumeStream(threadId:fromCheckpointId:with:approval:)` | method | direct | `VerificationCoreTests.resumeStreamPinned` |
| `Graph.resume(threadId:fromCheckpointId:with:approval:)` | method | direct | `GraphDurabilityTests.testStalePinnedResumeFailsClosed` |

### `Core/GraphBuilder.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphBuilder` | class | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.dictionaryResultWithReducer` (+46) |
| `GraphBuilder.init()` | init | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.dictionaryResultWithReducer` (+46) |
| `GraphBuilder.addNode(_:description:action:)` | method | direct | `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent` (+6) |
| `GraphBuilder.addNode(_:description:simpleAction:)` | method | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.duplicateNodeFails` (+26) |
| `GraphBuilder.addNode(_:description:mutationAction:)` | method | direct | `ArchonAgentCoverageTests.mutationActionNode`, `VerificationCoreTests.conditionalEdgeWithContext`, `VerificationCoreTests.graphStreamEdgeAndCheckpointEvents` (+2) |
| `GraphBuilder.addNode(_:)` | method | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout` (+7) |
| `GraphBuilder.addEdge(from:to:)` | method | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `ArchonAgentCoverageTests.duplicateNodeFails` (+34) |
| `GraphBuilder.addEdge(_:)` | method | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout` (+3) |
| `GraphBuilder.addConditionalEdge(from:condition:)` | method | direct | `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.recursionLimitExceeded`, `ArchonAgentCoverageTests.throwingConditionPropagates` (+1) |
| `GraphBuilder.addConditionalEdge(from:conditionWithContext:)` | method | direct | `VerificationCoreTests.conditionalEdgeWithContext` |
| `GraphBuilder.addBranchEdge(from:path:mapping:defaultTarget:)` | method | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.unresolvedBranchThrows`, `CoreGraphTests.testBranchEdgeRouting` |
| `GraphBuilder.setEntryPoint(_:)` | method | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.dictionaryResultWithReducer` (+45) |
| `GraphBuilder.addReducer(forKey:reducer:)` | method | direct | `ArchonAgentCoverageTests.dictionaryResultWithReducer`, `CoreGraphTests.testReducerRegistrationIsSynchronous` |
| `GraphBuilder.compile(checkpointer:maxRecursionDepth:)` | method | direct | `ArchonAgentCoverageTests.branchEdgeRouting`, `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.dictionaryResultWithReducer` (+46) |

### `Core/NodeDispatcher.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphError` | enum | direct | `ArchonAgentCoverageTests.checkpointerForkMissing`, `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.duplicateNodeFails` (+34) |
| `GraphError.nodeNotFound(nodeId:)` | enum.case | direct | `ArchonAgentCoverageTests.conditionalUnknownNodeThrows`, `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphDesignatedInit` (+1) |
| `GraphError.entryPointNotSet` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.recursionLimitExceeded(limit:currentNodeId:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.missingCondition(nodeId:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.unresolvedBranch(from:key:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.agentEdgeResolution`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.invalidGraph(_:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.graphHalted(reason:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions`, `VerificationCoreTests.resumeStreamPinned` (+3) |
| `GraphError.interrupted(message:threadId:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `VerificationCoreTests.graphErrorDescriptions` (+1) |
| `GraphError.stateDeserializationFailed(_:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `GraphError.staleCheckpoint(expected:latest:)` | enum.case | direct | `GraphDurabilityTests.testStalePinnedResumeFailsClosed`, `VerificationCoreTests.graphErrorDescriptions`, `VerificationCoreTests.resumeStreamPinned` |
| `GraphError.zeroCloudViolation(_:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `LMStudioProviderTests.zeroCloudRejectsNonLoopback`, `VerificationCloudProvidersTests.zeroCloudBlocksAllAdapters` (+2) |
| `GraphError.toolExecutionFailed(toolName:errorDescription:)` | enum.case | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape`, `VerificationCoreTests.graphErrorDescriptions` (+2) |
| `GraphError.errorDescription` | property | direct | `ArchonAgentCoverageTests.graphErrorDescriptions`, `VerificationCoreTests.graphErrorDescriptions` |
| `NodeDispatcher` | class | direct | `VerificationCoreTests.graphDesignatedInit`, `VerificationCoreTests.nodeDispatcherResults` |
| `NodeDispatcher.init()` | init | direct | `VerificationCoreTests.graphDesignatedInit`, `VerificationCoreTests.nodeDispatcherResults` |
| `NodeDispatcher.registerReducer(forKey:reducer:)` | method | direct | `VerificationCoreTests.graphDesignatedInit`, `VerificationCoreTests.nodeDispatcherResults` |
| `NodeDispatcher.dispatch(node:state:context:)` | method | direct | `VerificationCoreTests.nodeDispatcherResults` |

### `Core/StateReducer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `StateReducer` | protocol | fixture | fixture: `VerificationCoreTests:VerificationCoreTests.swift`, `VerificationCoreTests:applyReducer` |
| `StateReducer.State` | associatedtype | fixture | fixture: `VerificationCoreTests:VerificationCoreTests.swift`, `VerificationCoreTests:applyReducer` |
| `StateReducer.Update` | associatedtype | fixture | fixture: `VerificationCoreTests:VerificationCoreTests.swift`, `VerificationCoreTests:applyReducer` |
| `StateReducer.reduce(state:update:)` | method | fixture | fixture: `VerificationCoreTests:applyReducer`, `VerificationCoreTests:reduce` |
| `AnyReducer` | struct | direct | `ArchonAgentCoverageTests.anyReducerCustom`, `VerificationCoreTests.stateReducerProtocol` |
| `AnyReducer.init(_:)` | init | direct | `ArchonAgentCoverageTests.anyReducerCustom`, `VerificationCoreTests.stateReducerProtocol` |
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
| `ScenarioEvalResult.scenarioId` | property | direct | `EvaluationTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.scenarioName` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.finalState` | property | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationEvaluationTests.runnerFailurePaths` |
| `ScenarioEvalResult.trace` | property | direct | `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerAndReport`, `VerificationEvaluationTests.runnerFailurePaths` |
| `ScenarioEvalResult.scores` | property | direct | `EvaluationTests.perScenarioTimeout`, `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerFailurePaths` |
| `ScenarioEvalResult.isPassing` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.duration` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.costUSD` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `ScenarioEvalResult.init(scenarioId:scenarioName:finalState:trace:scores:)` | init | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport` | struct | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.datasetName` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.totalScenarios` | property | direct | `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.passedScenarios` | property | direct | `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.perScenarioTimeout`, `VerificationEvaluationTests.abExperiment` (+3) |
| `EvalReport.passRatePercentage` | property | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.averageScore` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.averageDuration` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.totalTokens` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.totalCostUSD` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.scenarioResults` | property | direct | `EvaluationTests.perScenarioTimeout`, `EvaluationTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runOptions` (+2) |
| `EvalReport.timestamp` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.init(datasetName:scenarioResults:)` | init | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.runnerAndReport` |
| `EvalReport.formattedSummary()` | method | direct | `EvaluationTests.agentEvalRunnerEvaluation`, `VerificationEvaluationTests.runnerAndReport` |
| `AgentEvalRunner` | struct | direct | `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.jsonRoundTrip`, `EvaluationTests.perScenarioTimeout` (+6) |
| `AgentEvalRunner.metrics` | property | direct | `VerificationEvaluationTests.abExperiment`, `VerificationEvaluationTests.runnerAndReport` |
| `AgentEvalRunner.init(metrics:)` | init | direct | `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.jsonRoundTrip`, `EvaluationTests.perScenarioTimeout` (+6) |
| `AgentEvalRunner.run(graph:dataset:tracer:)` | method | direct | `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.jsonRoundTrip`, `EvaluationTests.seededDeterminismAndFailFast` (+2) |

### `Evaluation/EvalBudgetMetrics.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolOrderEvaluator` | struct | direct | `EvaluationTests.toolOrder`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.name` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.expectedOrder` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.init(expectedOrder:)` | init | direct | `EvaluationTests.toolOrder`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `ToolOrderEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `EvaluationTests.toolOrder`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator` | struct | direct | `EvaluationTests.tokenBudget`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.name` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.maxTokens` | property | direct | `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.init(maxTokens:)` | init | direct | `EvaluationTests.tokenBudget`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `TokenBudgetEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `EvaluationTests.tokenBudget`, `VerificationEvaluationTests.toolOrderAndTokenBudget` |
| `EvalRunOptions` | struct | direct | `EvaluationTests.perScenarioTimeout`, `EvaluationTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runCancellation` (+1) |
| `EvalRunOptions.perScenarioTimeout` | property | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunOptions.failFast` | property | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunOptions.seed` | property | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunOptions.init(perScenarioTimeout:failFast:seed:)` | init | direct | `EvaluationTests.perScenarioTimeout`, `EvaluationTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runCancellation` (+1) |
| `EvalRunError` | enum | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunError.scenarioTimeout(scenarioId:)` | enum.case | direct | `VerificationEvaluationTests.runOptions` |
| `EvalRunError.errorDescription` | property | direct | `VerificationEvaluationTests.runOptions` |
| `AgentEvalRunner.run(graph:dataset:tracer:options:)` | method | direct | `EvaluationTests.perScenarioTimeout`, `EvaluationTests.seededDeterminismAndFailFast`, `VerificationEvaluationTests.runCancellation` (+1) |
| `AgentEvalRunner.orderedScenarios(_:seed:)` | type.method | direct | `VerificationEvaluationTests.runOptions` |
| `EvalReport.jsonData()` | method | direct | `EvaluationTests.jsonRoundTrip`, `VerificationEvaluationTests.runnerAndReport` |

### `Evaluation/EvalMetric.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `EvalScore` | struct | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.llmAsJudge` (+1) |
| `EvalScore.metricName` | property | direct | `EvaluationTests.perScenarioTimeout`, `VerificationEvaluationTests.runnerFailurePaths` |
| `EvalScore.score` | property | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.toolCallSequenceEvaluator`, `EvaluationTests.toolOrder` (+3) |
| `EvalScore.isPassing` | property | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.perScenarioTimeout`, `EvaluationTests.tokenBudget` (+7) |
| `EvalScore.reason` | property | direct | `EvaluationTests.perScenarioTimeout`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.runnerFailurePaths` |
| `EvalScore.init(metricName:score:isPassing:reason:)` | init | direct | `VerificationEvaluationTests.abComparisonMath`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.llmAsJudge` |
| `EvalScore.pass(metric:score:reason:)` | type.method | direct | `VerificationEvaluationTests.containsEvaluator`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.latencyAndCostEvaluators` (+4) |
| `EvalScore.fail(metric:score:reason:)` | type.method | direct | `VerificationEvaluationTests.containsEvaluator`, `VerificationEvaluationTests.evalScore`, `VerificationEvaluationTests.latencyAndCostEvaluators` (+4) |
| `EvalMetric` | protocol | fixture | fixture: `VerificationEvaluationTests:VerificationEvaluationTests.swift` |
| `EvalMetric.State` | associatedtype | fixture | fixture: `VerificationEvaluationTests:VerificationEvaluationTests.swift` |
| `EvalMetric.name` | property | direct | `VerificationEvaluationTests.runnerAndReport` |
| `EvalMetric.evaluate(scenario:finalState:trace:)` | method | fixture | fixture: `VerificationEvaluationTests:evaluate` |
| `ContainsEvaluator` | struct | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.jsonRoundTrip`, `EvaluationTests.seededDeterminismAndFailFast` (+4) |
| `ContainsEvaluator.name` | property | direct | `VerificationEvaluationTests.containsEvaluator` |
| `ContainsEvaluator.init()` | init | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.jsonRoundTrip`, `EvaluationTests.seededDeterminismAndFailFast` (+4) |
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
| `LLMAsJudgeEvaluator` | struct | direct | `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.name` | property | direct | `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.judgeProvider` | property | direct | `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.init(judgeProvider:)` | init | direct | `VerificationEvaluationTests.llmAsJudge` |
| `LLMAsJudgeEvaluator.evaluate(scenario:finalState:trace:)` | method | direct | `VerificationEvaluationTests.llmAsJudge` |

### `Evaluation/EvalScenario.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `EvalScenario` | struct | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.containsEvaluatorPassing` (+13) |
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
| `EvalScenario.init(id:name:description:inputState:expectedOutputSubstrings:expectedToolCalls:prohibitedToolCalls:rubricCriteria:maxCostBudgetUSD:maxLatencySeconds:tags:metadata:)` | init | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.containsEvaluatorPassing` (+13) |
| `EvalDataset` | struct | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.jsonRoundTrip` (+8) |
| `EvalDataset.name` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalDataset.scenarios` | property | direct | `VerificationEvaluationTests.scenarioAndDataset` |
| `EvalDataset.init(name:scenarios:)` | init | direct | `EvaluationTests.agentABExperimentComparison`, `EvaluationTests.agentEvalRunnerEvaluation`, `EvaluationTests.jsonRoundTrip` (+8) |
| `EvalDataset.filtered(byTag:)` | method | direct | `VerificationEvaluationTests.scenarioAndDataset` |

### `Evaluation/ModelPreparationBenchmark.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ModelPreparationBenchmarkAdapter` | protocol | fixture | fixture: `ModelPreparationBenchmarkTests:ModelPreparationBenchmarkTests.swift` |
| `ModelPreparationBenchmarkAdapter.runtimeName` | property | fixture | fixture: `ModelPreparationBenchmarkTests:ModelPreparationBenchmarkTests.swift` |
| `ModelPreparationBenchmarkAdapter.artifactIdentifier` | property | fixture | fixture: `ModelPreparationBenchmarkTests:ModelPreparationBenchmarkTests.swift` |
| `ModelPreparationBenchmarkAdapter.prepare()` | method | fixture | fixture: `ModelPreparationBenchmarkTests:prepare` |
| `ModelPreparationBenchmarkAdapter.unload()` | method | fixture | fixture: `ModelPreparationBenchmarkTests:unload` |
| `ModelPreparationBenchmarkConfiguration` | struct | direct | `ModelPreparationBenchmarkTests.clampsConfiguration`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkConfiguration.iterations` | property | direct | `ModelPreparationBenchmarkTests.clampsConfiguration` |
| `ModelPreparationBenchmarkConfiguration.warmupIterations` | property | direct | `ModelPreparationBenchmarkTests.clampsConfiguration` |
| `ModelPreparationBenchmarkConfiguration.init(iterations:warmupIterations:)` | init | direct | `ModelPreparationBenchmarkTests.clampsConfiguration`, `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport` | struct | none | — |
| `ModelPreparationBenchmarkReport.runtimeName` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.artifactIdentifier` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.warmupIterations` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.iterations` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.sampleSeconds` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.minimumSeconds` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.medianSeconds` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.maximumSeconds` | property | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkReport.init(runtimeName:artifactIdentifier:warmupIterations:iterations:sampleSeconds:)` | init | none | — |
| `ModelPreparationBenchmarkError` | enum | none | — |
| `ModelPreparationBenchmarkError.noSamples` | enum.case | none | — |
| `ModelPreparationBenchmarkError.errorDescription` | property | none | — |
| `ModelPreparationBenchmarkRunner` | struct | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkRunner.init()` | init | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |
| `ModelPreparationBenchmarkRunner.run(adapter:configuration:)` | method | direct | `ModelPreparationBenchmarkTests.measuresAndUnloadsEachSample` |

### `Exports.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `Tool(description:)` | macro | fixture | fixture: `VerificationRealtimeSandboxMacroTests:VerificationRealtimeSandboxMacroTests.swift` |
| `ArchonGraph()` | macro | fixture | fixture: `VerificationRealtimeSandboxMacroTests:VerificationRealtimeSandboxMacroTests.swift` |
| `AgentNode(id:description:)` | macro | fixture | fixture: `VerificationRealtimeSandboxMacroTests:VerificationRealtimeSandboxMacroTests.swift` |

### `Guardrails/AgentGuardrails.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GuardrailDecision` | enum | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailDecision.allow` | enum.case | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.dispatcherParity`, `GuardrailTests.outputLength` (+2) |
| `GuardrailDecision.deny(reason:)` | enum.case | direct | `GuardrailTests.dispatcherParity`, `GuardrailTests.firstDenyWins`, `GuardrailTests.outputLength` (+2) |
| `AgentGuardrail` | protocol | fixture | fixture: `GuardrailTests:GuardrailTests.swift`, `VerificationPersistencePolicyTests:VerificationPersistencePolicyTests.swift` |
| `AgentGuardrail.State` | associatedtype | fixture | fixture: `VerificationPersistencePolicyTests:VerificationPersistencePolicyTests.swift` |
| `AgentGuardrail.id` | property | fixture | fixture: `GuardrailTests:GuardrailTests.swift`, `VerificationPersistencePolicyTests:VerificationPersistencePolicyTests.swift` |
| `AgentGuardrail.check(state:trace:)` | method | fixture | fixture: `GuardrailTests:check`, `VerificationPersistencePolicyTests:check` |
| `GuardrailError` | enum | direct | `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailError.denied(id:reason:)` | enum.case | direct | `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailError.errorDescription` | property | direct | `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailChain` | struct | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode` (+1) |
| `GuardrailChain.init(_:)` | init | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `GuardrailTests.guardrailNode` (+1) |
| `GuardrailChain.ids` | property | direct | `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailChain.evaluate(state:trace:)` | method | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailChain.enforce(state:trace:)` | method | direct | `GuardrailTests.allowAllPasses`, `GuardrailTests.firstDenyWins`, `VerificationPersistencePolicyTests.chatMessages` |
| `OutputLengthGuardrail` | struct | direct | `GuardrailTests.guardrailNode`, `GuardrailTests.outputLength`, `VerificationPersistencePolicyTests.chatMessages` |
| `OutputLengthGuardrail.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `OutputLengthGuardrail.maxCharacters` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `OutputLengthGuardrail.init(id:maxCharacters:textExtractor:)` | init | direct | `GuardrailTests.guardrailNode`, `GuardrailTests.outputLength`, `VerificationPersistencePolicyTests.chatMessages` |
| `OutputLengthGuardrail.check(state:trace:)` | method | direct | `GuardrailTests.outputLength`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolAllowlistGuardrail` | struct | direct | `GuardrailTests.dispatcherParity`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolAllowlistGuardrail.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ToolAllowlistGuardrail.init(id:policy:registry:)` | init | direct | `GuardrailTests.dispatcherParity`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolAllowlistGuardrail.check(state:trace:)` | method | direct | `GuardrailTests.dispatcherParity`, `VerificationPersistencePolicyTests.chatMessages` |
| `ProhibitedPatternGuardrail` | struct | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.chatMessages` |
| `ProhibitedPatternGuardrail.maximumPatterns` | type.property | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.chatMessages` |
| `ProhibitedPatternGuardrail.maximumPatternLength` | type.property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ProhibitedPatternGuardrail.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ProhibitedPatternGuardrail.patterns` | property | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.chatMessages` |
| `ProhibitedPatternGuardrail.init(id:patterns:textExtractor:)` | init | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.chatMessages` |
| `ProhibitedPatternGuardrail.check(state:trace:)` | method | direct | `GuardrailTests.prohibitedPatterns`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailNode` | struct | direct | `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailNode.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailNode.description` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailNode.init(id:description:chain:traceProvider:child:)` | init | direct | `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.chatMessages` |
| `GuardrailNode.execute(state:context:)` | method | direct | `GuardrailTests.guardrailNode`, `VerificationPersistencePolicyTests.chatMessages` |

### `Interrupts/GraphInterrupt.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GraphInterrupt` | struct | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle`, `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent` (+5) |
| `GraphInterrupt.message` | property | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle`, `ArchonAgentCoverageTests.streamYieldsInterruptedEvent`, `VerificationCoreTests.interruptManagerConcurrency` (+1) |
| `GraphInterrupt.actionName` | property | direct | `VerificationCoreTests.interruptValues` |
| `GraphInterrupt.payload` | property | direct | `VerificationCoreTests.interruptValues` |
| `GraphInterrupt.isApprovalRequired` | property | direct | `ArchonAgentCoverageTests.streamYieldsInterruptedEvent`, `VerificationCoreTests.interruptValues` |
| `GraphInterrupt.init(message:actionName:payload:isApprovalRequired:)` | init | direct | `ArchonAgentCoverageTests.interruptManagerLifecycle` |
| `GraphInterrupt.approvalRequired(message:actionName:payload:)` | type.method | direct | `ArchonAgentCoverageTests.interruptSurfacesFromInvoke`, `ExtendedFeaturesTests.testAgentViewModelResume`, `TimeTravelTests.testHumanInTheLoopApproval` (+3) |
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
| `ModelPrivacyPolicy` | enum | none | — |
| `ModelPrivacyPolicy.localOnly` | enum.case | direct | `ModelRoutingTests.enforcesFullCapabilityContract`, `ModelRoutingTests.explicitFoundationModelsPreference`, `ModelRoutingTests.fastPathNegotiatesFullRequirements` (+4) |
| `ModelPrivacyPolicy.preferLocal` | enum.case | direct | `ModelRoutingTests.prefersAppleSystemModel`, `ModelRoutingTests.unavailableMessagesDistinguishRemoteFallback`, `ModelRoutingTests.visionRequirementsSkipSystemModel` |
| `ModelPrivacyPolicy.appleOnly` | enum.case | direct | `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.fastPathNegotiatesFullRequirements` |
| `ModelPrivacyPolicy.customLocalOnly` | enum.case | none | — |
| `ModelPrivacyPolicy.cloudAllowed` | enum.case | none | — |
| `ModelPolicy` | struct | direct | `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract`, `ModelRoutingTests.explicitFoundationModelsPreference` (+7) |
| `ModelPolicy.privacy` | property | none | — |
| `ModelPolicy.capability` | property | none | — |
| `ModelPolicy.preferredRuntime` | property | none | — |
| `ModelPolicy.requirements` | property | none | — |
| `ModelPolicy.init(privacy:capability:preferredRuntime:requirements:)` | init | direct | `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract`, `ModelRoutingTests.explicitFoundationModelsPreference` (+7) |
| `AgentModelSelection` | enum | none | — |
| `AgentModelSelection.appleFoundationModel` | enum.case | direct | `ModelRoutingTests.explicitFoundationModelsPreference`, `ModelRoutingTests.fastPathNegotiatesFullRequirements`, `ModelRoutingTests.localOnlyPrefersAppleSystemModel` (+1) |
| `AgentModelSelection.installed(_:)` | enum.case | direct | `ModelRoutingTests.visionRequirementsSkipSystemModel` |
| `AgentModelSelection.downloadRequired(_:)` | enum.case | direct | `ModelRoutingTests.findsCompatibleCatalogVariant` |
| `AgentModelSelection.unavailable(_:)` | enum.case | direct | `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract`, `ModelRoutingTests.rejectsExperimentalInstalledModel` (+1) |
| `AgentModelRouter` | enum | direct | `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract`, `ModelRoutingTests.explicitFoundationModelsPreference` (+7) |
| `AgentModelRouter.select(policy:device:installed:candidates:)` | type.method | direct | `ModelRoutingTests.appleOnlyRejectsUnsatisfiedRequirements`, `ModelRoutingTests.enforcesFullCapabilityContract`, `ModelRoutingTests.explicitFoundationModelsPreference` (+7) |

### `MultiAgent/Handoff.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `HandoffRequest` | struct | direct | `HandoffTests.auditTrail`, `HandoffTests.cancellation`, `HandoffTests.chainDepth` (+5) |
| `HandoffRequest.target` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffRequest.state` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffRequest.reason` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffRequest.maxChainDepth` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffRequest.init(target:state:reason:maxChainDepth:)` | init | direct | `HandoffTests.auditTrail`, `HandoffTests.cancellation`, `HandoffTests.chainDepth` (+5) |
| `HandoffPolicy` | struct | direct | `HandoffTests.chainDepth`, `HandoffTests.missingReason`, `HandoffTests.notAllowed` (+1) |
| `HandoffPolicy.allowedTargets` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffPolicy.maxChainDepth` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffPolicy.requireReason` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffPolicy.init(allowedTargets:maxChainDepth:requireReason:)` | init | direct | `HandoffTests.chainDepth`, `HandoffTests.missingReason`, `HandoffTests.notAllowed` (+1) |
| `HandoffError` | enum | direct | `HandoffTests.cancellation`, `HandoffTests.chainDepth`, `HandoffTests.missingReason` (+3) |
| `HandoffError.unknownTarget(_:)` | enum.case | direct | `HandoffTests.unknownTarget`, `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffError.notAllowed(_:)` | enum.case | direct | `HandoffTests.notAllowed`, `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffError.chainTooDeep(_:)` | enum.case | direct | `HandoffTests.chainDepth`, `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffError.missingReason(_:)` | enum.case | direct | `HandoffTests.missingReason`, `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffError.cancelled` | enum.case | direct | `HandoffTests.cancellation`, `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffError.errorDescription` | property | direct | `HandoffTests.unknownTarget`, `VerificationPersistencePolicyTests.chatMessages` |
| `SwarmOrchestrator.handoffThreadMarker` | type.property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `SwarmOrchestrator.handoffDepth(of:)` | type.method | direct | `HandoffTests.chainDepth`, `VerificationPersistencePolicyTests.chatMessages` |
| `SwarmOrchestrator.handoff(_:threadId:policy:audit:)` | method | direct | `HandoffTests.auditTrail`, `HandoffTests.cancellation`, `HandoffTests.chainDepth` (+5) |
| `HandoffNode` | struct | direct | `HandoffTests.handoffNode`, `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffNode.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffNode.description` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffNode.init(id:description:orchestrator:target:policy:reason:maxChainDepth:)` | init | direct | `HandoffTests.handoffNode`, `VerificationPersistencePolicyTests.chatMessages` |
| `HandoffNode.execute(state:context:)` | method | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode` | struct | direct | `HandoffTests.agentAsToolBound`, `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode.description` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode.definition` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode.authorizationRequirement` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode.init(id:description:toolName:childGraph:maxOutputCharacters:)` | init | direct | `HandoffTests.agentAsToolBound`, `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode.execute(state:context:)` | method | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `AgentAsToolNode.call(argumentsJSON:)` | method | direct | `HandoffTests.agentAsToolBound`, `VerificationPersistencePolicyTests.chatMessages` |

### `MultiAgent/SubgraphNode.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SubgraphNode` | struct | direct | `ToolDispatcherTests.testSubgraphNodeExecution` |
| `SubgraphNode.id` | property | none | — |
| `SubgraphNode.description` | property | none | — |
| `SubgraphNode.init(id:description:childGraph:stateToChild:childToState:)` | init | direct | `ToolDispatcherTests.testSubgraphNodeExecution` |
| `SubgraphNode.execute(state:context:)` | method | none | — |
| `ParallelNode` | struct | direct | `ToolDispatcherTests.testParallelNodeExecution` |
| `ParallelNode.id` | property | none | — |
| `ParallelNode.description` | property | none | — |
| `ParallelNode.init(id:description:branches:reducer:)` | init | direct | `ToolDispatcherTests.testParallelNodeExecution` |
| `ParallelNode.execute(state:context:)` | method | none | — |

### `MultiAgent/SupervisorAgent.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentWorker` | struct | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun` |
| `AgentWorker.name` | property | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun` |
| `AgentWorker.roleDescription` | property | none | — |
| `AgentWorker.graph` | property | none | — |
| `AgentWorker.init(name:roleDescription:graph:)` | init | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent` | class | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent.workers` | property | none | — |
| `SupervisorAgent.provider` | property | none | — |
| `SupervisorAgent.init(workers:provider:)` | init | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent.selectWorker(taskDescription:)` | method | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun` |
| `SupervisorAgent.run(initialState:taskDescription:threadId:)` | method | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun` |
| `SwarmOrchestrator` | class | direct | `ExtendedFeaturesTests.testSwarmHandoff`, `HandoffTests.cancellation`, `HandoffTests.chainDepth` (+1) |
| `SwarmOrchestrator.init()` | init | direct | `ExtendedFeaturesTests.testSwarmHandoff`, `HandoffTests.cancellation`, `VerificationPersistencePolicyTests.chatMessages` |
| `SwarmOrchestrator.register(agentName:graph:)` | method | direct | `ExtendedFeaturesTests.testSwarmHandoff`, `HandoffTests.cancellation`, `VerificationPersistencePolicyTests.chatMessages` |
| `SwarmOrchestrator.handoff(from:to:state:threadId:)` | method | direct | `ExtendedFeaturesTests.testSwarmHandoff` |

### `Observability/ExecutionTracer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SpanKind` | enum | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.graph` | enum.case | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.node` | enum.case | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender` (+2) |
| `SpanKind.tool` | enum.case | direct | `EvaluationTests.toolCallSequenceEvaluator`, `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency` (+3) |
| `SpanKind.llm` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues`, `VerificationObservabilityTests.traceSpanComplete`, `VerificationPersistencePolicyTests.chatMessages` |
| `SpanKind.subgraph` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.checkpointer` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanKind.interrupt` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanStatus` | enum | direct | `VerificationObservabilityTests.spanEnumsRawValues` |
| `SpanStatus.pending` | enum.case | direct | `VerificationObservabilityTests.spanEnumsRawValues`, `VerificationObservabilityTests.traceSpanComplete` |
| `SpanStatus.running` | enum.case | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.spanEnumsRawValues` (+1) |
| `SpanStatus.completed` | enum.case | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.executionTracerLifecycle` (+3) |
| `SpanStatus.failed` | enum.case | direct | `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerFailurePaths`, `VerificationObservabilityTests.executionTracerLifecycle` (+3) |
| `SpanStatus.interrupted` | enum.case | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.spanEnumsRawValues` |
| `TraceSpan` | struct | direct | `EvaluationTests.toolCallSequenceEvaluator`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.traceSpanComplete` (+1) |
| `TraceSpan.id` | property | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` (+2) |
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
| `TraceSpan.init(id:parentSpanId:name:kind:status:startTime:endTime:duration:attributes:inputStateSnapshot:outputStateSnapshot:tokenUsage:estimatedCostUSD:errorMessage:)` | init | direct | `EvaluationTests.toolCallSequenceEvaluator`, `VerificationObservabilityTests.runTraceFinalizeAndRender`, `VerificationObservabilityTests.traceSpanComplete` (+1) |
| `TraceSpan.complete(status:output:tokens:costUSD:error:)` | method | direct | `VerificationObservabilityTests.traceSpanComplete` |
| `RunTrace` | struct | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.toolCallSequenceEvaluator`, `GuardrailTests.allowAllPasses` (+5) |
| `RunTrace.id` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.threadId` | property | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.runId` | property | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.entryPoint` | property | direct | `VerificationObservabilityTests.executionTracerLifecycle`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.startTime` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.endTime` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.totalDuration` | property | direct | `VerificationEvaluationTests.runnerAndReport`, `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.status` | property | direct | `VerificationEvaluationTests.runOptions`, `VerificationEvaluationTests.runnerAndReport`, `VerificationEvaluationTests.runnerFailurePaths` (+2) |
| `RunTrace.spans` | property | direct | `EvaluationTests.toolCallSequenceEvaluator`, `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationEvaluationTests.runnerAndReport` (+4) |
| `RunTrace.totalTokens` | property | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` (+1) |
| `RunTrace.totalCostUSD` | property | direct | `ObservabilityTests.tracerCollectsSpansAndExports`, `VerificationObservabilityTests.executionTracerConcurrency`, `VerificationObservabilityTests.executionTracerLifecycle` (+1) |
| `RunTrace.metadata` | property | direct | `VerificationObservabilityTests.runTraceFinalizeAndRender` |
| `RunTrace.init(id:threadId:runId:entryPoint:startTime:endTime:totalDuration:status:spans:totalTokens:totalCostUSD:metadata:)` | init | direct | `EvaluationTests.containsEvaluatorPassing`, `EvaluationTests.toolCallSequenceEvaluator`, `GuardrailTests.allowAllPasses` (+5) |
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
| `ModelPricing` | struct | direct | `ArchonAgentCoverageTests.modelPricingCost`, `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.costCalculator` (+2) |
| `ModelPricing.modelId` | property | direct | `ObservabilityTests.modelPricingCalculations` |
| `ModelPricing.inputCostPer1M` | property | direct | `VerificationObservabilityTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.outputCostPer1M` | property | direct | `VerificationObservabilityTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.cachedInputCostPer1M` | property | direct | `VerificationObservabilityTests.modelPricingCost` |
| `ModelPricing.init(modelId:inputCostPer1M:outputCostPer1M:cachedInputCostPer1M:)` | init | direct | `ArchonAgentCoverageTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingCost`, `VerificationObservabilityTests.modelPricingResolve` |
| `ModelPricing.calculateCost(promptTokens:completionTokens:cachedTokens:)` | method | direct | `ArchonAgentCoverageTests.modelPricingCost`, `ObservabilityTests.modelPricingCalculations`, `VerificationObservabilityTests.costCalculator` (+1) |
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
| `ProviderCostBreakdown` | struct | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.id` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.providerId` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.totalCalls` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.promptTokens` | property | none | — |
| `ProviderCostBreakdown.completionTokens` | property | none | — |
| `ProviderCostBreakdown.totalTokens` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.totalCostUSD` | property | direct | `VerificationObservabilityTests.ledgerAttribution` |
| `ProviderCostBreakdown.init(providerId:totalCalls:promptTokens:completionTokens:totalTokens:totalCostUSD:)` | init | direct | `VerificationObservabilityTests.ledgerAttribution` |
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
| `CheckpointRecord` | struct | direct | `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer`, `CheckpointerTests.testSQLiteCheckpointer` (+6) |
| `CheckpointRecord.id` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.checkpointId` | property | direct | `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer`, `GraphDurabilityTests.testForkReplayDeterministicAndIsolated` (+5) |
| `CheckpointRecord.threadId` | property | direct | `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer`, `GraphDurabilityTests.testForkReplayDeterministicAndIsolated` (+5) |
| `CheckpointRecord.runId` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.nodeId` | property | direct | `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `GraphDurabilityTests.testStalePinnedResumeFailsClosed`, `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.stepIndex` | property | direct | `GraphDurabilityTests.testCancellationLeavesRecoverableCheckpoints`, `VerificationObservabilityTests.replayEngine`, `VerificationPersistencePolicyTests.checkpointRecord` (+1) |
| `CheckpointRecord.timestamp` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointRecord.stateData` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.isInterrupted` | property | direct | `GraphDurabilityTests.testForkReplayDeterministicAndIsolated`, `GraphDurabilityTests.testSQLiteCrashReopenResume`, `VerificationPersistencePolicyTests.checkpointRecord` (+1) |
| `CheckpointRecord.interruptMessage` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointRecord.metadata` | property | direct | `VerificationPersistencePolicyTests.checkpointRecord`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointRecord.init(checkpointId:threadId:runId:nodeId:stepIndex:timestamp:state:isInterrupted:interruptMessage:metadata:)` | init | direct | `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer`, `CheckpointerTests.testSQLiteCheckpointer` (+6) |
| `CheckpointRecord.init(checkpointId:threadId:runId:nodeId:stepIndex:timestamp:stateData:isInterrupted:interruptMessage:metadata:)` | init | direct | `VerificationPersistencePolicyTests.checkpointRecord` |
| `CheckpointRecord.decodeState(as:)` | method | direct | `VerificationObservabilityTests.replayEngine`, `VerificationPersistencePolicyTests.checkpointRecord`, `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint` | struct | none | — |
| `TypedCheckpoint.checkpointId` | property | direct | `VerificationCoreTests.resumeStreamPinned`, `VerificationPersistencePolicyTests.inMemoryCheckpointerContract`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `TypedCheckpoint.threadId` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.runId` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.nodeId` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.stepIndex` | property | direct | `CheckpointerTests.testInMemoryCheckpointer`, `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.timestamp` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.state` | property | direct | `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer`, `CheckpointerTests.testSQLiteCheckpointer` (+4) |
| `TypedCheckpoint.isInterrupted` | property | direct | `VerificationCoreTests.resumeStreamPinned`, `VerificationPersistencePolicyTests.inMemoryCheckpointerContract`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `TypedCheckpoint.interruptMessage` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |
| `TypedCheckpoint.metadata` | property | direct | `VerificationPersistencePolicyTests.inMemoryCheckpointerContract` |

### `Persistence/InMemoryCheckpointer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `InMemoryCheckpointer` | class | direct | `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork`, `ArchonAgentCoverageTests.checkpointerForkMissing` (+17) |
| `InMemoryCheckpointer.init()` | init | direct | `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork`, `ArchonAgentCoverageTests.checkpointerForkMissing` (+17) |
| `InMemoryCheckpointer.save(record:)` | method | direct | `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer`, `ObservabilityTests.stepInspectorDiff` (+2) |
| `InMemoryCheckpointer.getLatest(threadId:as:)` | method | direct | `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork`, `CheckpointerTests.testInMemoryCheckpointer` (+2) |
| `InMemoryCheckpointer.getHistory(threadId:)` | method | direct | `ArchonAgentCoverageTests.checkpointerEmptyThread`, `ArchonAgentCoverageTests.checkpointerFork`, `ArchonAgentCoverageTests.checkpointerIntegration` (+6) |
| `InMemoryCheckpointer.deleteThread(threadId:)` | method | direct | `ArchonAgentCoverageTests.checkpointerFork` |
| `InMemoryCheckpointer.fork(threadId:fromCheckpointId:newThreadId:)` | method | direct | `ArchonAgentCoverageTests.checkpointerFork`, `ArchonAgentCoverageTests.checkpointerForkMissing`, `CheckpointerTests.testInMemoryCheckpointer` (+1) |

### `Persistence/SQLiteCheckpointer.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SQLiteCheckpointer` | class | direct | `CheckpointerTests.testSQLiteCheckpointer`, `GraphDurabilityTests.testSQLiteCrashReopenResume` |
| `SQLiteCheckpointer.init(databasePath:)` | init | direct | `CheckpointerTests.testSQLiteCheckpointer`, `GraphDurabilityTests.testSQLiteCrashReopenResume` |
| `SQLiteCheckpointer.save(record:)` | method | direct | `CheckpointerTests.testSQLiteCheckpointer` |
| `SQLiteCheckpointer.getLatest(threadId:as:)` | method | direct | `CheckpointerTests.testSQLiteCheckpointer` |
| `SQLiteCheckpointer.getHistory(threadId:)` | method | direct | `GraphDurabilityTests.testSQLiteCrashReopenResume` |
| `SQLiteCheckpointer.deleteThread(threadId:)` | method | none | — |
| `SQLiteCheckpointer.fork(threadId:fromCheckpointId:newThreadId:)` | method | none | — |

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
| `CheckpointEntity.init(backingData:)` | init | none | — |
| `CheckpointEntity.persistentBackingData` | property | none | — |
| `CheckpointEntity.schemaMetadata` | type.property | none | — |
| `CheckpointEntity` | class | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.id` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.checkpointId` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.threadId` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.runId` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.nodeId` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.stepIndex` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.timestamp` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.stateData` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity`, `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `CheckpointEntity.isInterrupted` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.interruptMessage` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.metadataJSON` | property | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `CheckpointEntity.init(id:checkpointId:threadId:runId:nodeId:stepIndex:timestamp:stateData:isInterrupted:interruptMessage:metadataJSON:)` | init | direct | `VerificationPersistencePolicyTests.checkpointEntity` |
| `SwiftDataCheckpointer.init(modelContainer:)` | init | none | — |
| `SwiftDataCheckpointer.modelContainer` | property | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.modelExecutor` | property | none | — |
| `SwiftDataCheckpointer` | class | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer`, `VerificationPersistencePolicyTests.swiftDataGraphIntegration` |
| `SwiftDataCheckpointer.inMemory()` | type.method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer`, `VerificationPersistencePolicyTests.swiftDataGraphIntegration` |
| `SwiftDataCheckpointer.save(record:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.getLatest(threadId:as:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer`, `VerificationPersistencePolicyTests.swiftDataGraphIntegration` |
| `SwiftDataCheckpointer.getHistory(threadId:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.deleteThread(threadId:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |
| `SwiftDataCheckpointer.fork(threadId:fromCheckpointId:newThreadId:)` | method | direct | `VerificationPersistencePolicyTests.swiftDataCheckpointer` |

### `Persistence/TimeTravelEngine.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `TimeTravelEngine` | class | direct | `TimeTravelTests.testTimeTravelAndFork` |
| `TimeTravelEngine.init(checkpointer:)` | init | direct | `TimeTravelTests.testTimeTravelAndFork` |
| `TimeTravelEngine.fetchHistory(threadId:)` | method | none | — |
| `TimeTravelEngine.inspectState(at:threadId:as:)` | method | direct | `TimeTravelTests.testTimeTravelAndFork` |
| `TimeTravelEngine.branch(fromCheckpointId:onThread:newThreadId:)` | method | direct | `TimeTravelTests.testTimeTravelAndFork` |

### `Providers/AdaptiveModelCatalog.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AdaptiveModelSource` | enum | none | — |
| `AdaptiveModelSource.mlx(source:extraEOSTokens:)` | enum.case | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` (+2) |
| `AdaptiveModelSource.coreAI(source:computeUnit:)` | enum.case | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` |
| `AdaptiveModelSelectionError` | enum | direct | `Group1RuntimeHardeningTests.explicitGemmaRespectsAvailableHeadroom`, `Group1RuntimeHardeningTests.unavailableBackendFailsClosed` |
| `AdaptiveModelSelectionError.noCompatibleCandidate` | enum.case | none | — |
| `AdaptiveModelSelectionError.errorDescription` | property | none | — |
| `AdaptiveModelCandidate` | struct | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` (+2) |
| `AdaptiveModelCandidate.id` | property | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.loadsFromCatalogProvider` (+2) |
| `AdaptiveModelCandidate.name` | property | direct | `Group1RuntimeHardeningTests.duplicateIdentifiersKeepFirst` |
| `AdaptiveModelCandidate.family` | property | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.loadsFromCatalogProvider`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` |
| `AdaptiveModelCandidate.source` | property | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` |
| `AdaptiveModelCandidate.capabilities` | property | none | — |
| `AdaptiveModelCandidate.estimatedMemoryBytes` | property | none | — |
| `AdaptiveModelCandidate.modelSizeBytes` | property | none | — |
| `AdaptiveModelCandidate.parameterCount` | property | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` |
| `AdaptiveModelCandidate.maxContextTokens` | property | none | — |
| `AdaptiveModelCandidate.minimumSystemRAMGB` | property | none | — |
| `AdaptiveModelCandidate.estimatedQualityScore` | property | none | — |
| `AdaptiveModelCandidate.estimatedTokensPerSecond` | property | none | — |
| `AdaptiveModelCandidate.estimatedPromptTokensPerSecond` | property | none | — |
| `AdaptiveModelCandidate.estimatedEnergyEfficiencyScore` | property | none | — |
| `AdaptiveModelCandidate.estimatedThermalScore` | property | none | — |
| `AdaptiveModelCandidate.supportedPlatforms` | property | none | — |
| `AdaptiveModelCandidate.licenseIdentifier` | property | none | — |
| `AdaptiveModelCandidate.init(id:name:family:source:capabilities:estimatedMemoryBytes:modelSizeBytes:parameterCount:maxContextTokens:minimumSystemRAMGB:estimatedQualityScore:estimatedTokensPerSecond:estimatedPromptTokensPerSecond:estimatedEnergyEfficiencyScore:estimatedThermalScore:supportedPlatforms:licenseIdentifier:)` | init | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` (+2) |
| `AdaptiveModelCandidate.init(descriptor:variant:extraEOSTokens:)` | init | none | — |
| `AdaptiveModelCatalog` | struct | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` (+5) |
| `AdaptiveModelCatalog.candidates` | property | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.loadsFromCatalogProvider`, `Group1RuntimeHardeningTests.duplicateIdentifiersKeepFirst` |
| `AdaptiveModelCatalog.init(candidates:)` | init | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` (+3) |
| `AdaptiveModelCatalog.init(descriptors:extraEOSTokensByModelID:)` | init | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors` |
| `AdaptiveModelCatalog.load(from:request:extraEOSTokensByModelID:)` | type.method | direct | `AdaptiveModelCatalogTests.loadsFromCatalogProvider` |
| `AdaptiveModelCatalog.builtIn` | type.property | none | — |
| `AdaptiveModelCatalog.appending(_:)` | method | none | — |
| `AdaptiveModelCatalog.resolve(for:preference:runtime:minimumContextTokens:)` | method | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` |

### `Providers/AnthropicProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AnthropicProvider` | class | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `AnthropicProvider.id` | property | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `AnthropicProvider.capabilities` | property | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `AnthropicProvider.endpoint` | property | none | — |
| `AnthropicProvider.model` | property | none | — |
| `AnthropicProvider.init(apiKey:model:endpoint:capabilities:urlSession:)` | init | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `AnthropicProvider.generate(prompt:tools:options:)` | method | none | — |
| `AnthropicProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/AppleFoundationModelProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AppleFoundationModelError` | enum | direct | `Group1RuntimeHardeningTests.contextWindowExceededBeforeRuntime`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed`, `Group1RuntimeHardeningTests.streamRejectsOversizedPrompt` (+2) |
| `AppleFoundationModelError.modelUnavailable` | enum.case | none | — |
| `AppleFoundationModelError.hardwareAccelerationFailed(_:)` | enum.case | none | — |
| `AppleFoundationModelError.contextWindowExceeded` | enum.case | direct | `Group1RuntimeHardeningTests.contextWindowExceededBeforeRuntime`, `Group1RuntimeHardeningTests.streamRejectsOversizedPrompt` |
| `AppleFoundationModelError.emptyPrompt` | enum.case | direct | `Group1RuntimeHardeningTests.whitespacePromptFailsClosed` |
| `AppleFoundationModelError.toolCallingUnsupported` | enum.case | none | — |
| `AppleFoundationModelError.invalidOptions(_:)` | enum.case | direct | `Group1RuntimeHardeningTests.invalidOptionsFailClosed` |
| `AppleFoundationModelError.errorDescription` | property | none | — |
| `AppleFoundationModelRuntimeResponse` | struct | direct | `Group1RuntimeHardeningTests.contextWindowExceededBeforeRuntime`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed`, `Group1RuntimeHardeningTests.streamRejectsOversizedPrompt` (+2) |
| `AppleFoundationModelRuntimeResponse.text` | property | none | — |
| `AppleFoundationModelRuntimeResponse.usage` | property | none | — |
| `AppleFoundationModelRuntimeResponse.init(text:usage:)` | init | direct | `Group1RuntimeHardeningTests.contextWindowExceededBeforeRuntime`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed`, `Group1RuntimeHardeningTests.streamRejectsOversizedPrompt` (+2) |
| `AppleFoundationModelRuntime` | protocol | fixture | fixture: `Group1RuntimeHardeningTests:Group1RuntimeHardeningTests.swift`, `MultiProviderTests:MultiProviderTests.swift` |
| `AppleFoundationModelRuntime.isAvailable` | property | fixture | fixture: `Group1RuntimeHardeningTests:Group1RuntimeHardeningTests.swift`, `MultiProviderTests:MultiProviderTests.swift` |
| `AppleFoundationModelRuntime.respond(systemInstructions:prompt:options:)` | method | fixture | fixture: `Group1RuntimeHardeningTests:respond`, `MultiProviderTests:respond` |
| `AppleFoundationModelRuntime.stream(systemInstructions:prompt:options:)` | method | fixture | fixture: `Group1RuntimeHardeningTests:stream`, `MultiProviderTests:stream` |
| `AppleFoundationModelProvider` | class | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun`, `Group1RuntimeHardeningTests.contextWindowExceededBeforeRuntime`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed` (+6) |
| `AppleFoundationModelProvider.id` | property | none | — |
| `AppleFoundationModelProvider.capabilities` | property | none | — |
| `AppleFoundationModelProvider.default` | type.property | none | — |
| `AppleFoundationModelProvider.isAvailable` | type.property | none | — |
| `AppleFoundationModelProvider.init(id:capabilities:simulatedDelay:mockResponses:runtime:)` | init | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun`, `Group1RuntimeHardeningTests.contextWindowExceededBeforeRuntime`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed` (+6) |
| `AppleFoundationModelProvider.registerMockResponse(forPromptContaining:response:)` | method | direct | `ExtendedFeaturesTests.testSupervisorSelectionAndRun`, `MultiProviderTests.testAppleFoundationModelGeneration` |
| `AppleFoundationModelProvider.generate(prompt:tools:options:)` | method | direct | `Group1RuntimeHardeningTests.invalidOptionsFailClosed`, `MultiProviderTests.testAppleFoundationModelRejectsUnrepresentableTools` |
| `AppleFoundationModelProvider.stream(prompt:tools:options:)` | method | direct | `Group1RuntimeHardeningTests.invalidOptionsFailClosed` |

### `Providers/ChatMessage.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MessageRole` | enum | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageRole.system` | enum.case | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `VerificationEvaluationTests.llmAsJudge`, `VerificationPersistencePolicyTests.chatMessages` (+1) |
| `MessageRole.developer` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageRole.user` | enum.case | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `RealtimeSessionTests.geminiAttachmentParts`, `RealtimeSessionTests.openAIAttachmentBody` (+3) |
| `MessageRole.assistant` | enum.case | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `RealtimeSessionTests.textBargeIn` (+4) |
| `MessageRole.tool` | enum.case | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall` | struct | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+19) |
| `ToolCall.id` | property | direct | `ToolDispatcherTests.untrustedContextRequiresApproval`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall.name` | property | direct | `ToolDispatcherTests.untrustedContextRequiresApproval`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall.arguments` | property | direct | `ToolDispatcherTests.untrustedContextRequiresApproval`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall.userApproved` | property | direct | `ToolDispatcherTests.serializedApprovalIsIgnored`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCall.init(id:name:arguments:userApproved:)` | init | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+19) |
| `ToolCall.init(from:)` | init | none | — |
| `ToolCallChunk` | struct | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.index` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.id` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.name` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta`, `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.argumentsDelta` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ToolCallChunk.init(index:id:name:argumentsDelta:)` | init | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageAttachment` | struct | direct | `RealtimeSessionTests.geminiAttachmentParts`, `RealtimeSessionTests.openAIAttachmentBody`, `VerificationPersistencePolicyTests.chatMessages` (+1) |
| `MessageAttachment.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageAttachment.kind` | property | direct | `RealtimeSessionTests.framesToVisionProvider`, `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.mimeType` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.data` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.capturedAt` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `MessageAttachment.init(id:kind:mimeType:data:capturedAt:)` | init | direct | `RealtimeSessionTests.geminiAttachmentParts`, `RealtimeSessionTests.openAIAttachmentBody`, `VerificationPersistencePolicyTests.chatMessages` (+1) |
| `MessageProvenance` | enum | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.system` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.user` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.assistant` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `MessageProvenance.tool` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationToolsTests.authorizationPolicy`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `MessageProvenance.untrustedExternal` | enum.case | direct | `ToolDispatcherTests.importedMCPToolsAreUntrusted`, `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls`, `ToolDispatcherTests.untrustedContextRequiresApproval` (+6) |
| `ChatMessage` | struct | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `Group1RuntimeHardeningTests.estimateIsDeterministic` (+9) |
| `ChatMessage.id` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.role` | property | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `RealtimeSessionTests.textBargeIn` (+5) |
| `ChatMessage.content` | property | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `GraphDurabilityTests.testLedgerCollisionFailsClosed` (+24) |
| `ChatMessage.toolCalls` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.toolCallId` | property | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` (+1) |
| `ChatMessage.attachments` | property | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.provenance` | property | direct | `ToolDispatcherTests.importedMCPToolsAreUntrusted`, `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls`, `ToolDispatcherTests.webSearchResultsAreUntrusted` (+3) |
| `ChatMessage.timestamp` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `ChatMessage.init(id:role:content:toolCalls:toolCallId:attachments:provenance:timestamp:)` | init | direct | `RealtimeSessionTests.geminiAttachmentParts`, `RealtimeSessionTests.openAIAttachmentBody`, `VerificationPersistencePolicyTests.chatMessages` (+1) |
| `ChatMessage.isUntrustedExternalContent` | property | direct | `VerificationPersistencePolicyTests.chatMessages` |
| `ChatMessage.system(_:)` | type.method | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `MultiProviderTests.delegatesToRuntime`, `UnifiedAIProviderTests.foundationModelsBridgeFormatting` (+1) |
| `ChatMessage.user(_:)` | type.method | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `CloudInferenceProvidersTests.azureHeader`, `CloudInferenceProvidersTests.bearerDefault` (+41) |
| `ChatMessage.assistant(_:toolCalls:)` | type.method | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `UnifiedAIProviderTests.foundationModelsBridgeFormatting`, `VerificationPersistencePolicyTests.chatMessages` |
| `ChatMessage.toolResult(_:toolCallId:provenance:)` | type.method | direct | `ArchonAgentCoverageTests.chatMessageFactories`, `ToolDispatcherTests.untrustedContextRequiresApproval`, `VerificationPersistencePolicyTests.chatMessages` (+1) |

### `Providers/CloudInferenceProviders.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CerebrasProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `CerebrasProvider.id` | property | none | — |
| `CerebrasProvider.capabilities` | property | none | — |
| `CerebrasProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `CerebrasProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `CerebrasProvider.generate(prompt:tools:options:)` | method | none | — |
| `CerebrasProvider.stream(prompt:tools:options:)` | method | none | — |
| `SambaNovaProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `SambaNovaProvider.id` | property | none | — |
| `SambaNovaProvider.capabilities` | property | none | — |
| `SambaNovaProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `SambaNovaProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `SambaNovaProvider.generate(prompt:tools:options:)` | method | none | — |
| `SambaNovaProvider.stream(prompt:tools:options:)` | method | none | — |
| `GroqProvider` | class | direct | `CloudInferenceProvidersTests.bearerDefault`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` (+2) |
| `GroqProvider.id` | property | none | — |
| `GroqProvider.capabilities` | property | none | — |
| `GroqProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `GroqProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.bearerDefault`, `CloudInferenceProvidersTests.fixedEndpoints`, `CloudInferenceProvidersTests.zeroCloudRefusal` (+1) |
| `GroqProvider.generate(prompt:tools:options:)` | method | direct | `CloudInferenceProvidersTests.bearerDefault`, `CloudInferenceProvidersTests.zeroCloudRefusal` |
| `GroqProvider.stream(prompt:tools:options:)` | method | direct | `VerificationCloudProvidersTests.streamCancellation` |
| `AzureOpenAIProvider` | class | direct | `CloudInferenceProvidersTests.azureEndpoint`, `CloudInferenceProvidersTests.azureHeader` |
| `AzureOpenAIProvider.id` | property | direct | `CloudInferenceProvidersTests.azureEndpoint` |
| `AzureOpenAIProvider.capabilities` | property | none | — |
| `AzureOpenAIProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.azureEndpoint` |
| `AzureOpenAIProvider.init(apiKey:resource:deployment:model:apiVersion:urlSession:)` | init | direct | `CloudInferenceProvidersTests.azureEndpoint`, `CloudInferenceProvidersTests.azureHeader` |
| `AzureOpenAIProvider.generate(prompt:tools:options:)` | method | direct | `CloudInferenceProvidersTests.azureHeader` |
| `AzureOpenAIProvider.stream(prompt:tools:options:)` | method | none | — |
| `DeepInfraProvider` | class | direct | `CloudInferenceProvidersTests.deepInfraTiers`, `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `DeepInfraProvider.turboDefaultModel` | type.property | direct | `CloudInferenceProvidersTests.deepInfraTiers`, `CloudInferenceProvidersTests.factoryCoverage` |
| `DeepInfraProvider.baseDefaultModel` | type.property | fixture | fixture: `VerificationCloudProvidersTests:openAICompatibleCases` |
| `DeepInfraProvider.id` | property | direct | `CloudInferenceProvidersTests.deepInfraTiers` |
| `DeepInfraProvider.capabilities` | property | none | — |
| `DeepInfraProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.deepInfraTiers`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `DeepInfraProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.deepInfraTiers`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `DeepInfraProvider.generate(prompt:tools:options:)` | method | none | — |
| `DeepInfraProvider.stream(prompt:tools:options:)` | method | none | — |
| `CrusoeProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `CrusoeProvider.id` | property | none | — |
| `CrusoeProvider.capabilities` | property | none | — |
| `CrusoeProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `CrusoeProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `CrusoeProvider.generate(prompt:tools:options:)` | method | none | — |
| `CrusoeProvider.stream(prompt:tools:options:)` | method | none | — |
| `NebiusProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `NebiusProvider.id` | property | none | — |
| `NebiusProvider.capabilities` | property | none | — |
| `NebiusProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `NebiusProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `NebiusProvider.generate(prompt:tools:options:)` | method | none | — |
| `NebiusProvider.stream(prompt:tools:options:)` | method | none | — |
| `BasetenProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `BasetenProvider.id` | property | none | — |
| `BasetenProvider.capabilities` | property | none | — |
| `BasetenProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `BasetenProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `BasetenProvider.generate(prompt:tools:options:)` | method | none | — |
| `BasetenProvider.stream(prompt:tools:options:)` | method | none | — |
| `GoogleVertexProvider` | class | direct | `CloudInferenceProvidersTests.vertexEndpoint`, `CloudInferenceProvidersTests.zeroCloudRefusal`, `VerificationCloudProvidersTests.vertexGenerateAndStream` (+1) |
| `GoogleVertexProvider.id` | property | direct | `CloudInferenceProvidersTests.vertexEndpoint`, `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `GoogleVertexProvider.capabilities` | property | direct | `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `GoogleVertexProvider.baseURL` | property | direct | `CloudInferenceProvidersTests.vertexEndpoint` |
| `GoogleVertexProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.vertexEndpoint`, `CloudInferenceProvidersTests.zeroCloudRefusal`, `VerificationCloudProvidersTests.vertexGenerateAndStream` (+1) |
| `GoogleVertexProvider.generate(prompt:tools:options:)` | method | direct | `CloudInferenceProvidersTests.zeroCloudRefusal`, `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `GoogleVertexProvider.stream(prompt:tools:options:)` | method | direct | `VerificationCloudProvidersTests.vertexGenerateAndStream` |
| `ParasailProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `ParasailProvider.id` | property | none | — |
| `ParasailProvider.capabilities` | property | none | — |
| `ParasailProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `ParasailProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `ParasailProvider.generate(prompt:tools:options:)` | method | none | — |
| `ParasailProvider.stream(prompt:tools:options:)` | method | none | — |
| `BedrockProvider` | class | direct | `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.id` | property | direct | `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.capabilities` | property | none | — |
| `BedrockProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.init(apiKey:model:region:urlSession:)` | init | direct | `CloudInferenceProvidersTests.bedrockEndpoint` |
| `BedrockProvider.generate(prompt:tools:options:)` | method | none | — |
| `BedrockProvider.stream(prompt:tools:options:)` | method | none | — |
| `TogetherProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `TogetherProvider.id` | property | none | — |
| `TogetherProvider.capabilities` | property | none | — |
| `TogetherProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `TogetherProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `TogetherProvider.generate(prompt:tools:options:)` | method | none | — |
| `TogetherProvider.stream(prompt:tools:options:)` | method | none | — |
| `ScalewayProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `ScalewayProvider.id` | property | none | — |
| `ScalewayProvider.capabilities` | property | none | — |
| `ScalewayProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `ScalewayProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `ScalewayProvider.generate(prompt:tools:options:)` | method | none | — |
| `ScalewayProvider.stream(prompt:tools:options:)` | method | none | — |
| `NovitaProvider` | class | direct | `CloudInferenceProvidersTests.factoryCoverage`, `CloudInferenceProvidersTests.fixedEndpoints` |
| `NovitaProvider.id` | property | none | — |
| `NovitaProvider.capabilities` | property | none | — |
| `NovitaProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `NovitaProvider.init(apiKey:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.fixedEndpoints` |
| `NovitaProvider.generate(prompt:tools:options:)` | method | none | — |
| `NovitaProvider.stream(prompt:tools:options:)` | method | none | — |
| `CoreWeaveProvider` | class | direct | `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.id` | property | direct | `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.capabilities` | property | none | — |
| `CoreWeaveProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.init(apiKey:model:endpoint:urlSession:)` | init | direct | `CloudInferenceProvidersTests.coreWeaveEndpoint` |
| `CoreWeaveProvider.generate(prompt:tools:options:)` | method | none | — |
| `CoreWeaveProvider.stream(prompt:tools:options:)` | method | none | — |
| `CloudflareProvider` | class | direct | `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.id` | property | direct | `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.capabilities` | property | none | — |
| `CloudflareProvider.endpoint` | property | direct | `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.init(apiKey:accountID:model:urlSession:)` | init | direct | `CloudInferenceProvidersTests.cloudflareEndpoint` |
| `CloudflareProvider.generate(prompt:tools:options:)` | method | none | — |
| `CloudflareProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/CoreAIModelRuntime.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CoreAIModelFunctionDescriptor` | struct | none | — |
| `CoreAIModelFunctionDescriptor.name` | property | none | — |
| `CoreAIModelFunctionDescriptor.inputNames` | property | none | — |
| `CoreAIModelFunctionDescriptor.stateNames` | property | none | — |
| `CoreAIModelFunctionDescriptor.outputNames` | property | none | — |
| `CoreAIModelFunctionDescriptor.init(name:inputNames:stateNames:outputNames:)` | init | none | — |
| `CoreAIModelMetadata` | struct | none | — |
| `CoreAIModelMetadata.author` | property | none | — |
| `CoreAIModelMetadata.license` | property | none | — |
| `CoreAIModelMetadata.description` | property | none | — |
| `CoreAIModelMetadata.creationDate` | property | none | — |
| `CoreAIModelMetadata.init(author:license:description:creationDate:)` | init | none | — |
| `CoreAIModelInspection` | struct | none | — |
| `CoreAIModelInspection.sourceIdentifier` | property | none | — |
| `CoreAIModelInspection.resolvedURL` | property | none | — |
| `CoreAIModelInspection.metadata` | property | none | — |
| `CoreAIModelInspection.functions` | property | none | — |
| `CoreAIModelInspection.loadedFunctionNames` | property | none | — |
| `CoreAIModelInspection.init(sourceIdentifier:resolvedURL:metadata:functions:loadedFunctionNames:)` | init | none | — |
| `CoreAIModelRuntime` | class | fixture | fixture: `CoreAIProviderTests:generate`, `CoreAIProviderTests:stream` |
| `CoreAIModelRuntime.init()` | init | none | — |
| `CoreAIModelRuntime.isAvailable` | property | none | — |
| `CoreAIModelRuntime.inspect(source:)` | method | none | — |
| `CoreAIModelRuntime.prepare(source:computeUnit:)` | method | none | — |
| `CoreAIModelRuntime.loadFunction(named:source:computeUnit:)` | method | none | — |
| `CoreAIModelRuntime.unload(source:)` | method | none | — |
| `CoreAIModelRuntimeAdapter` | class | direct | `ModelRoutingTests.acceptsCoreAIBundleArtifact`, `ModelRoutingTests.rejectsNonCoreAIArtifact` |
| `CoreAIModelRuntimeAdapter.init(runtime:computeUnit:)` | init | direct | `ModelRoutingTests.acceptsCoreAIBundleArtifact`, `ModelRoutingTests.rejectsNonCoreAIArtifact` |
| `CoreAIModelRuntimeAdapter.load(model:)` | method | direct | `ModelRoutingTests.acceptsCoreAIBundleArtifact`, `ModelRoutingTests.rejectsNonCoreAIArtifact` |
| `CoreAIModelRuntimeAdapter.unload(model:)` | method | none | — |

### `Providers/CoreAIProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CoreAIComputeUnit` | enum | fixture | fixture: `CoreAIProviderTests:generate`, `CoreAIProviderTests:stream` |
| `CoreAIComputeUnit.neuralEngineFirst` | enum.case | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `CoreAIProviderTests.coreAIInitialization` |
| `CoreAIComputeUnit.gpuFirst` | enum.case | none | — |
| `CoreAIComputeUnit.all` | enum.case | none | — |
| `CoreAIModelSource` | enum | fixture | fixture: `CoreAIProviderTests:generate`, `CoreAIProviderTests:stream` |
| `CoreAIModelSource.bundledAsset(named:)` | enum.case | direct | `CoreAIProviderTests.modelSourceVariants`, `CoreAIProviderTests.onDeviceExplicitCoreAISource` |
| `CoreAIModelSource.localDirectory(_:)` | enum.case | direct | `CoreAIProviderTests.modelSourceVariants`, `CoreAIProviderTests.rejectsUncataloguedCoreAIAssetBeforePreparation` |
| `CoreAIModelSource.modelIdentifier(_:)` | enum.case | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `CoreAIProviderTests.explicitTextGenerationAdapter`, `Group1RuntimeHardeningTests.contextWindowExceeded` (+1) |
| `CoreAIModelSource.identifier` | property | none | — |
| `CoreAIProviderError` | enum | direct | `CoreAIProviderTests.coreAIToolDispatch`, `CoreAIProviderTests.emptyPromptValidation`, `CoreAIProviderTests.missingTextGenerationAdapter` (+8) |
| `CoreAIProviderError.modelNotFound(_:)` | enum.case | none | — |
| `CoreAIProviderError.invalidModelAsset(_:)` | enum.case | none | — |
| `CoreAIProviderError.compilationFailed(_:)` | enum.case | none | — |
| `CoreAIProviderError.functionNotFound(_:)` | enum.case | none | — |
| `CoreAIProviderError.contextWindowExceeded(_:_:)` | enum.case | direct | `Group1RuntimeHardeningTests.contextWindowExceeded` |
| `CoreAIProviderError.emptyPrompt` | enum.case | direct | `Group1RuntimeHardeningTests.streamValidatesBeforeAdapter`, `Group1RuntimeHardeningTests.whitespacePromptFailsClosed` |
| `CoreAIProviderError.sourceUnsupported(_:)` | enum.case | direct | `CoreAIProviderTests.unsupportedModelIdentifier` |
| `CoreAIProviderError.runtimeUnavailable(_:)` | enum.case | none | — |
| `CoreAIProviderError.memoryEstimateUnavailable` | enum.case | direct | `CoreAIProviderTests.rejectsUncataloguedCoreAIAssetBeforePreparation` |
| `CoreAIProviderError.insufficientMemory(predictedPeakBytes:availableBudgetBytes:)` | enum.case | none | — |
| `CoreAIProviderError.textGenerationAdapterRequired` | enum.case | direct | `CoreAIProviderTests.missingTextGenerationAdapter` |
| `CoreAIProviderError.toolCallingUnsupported` | enum.case | direct | `Group1RuntimeHardeningTests.streamRejectsToolsWithoutAdapter` |
| `CoreAIProviderError.invalidOptions(_:)` | enum.case | direct | `Group1RuntimeHardeningTests.invalidOptionsFailClosed` |
| `CoreAIProviderError.errorDescription` | property | none | — |
| `CoreAITextGenerationAdapter` | protocol | fixture | fixture: `CoreAIProviderTests:CoreAIProviderTests.swift`, `Group1RuntimeHardeningTests:Group1RuntimeHardeningTests.swift` |
| `CoreAITextGenerationAdapter.generate(source:computeUnit:runtime:prompt:tools:options:)` | method | fixture | fixture: `CoreAIProviderTests:generate`, `Group1RuntimeHardeningTests:generate` |
| `CoreAITextGenerationAdapter.stream(source:computeUnit:runtime:prompt:tools:options:)` | method | fixture | fixture: `CoreAIProviderTests:stream`, `Group1RuntimeHardeningTests:stream` |
| `CoreAIProvider` | class | direct | `CoreAIProviderTests.coreAIGeneration`, `CoreAIProviderTests.coreAIInitialization`, `CoreAIProviderTests.coreAIStreaming` (+12) |
| `CoreAIProvider.id` | property | direct | `CoreAIProviderTests.coreAIInitialization`, `CoreAIProviderTests.modelSourceVariants` |
| `CoreAIProvider.capabilities` | property | direct | `CoreAIProviderTests.coreAIInitialization` |
| `CoreAIProvider.modelSource` | property | none | — |
| `CoreAIProvider.computeUnit` | property | direct | `CoreAIProviderTests.coreAIInitialization` |
| `CoreAIProvider.modelRuntime` | property | none | — |
| `CoreAIProvider.predictedPeakMemoryBytes` | property | none | — |
| `CoreAIProvider.default` | type.property | none | — |
| `CoreAIProvider.isAvailable` | type.property | none | — |
| `CoreAIProvider.init(model:computeUnit:capabilities:simulatedDelay:mockResponses:textGenerationAdapter:modelRuntime:predictedPeakMemoryBytes:)` | init | direct | `CoreAIProviderTests.coreAIGeneration`, `CoreAIProviderTests.coreAIInitialization`, `CoreAIProviderTests.coreAIStreaming` (+7) |
| `CoreAIProvider.init(source:computeUnit:capabilities:simulatedDelay:mockResponses:textGenerationAdapter:modelRuntime:predictedPeakMemoryBytes:)` | init | direct | `CoreAIProviderTests.explicitTextGenerationAdapter`, `CoreAIProviderTests.modelSourceVariants`, `CoreAIProviderTests.rejectsUncataloguedCoreAIAssetBeforePreparation` (+2) |
| `CoreAIProvider.init(variant:computeUnit:simulatedDelay:)` | init | none | — |
| `CoreAIProvider.registerMockResponse(forPromptContaining:response:)` | method | direct | `CoreAIProviderTests.coreAIGeneration`, `CoreAIProviderTests.coreAIStreaming`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed` |
| `CoreAIProvider.inspectAsset()` | method | direct | `CoreAIProviderTests.unsupportedModelIdentifier` |
| `CoreAIProvider.prepare()` | method | direct | `CoreAIProviderTests.rejectsUncataloguedCoreAIAssetBeforePreparation` |
| `CoreAIProvider.unload()` | method | none | — |
| `CoreAIProvider.generate(prompt:tools:options:)` | method | direct | `CoreAIProviderTests.coreAIToolDispatch`, `CoreAIProviderTests.emptyPromptValidation`, `CoreAIProviderTests.explicitTextGenerationAdapter` (+1) |
| `CoreAIProvider.stream(prompt:tools:options:)` | method | direct | `Group1RuntimeHardeningTests.streamRejectsToolsWithoutAdapter` |

### `Providers/DeviceHardwareProfile.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ApplePlatformKind` | enum | direct | `OnDeviceModelSelectorTests.classifiesVisionOS` |
| `ApplePlatformKind.iOS` | enum.case | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+1) |
| `ApplePlatformKind.iPadOS` | enum.case | direct | `OnDeviceModelSelectorTests.iPadOSPlatformRouting` |
| `ApplePlatformKind.macOS` | enum.case | direct | `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `Group1RuntimeHardeningTests.duplicateIdentifiersKeepFirst` (+4) |
| `ApplePlatformKind.visionOS` | enum.case | direct | `OnDeviceModelSelectorTests.classifiesVisionOS` |
| `HardwareMemoryTier` | enum | none | — |
| `HardwareMemoryTier.ultraLight` | enum.case | direct | `OnDeviceModelSelectorTests.classifiesIPhone12Base`, `OnDeviceModelSelectorTests.ultraLightTierSizing` |
| `HardwareMemoryTier.balanced` | enum.case | direct | `OnDeviceModelSelectorTests.balancedTierSizing`, `OnDeviceModelSelectorTests.classifiesIPhone14Pro` |
| `HardwareMemoryTier.performance` | enum.case | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesVisionOS`, `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` (+1) |
| `DeviceHardwareProfile` | struct | direct | `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+10) |
| `DeviceHardwareProfile.platform` | property | direct | `OnDeviceModelSelectorTests.classifiesVisionOS`, `OnDeviceModelSelectorTests.iPadOSPlatformRouting`, `OnDeviceModelSelectorTests.macOSPlatformRouting` |
| `DeviceHardwareProfile.physicalMemoryBytes` | property | none | — |
| `DeviceHardwareProfile.physicalMemoryGB` | property | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesIPhone12Base`, `OnDeviceModelSelectorTests.classifiesIPhone14Pro` (+1) |
| `DeviceHardwareProfile.appProcessMemoryLimitBytes` | property | none | — |
| `DeviceHardwareProfile.appProcessMemoryLimitGB` | property | direct | `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `DeviceHardwareProfile.availableProcessMemoryBytes` | property | none | — |
| `DeviceHardwareProfile.modelMemoryBudgetFraction` | property | direct | `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `DeviceHardwareProfile.safeModelMemoryBudgetBytes` | property | direct | `OnDeviceModelSelectorTests.keepsIPhone16LoadGateConsistentWithCatalogPreflight` |
| `DeviceHardwareProfile.safeModelMemoryBudgetMB` | property | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists`, `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `DeviceHardwareProfile.effectiveModelMemoryBudgetBytes(dynamicRecommendationBytes:profile:)` | type.method | direct | `OnDeviceModelSelectorTests.keepsIPhone16LoadGateConsistentWithCatalogPreflight` |
| `DeviceHardwareProfile.currentEffectiveModelMemoryBudgetBytes` | type.property | none | — |
| `DeviceHardwareProfile.processorCount` | property | none | — |
| `DeviceHardwareProfile.memoryTier` | property | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesIPhone12Base`, `OnDeviceModelSelectorTests.classifiesIPhone14Pro` (+2) |
| `DeviceHardwareProfile.isAppleFoundationModelSupported` | property | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.classifiesIPhone12Base`, `OnDeviceModelSelectorTests.classifiesIPhone14Pro` |
| `DeviceHardwareProfile.isCoreAISupported` | property | none | — |
| `DeviceHardwareProfile.init(platform:physicalMemoryBytes:appProcessMemoryLimitBytes:availableProcessMemoryBytes:modelMemoryBudgetFraction:processorCount:isAppleFoundationModelSupported:isCoreAISupported:)` | init | direct | `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+5) |
| `DeviceHardwareProfile.current` | type.property | none | — |
| `DeviceHardwareProfile.iPhone12Base` | type.property | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+6) |
| `DeviceHardwareProfile.iPhone14Pro` | type.property | direct | `OnDeviceModelSelectorTests.classifiesIPhone14Pro`, `OnDeviceModelSelectorTests.processMemoryHeadroomBudget`, `OnDeviceModelSelectorTests.routesToMLXGemma4OnIPhone14Pro` |
| `DeviceHardwareProfile.iPhone15Pro` | type.property | direct | `OnDeviceModelSelectorTests.classifiesHighMemoryDevices`, `OnDeviceModelSelectorTests.generationWithAppleFoundationModel`, `OnDeviceModelSelectorTests.keepsIPhone16LoadGateConsistentWithCatalogPreflight` (+1) |
| `DeviceHardwareProfile.iPhone17Pro` | type.property | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` |
| `DeviceHardwareProfile.iPadEntry` | type.property | direct | `OnDeviceModelSelectorTests.iPadOSPlatformRouting` |
| `DeviceHardwareProfile.iPadProM2` | type.property | direct | `OnDeviceModelSelectorTests.iPadOSPlatformRouting` |
| `DeviceHardwareProfile.macIntelLegacy` | type.property | direct | `OnDeviceModelSelectorTests.macOSPlatformRouting` |
| `DeviceHardwareProfile.macAppleSilicon` | type.property | direct | `CoreAIProviderTests.staticFactoryMethods`, `Group1RuntimeHardeningTests.explicitGemmaRoutesWhenHealthy`, `OnDeviceModelSelectorTests.classifiesHighMemoryDevices` (+1) |

### `Providers/FoundationModelsBridge.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `FoundationModelsBridge` | class | direct | `UnifiedAIProviderTests.foundationModelsBridgeFormatting` |
| `FoundationModelsBridge.describe(provider:)` | type.method | none | — |
| `FoundationModelsBridge.formatTranscript(for:)` | type.method | direct | `UnifiedAIProviderTests.foundationModelsBridgeFormatting` |
| `FoundationModelsBridge.exportToolsSchema(from:)` | type.method | direct | `UnifiedAIProviderTests.foundationModelsBridgeFormatting` |

### `Providers/FoundationModelsRuntime.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `FoundationModelsRuntime` | struct | none | — |
| `FoundationModelsRuntime.init()` | init | none | — |
| `FoundationModelsRuntime.isAvailable` | property | none | — |
| `FoundationModelsRuntime.respond(systemInstructions:prompt:options:)` | method | none | — |
| `FoundationModelsRuntime.stream(systemInstructions:prompt:options:)` | method | none | — |

### `Providers/GemmaModelCatalog.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OnDeviceOptimizationPreference` | enum | none | — |
| `OnDeviceOptimizationPreference.adaptive` | enum.case | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` (+12) |
| `OnDeviceOptimizationPreference.speedFirst` | enum.case | direct | `OnDeviceModelSelectorTests.ultraLightTierSizing` |
| `OnDeviceOptimizationPreference.balanced` | enum.case | direct | `CoreAIProviderTests.onDeviceRoutesToCoreAI`, `OnDeviceModelSelectorTests.balancedTierSizing`, `OnDeviceModelSelectorTests.performanceTierSizing` |
| `OnDeviceOptimizationPreference.intelligenceFirst` | enum.case | direct | `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `OnDeviceModelSelectorTests.balancedTierSizing`, `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` (+3) |
| `GemmaVariant` | struct | none | — |
| `GemmaVariant.name` | property | none | — |
| `GemmaVariant.huggingFaceID` | property | direct | `CoreAIProviderTests.onDeviceRoutesToCoreAI`, `CoreAIProviderTests.staticFactoryMethods`, `OnDeviceModelSelectorTests.balancedTierSizing` (+4) |
| `GemmaVariant.coreAIModelIdentifier` | property | none | — |
| `GemmaVariant.revision` | property | none | — |
| `GemmaVariant.parameterCount` | property | none | — |
| `GemmaVariant.quantization` | property | none | — |
| `GemmaVariant.estimatedMemoryMB` | property | direct | `OnDeviceModelSelectorTests.ultraLightTierSizing` |
| `GemmaVariant.minSystemRAMGB` | property | none | — |
| `GemmaVariant.maxContextTokens` | property | direct | `OnDeviceModelSelectorTests.performanceTierSizing` |
| `GemmaVariant.extraEOSTokens` | property | none | — |
| `GemmaVariant.init(name:huggingFaceID:coreAIModelIdentifier:revision:parameterCount:quantization:estimatedMemoryMB:minSystemRAMGB:maxContextTokens:extraEOSTokens:)` | init | none | — |
| `GemmaVariant.asModelSource` | property | none | — |
| `GemmaVariant.asCoreAISource` | property | none | — |
| `GemmaModelCatalog` | enum | direct | `CoreAIProviderTests.staticFactoryMethods`, `Group1RuntimeHardeningTests.explicitGemmaRespectsAvailableHeadroom`, `Group1RuntimeHardeningTests.explicitGemmaRoutesWhenHealthy` (+6) |
| `GemmaModelCatalog.gemma4_e2b_4bit` | type.property | direct | `Group1RuntimeHardeningTests.explicitGemmaRespectsAvailableHeadroom`, `Group1RuntimeHardeningTests.explicitGemmaRoutesWhenHealthy` |
| `GemmaModelCatalog.gemma4_e4b_4bit` | type.property | none | — |
| `GemmaModelCatalog.gemma4_4b_4bit` | type.property | direct | `CoreAIProviderTests.staticFactoryMethods`, `OnDeviceModelSelectorTests.explicitStrategyOverrides` |
| `GemmaModelCatalog.gemma4_9b_4bit` | type.property | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` |
| `GemmaModelCatalog.gemma4_26b_a4b_4bit` | type.property | none | — |
| `GemmaModelCatalog.defaultVariant` | type.property | none | — |
| `GemmaModelCatalog.allVariants` | type.property | none | — |
| `GemmaModelCatalog.resolve(for:preference:)` | type.method | none | — |
| `GemmaModelCatalog.safeResolve(for:preference:)` | type.method | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists`, `OnDeviceModelSelectorTests.processMemoryHeadroomBudget` |
| `GemmaModelCatalog.fits(_:on:)` | type.method | direct | `OnDeviceModelSelectorTests.keepsIPhone17ProConservativeUntilDeviceEvidenceExists` |
| `GemmaModelCatalog.resolve(for:preference:)` | type.method | direct | `OnDeviceModelSelectorTests.balancedTierSizing`, `OnDeviceModelSelectorTests.performanceTierSizing`, `OnDeviceModelSelectorTests.ultraLightTierSizing` |

### `Providers/GoogleGeminiProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `GoogleGeminiProvider` | class | direct | `ExtendedFeaturesTests.testProviderConfigurations`, `RealtimeSessionTests.geminiAttachmentParts` |
| `GoogleGeminiProvider.id` | property | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `GoogleGeminiProvider.capabilities` | property | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `GoogleGeminiProvider.model` | property | none | — |
| `GoogleGeminiProvider.baseURL` | property | none | — |
| `GoogleGeminiProvider.init(apiKey:model:capabilities:urlSession:baseURL:)` | init | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `GoogleGeminiProvider.generate(prompt:tools:options:)` | method | none | — |
| `GoogleGeminiProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/LLMProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ModelCapabilities` | struct | direct | `ArchonAgentCoverageTests.modelCapabilities`, `RealtimeSessionTests.framesWithoutVision` |
| `ModelCapabilities.supportsStreaming` | property | direct | `ArchonAgentCoverageTests.modelCapabilities`, `CloudInferenceProvidersTests.fixedEndpoints`, `CoreAIProviderTests.coreAIInitialization` (+5) |
| `ModelCapabilities.supportsToolCalling` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints`, `CoreAIProviderTests.coreAIInitialization`, `MLXProviderTests.defaultModelConfiguration` (+2) |
| `ModelCapabilities.supportsVision` | property | none | — |
| `ModelCapabilities.supportsJSONSchema` | property | direct | `ArchonAgentCoverageTests.modelCapabilities` |
| `ModelCapabilities.maxContextTokens` | property | direct | `ArchonAgentCoverageTests.modelCapabilities`, `UnifiedAIProviderTests.resolvesPrivateCloudCompute` |
| `ModelCapabilities.isOnDevice` | property | direct | `ArchonAgentCoverageTests.modelCapabilities`, `CoreAIProviderTests.coreAIInitialization`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+13) |
| `ModelCapabilities.init(supportsStreaming:supportsToolCalling:supportsVision:supportsJSONSchema:maxContextTokens:isOnDevice:)` | init | direct | `RealtimeSessionTests.framesWithoutVision` |
| `ModelCapabilities.appleFoundation` | type.property | direct | `ArchonAgentCoverageTests.modelCapabilities`, `Group1RuntimeHardeningTests.usageTotalsNormalized` |
| `ModelCapabilities.privateCloudCompute` | type.property | none | — |
| `ModelCapabilities.coreAI` | type.property | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested` |
| `ModelCapabilities.mlxLocal` | type.property | direct | `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate`, `ArchonAgentCoverageTests.modelCapabilities` |
| `ModelCapabilities.cloudStandard` | type.property | direct | `ArchonAgentCoverageTests.modelCapabilities`, `VerificationCloudProvidersTests.generateRoutesToVendorEndpoint` |
| `ModelCapabilities.withStreaming(_:)` | method | direct | `ArchonAgentCoverageTests.modelCapabilities` |
| `GenerationOptions` | struct | direct | `ArchonAgentCoverageTests.generationDefaults`, `CloudInferenceProvidersTests.azureHeader`, `CloudInferenceProvidersTests.bearerDefault` (+22) |
| `GenerationOptions.temperature` | property | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `GenerationOptions.topP` | property | none | — |
| `GenerationOptions.maxTokens` | property | none | — |
| `GenerationOptions.stopSequences` | property | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `GenerationOptions.responseFormatJSON` | property | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `GenerationOptions.init(temperature:topP:maxTokens:stopSequences:responseFormatJSON:)` | init | direct | `ArchonAgentCoverageTests.generationDefaults`, `CloudInferenceProvidersTests.azureHeader`, `CloudInferenceProvidersTests.bearerDefault` (+22) |
| `TokenUsage` | struct | direct | `ArchonAgentCoverageTests.generationDefaults`, `Group1RuntimeHardeningTests.usageTotalsNormalized`, `ObservabilityTests.tokenLedgerAccounting` (+8) |
| `TokenUsage.promptTokens` | property | direct | `Group1RuntimeHardeningTests.usageTotalsNormalized` |
| `TokenUsage.completionTokens` | property | direct | `Group1RuntimeHardeningTests.usageTotalsNormalized` |
| `TokenUsage.totalTokens` | property | direct | `ArchonAgentCoverageTests.generationDefaults`, `CoreAIProviderTests.coreAIGeneration`, `Group1RuntimeHardeningTests.usageTotalsNormalized` (+11) |
| `TokenUsage.init(promptTokens:completionTokens:totalTokens:)` | init | direct | `ArchonAgentCoverageTests.generationDefaults`, `Group1RuntimeHardeningTests.usageTotalsNormalized`, `ObservabilityTests.tokenLedgerAccounting` (+8) |
| `ModelResponse` | struct | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `ModelResponse.text` | property | direct | `CloudInferenceProvidersTests.azureHeader`, `CoreAIProviderTests.coreAIGeneration`, `CoreAIProviderTests.explicitTextGenerationAdapter` (+8) |
| `ModelResponse.toolCalls` | property | direct | `ArchonAgentCoverageTests.generationDefaults`, `CoreAIProviderTests.explicitTextGenerationAdapter` |
| `ModelResponse.finishReason` | property | direct | `ArchonAgentCoverageTests.generationDefaults`, `CoreAIProviderTests.coreAIGeneration`, `OnDeviceModelSelectorTests.generationWithAppleFoundationModel` (+3) |
| `ModelResponse.usage` | property | direct | `ArchonAgentCoverageTests.generationDefaults`, `CoreAIProviderTests.coreAIGeneration`, `Group1RuntimeHardeningTests.usageTotalsNormalized` (+4) |
| `ModelResponse.init(text:toolCalls:finishReason:usage:)` | init | direct | `ArchonAgentCoverageTests.generationDefaults` |
| `ModelResponseChunk` | struct | direct | `ArchonAgentCoverageTests.generationDefaults`, `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `MultiProviderTests.testGraphStreamResponseChunks` (+4) |
| `ModelResponseChunk.deltaText` | property | direct | `CoreAIProviderTests.coreAIStreaming`, `MultiProviderTests.testGraphStreamResponseChunks`, `OpenAICompatibleStreamingTests.contentDelta` (+5) |
| `ModelResponseChunk.toolCallChunks` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `ModelResponseChunk.isFinished` | property | direct | `ArchonAgentCoverageTests.generationDefaults`, `OpenAICompatibleStreamingTests.contentDelta`, `VerificationCloudProvidersTests.streamRoutesToVendorEndpoint` (+1) |
| `ModelResponseChunk.init(deltaText:toolCallChunks:isFinished:)` | init | direct | `ArchonAgentCoverageTests.generationDefaults`, `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `MultiProviderTests.testGraphStreamResponseChunks` (+4) |
| `LLMProvider` | protocol | direct | `CloudInferenceProvidersTests.bedrockEndpoint`, `CloudInferenceProvidersTests.cloudflareEndpoint`, `CloudInferenceProvidersTests.coreWeaveEndpoint` (+16) |
| `LLMProvider.id` | property | direct | `CloudInferenceProvidersTests.bedrockEndpoint`, `CloudInferenceProvidersTests.cloudflareEndpoint`, `CloudInferenceProvidersTests.coreWeaveEndpoint` (+15) |
| `LLMProvider.capabilities` | property | direct | `CloudInferenceProvidersTests.fixedEndpoints`, `OpenAICompatibleStreamingTests.toolCallDelta`, `UnifiedAIProviderTests.factoryShortcuts` (+5) |
| `LLMProvider.generate(prompt:tools:options:)` | method | direct | `VerificationCloudProvidersTests.generateRoutesToVendorEndpoint`, `VerificationCloudProvidersTests.zeroCloudBlocksAllAdapters` |
| `LLMProvider.stream(prompt:tools:options:)` | method | direct | `VerificationCloudProvidersTests.streamRoutesToVendorEndpoint`, `VerificationCloudProvidersTests.zeroCloudBlocksAllAdapters` |
| `LocalRequestValidation` | enum | direct | `Group1RuntimeHardeningTests.blankPromptsAreEmpty`, `Group1RuntimeHardeningTests.estimateIsDeterministic`, `Group1RuntimeHardeningTests.invalidOptionsReported` |
| `LocalRequestValidation.estimatedTokenCount(for:)` | type.method | direct | `Group1RuntimeHardeningTests.estimateIsDeterministic` |
| `LocalRequestValidation.isEffectivelyEmpty(_:)` | type.method | direct | `Group1RuntimeHardeningTests.blankPromptsAreEmpty` |
| `LocalRequestValidation.optionsProblem(_:)` | type.method | direct | `Group1RuntimeHardeningTests.invalidOptionsReported` |
| `LLMProvider.generateStructuredOutput(prompt:responseSchema:)` | method | fixture | fixture: `RealtimeSessionTests:RealtimeSessionTests.swift`, `VerificationEvaluationTests:VerificationEvaluationTests.swift` |
| `LLMProvider.generate(prompt:)` | method | direct | `CoreAIProviderTests.coreAIGeneration`, `CoreAIProviderTests.missingTextGenerationAdapter`, `Group1RuntimeHardeningTests.contextWindowExceeded` (+10) |
| `LLMProvider.stream(prompt:)` | method | direct | `CoreAIProviderTests.coreAIStreaming`, `Group1RuntimeHardeningTests.explicitGemmaRespectsAvailableHeadroom`, `Group1RuntimeHardeningTests.streamRejectsOversizedPrompt` (+5) |

### `Providers/LMStudioProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `LMStudioProvider` | class | direct | `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults`, `LMStudioProviderTests.factoryCoverage` (+3) |
| `LMStudioProvider.defaultBaseURL` | type.property | none | — |
| `LMStudioProvider.id` | property | direct | `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults` |
| `LMStudioProvider.capabilities` | property | direct | `LMStudioProviderTests.defaults` |
| `LMStudioProvider.endpoint` | property | direct | `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults` |
| `LMStudioProvider.model` | property | none | — |
| `LMStudioProvider.init(model:baseURL:apiKey:capabilities:urlSession:)` | init | direct | `LMStudioProviderTests.customBaseURL`, `LMStudioProviderTests.defaults`, `LMStudioProviderTests.generatePostsChatCompletions` (+2) |
| `LMStudioProvider.generate(prompt:tools:options:)` | method | direct | `LMStudioProviderTests.generatePostsChatCompletions`, `LMStudioProviderTests.zeroCloudAllowsLoopback`, `LMStudioProviderTests.zeroCloudRejectsNonLoopback` |
| `LMStudioProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/MLXLocalProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MLXModelSource` | enum | none | — |
| `MLXModelSource.huggingFace(id:revision:)` | enum.case | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+2) |
| `MLXModelSource.localDirectory(_:)` | enum.case | direct | `MLXProviderTests.modelSourceConfiguration`, `OnDeviceModelSelectorTests.explicitStrategyOverrides` |
| `MLXModelSource.isLocal` | property | direct | `MLXProviderTests.modelSourceConfiguration` |
| `MLXModelSource.identifier` | property | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `MLXProviderTests.modelSourceConfiguration` |
| `MLXLocalProviderError` | enum | direct | `Group1RuntimeHardeningTests.contextWindowExceeded`, `Group1RuntimeHardeningTests.emptyPromptFirst`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed` (+3) |
| `MLXLocalProviderError.emptyPrompt` | enum.case | direct | `Group1RuntimeHardeningTests.emptyPromptFirst`, `Group1RuntimeHardeningTests.streamValidatesShape` |
| `MLXLocalProviderError.memoryEstimateUnavailable` | enum.case | direct | `MLXProviderTests.rejectsUncataloguedSourceBeforeDownload` |
| `MLXLocalProviderError.insufficientMemory(predictedPeakBytes:availableBudgetBytes:)` | enum.case | none | — |
| `MLXLocalProviderError.unavailableOnPlatform` | enum.case | none | — |
| `MLXLocalProviderError.contextWindowExceeded(_:_:)` | enum.case | direct | `Group1RuntimeHardeningTests.contextWindowExceeded` |
| `MLXLocalProviderError.invalidOptions(_:)` | enum.case | direct | `Group1RuntimeHardeningTests.invalidOptionsFailClosed` |
| `MLXLocalProviderError.errorDescription` | property | none | — |
| `MLXLocalProvider` | class | direct | `Group1RuntimeHardeningTests.contextWindowExceeded`, `Group1RuntimeHardeningTests.emptyPromptFirst`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed` (+6) |
| `MLXLocalProvider.defaultModelID` | type.property | direct | `MLXProviderTests.defaultModelConfiguration` |
| `MLXLocalProvider.id` | property | direct | `MLXProviderTests.defaultModelConfiguration` |
| `MLXLocalProvider.capabilities` | property | direct | `MLXProviderTests.defaultModelConfiguration` |
| `MLXLocalProvider.source` | property | direct | `MLXProviderTests.defaultModelConfiguration`, `MLXProviderTests.modelSourceConfiguration` |
| `MLXLocalProvider.predictedPeakMemoryBytes` | property | none | — |
| `MLXLocalProvider.init(variant:capabilities:)` | init | none | — |
| `MLXLocalProvider.init(model:revision:capabilities:extraEOSTokens:)` | init | direct | `Group1RuntimeHardeningTests.contextWindowExceeded`, `Group1RuntimeHardeningTests.emptyPromptFirst`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed` (+6) |
| `MLXLocalProvider.init(localModelDirectory:capabilities:extraEOSTokens:predictedPeakMemoryBytes:)` | init | direct | `MLXProviderTests.modelSourceConfiguration` |
| `MLXLocalProvider.init(source:capabilities:extraEOSTokens:predictedPeakMemoryBytes:)` | init | none | — |
| `MLXLocalProvider.generate(prompt:tools:options:)` | method | direct | `Group1RuntimeHardeningTests.emptyPromptFirst`, `Group1RuntimeHardeningTests.invalidOptionsFailClosed`, `MLXProviderTests.emptyPromptDoesNotLoadModel` (+1) |
| `MLXLocalProvider.prepare()` | method | direct | `MLXProviderTests.rejectsUncataloguedSourceBeforeDownload` |
| `MLXLocalProvider.unload()` | method | none | — |
| `MLXLocalProvider.stream(prompt:tools:options:)` | method | none | — |
| `MLXModelRuntimeAdapter` | class | direct | `ModelRoutingTests.rejectsNonMLXArtifact` |
| `MLXModelRuntimeAdapter.init()` | init | direct | `ModelRoutingTests.rejectsNonMLXArtifact` |
| `MLXModelRuntimeAdapter.load(model:)` | method | direct | `ModelRoutingTests.rejectsNonMLXArtifact` |
| `MLXModelRuntimeAdapter.unload(model:)` | method | none | — |
| `MLXModelRuntimeAdapter.provider(for:)` | method | none | — |

### `Providers/OllamaProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OllamaProvider` | class | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `OllamaProvider.id` | property | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `OllamaProvider.capabilities` | property | none | — |
| `OllamaProvider.endpoint` | property | none | — |
| `OllamaProvider.model` | property | none | — |
| `OllamaProvider.init(model:endpoint:capabilities:urlSession:)` | init | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `OllamaProvider.generate(prompt:tools:options:)` | method | none | — |
| `OllamaProvider.stream(prompt:tools:options:)` | method | none | — |
| `MistralProvider` | class | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `MistralProvider.id` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `MistralProvider.capabilities` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `MistralProvider.init(apiKey:model:urlSession:)` | init | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `MistralProvider.generate(prompt:tools:options:)` | method | none | — |
| `MistralProvider.stream(prompt:tools:options:)` | method | none | — |
| `GrokProvider` | class | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `GrokProvider.id` | property | none | — |
| `GrokProvider.capabilities` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `GrokProvider.init(apiKey:model:urlSession:)` | init | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `GrokProvider.generate(prompt:tools:options:)` | method | none | — |
| `GrokProvider.stream(prompt:tools:options:)` | method | none | — |
| `OpenRouterProvider` | class | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `OpenRouterProvider.id` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `OpenRouterProvider.capabilities` | property | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `OpenRouterProvider.init(apiKey:model:urlSession:)` | init | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `OpenRouterProvider.generate(prompt:tools:options:)` | method | none | — |
| `OpenRouterProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/OnDeviceProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OnDeviceBackend` | enum | direct | `CoreAIProviderTests.onDeviceExplicitCoreAISource`, `CoreAIProviderTests.onDeviceRoutesToCoreAI`, `OnDeviceModelSelectorTests.explicitStrategyOverrides` (+2) |
| `OnDeviceBackend.appleFoundationModel` | enum.case | direct | `MLXProviderTests.selectsAppleFoundationModelWhenAvailable`, `OnDeviceModelSelectorTests.iPadOSPlatformRouting`, `OnDeviceModelSelectorTests.macOSPlatformRouting` (+1) |
| `OnDeviceBackend.coreAI` | enum.case | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `CoreAIProviderTests.onDeviceExplicitCoreAISource`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+2) |
| `OnDeviceBackend.mlx` | enum.case | direct | `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate`, `Group1RuntimeHardeningTests.explicitGemmaRoutesWhenHealthy`, `OnDeviceModelSelectorTests.automaticRoutingKeepsMLXWithoutCoreAIArtifact` (+3) |
| `OnDeviceBackend.unavailable` | enum.case | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `Group1RuntimeHardeningTests.explicitGemmaRespectsAvailableHeadroom`, `Group1RuntimeHardeningTests.unavailableBackendFailsClosed` (+4) |
| `OnDeviceRuntimePreference` | enum | none | — |
| `OnDeviceRuntimePreference.auto` | enum.case | direct | `OnDeviceModelSelectorTests.automaticRoutingKeepsMLXWithoutCoreAIArtifact` |
| `OnDeviceRuntimePreference.preferCoreAI` | enum.case | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `CoreAIProviderTests.onDeviceRoutesToCoreAI`, `OnDeviceModelSelectorTests.routesToCoreAIWhenExplicitlyPreferred` |
| `OnDeviceRuntimePreference.preferMLX` | enum.case | direct | `AdaptiveModelCatalogTests.buildsCandidatesFromModelDescriptors`, `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.intelligenceFirstDoesNotAlwaysChooseSmallestModel` (+2) |
| `OnDeviceRuntimePreference.appleFoundationModelOnly` | enum.case | none | — |
| `OnDeviceStrategy` | enum | none | — |
| `OnDeviceStrategy.adaptive(preference:runtime:)` | enum.case | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+11) |
| `OnDeviceStrategy.gemma(_:runtime:)` | enum.case | direct | `Group1RuntimeHardeningTests.explicitGemmaRespectsAvailableHeadroom`, `Group1RuntimeHardeningTests.explicitGemmaRoutesWhenHealthy`, `OnDeviceModelSelectorTests.explicitStrategyOverrides` |
| `OnDeviceStrategy.coreAI(_:)` | enum.case | none | — |
| `OnDeviceStrategy.explicitMLXSource(_:)` | enum.case | direct | `OnDeviceModelSelectorTests.explicitStrategyOverrides` |
| `OnDeviceProvider` | class | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+17) |
| `OnDeviceProvider.default` | type.property | none | — |
| `OnDeviceProvider.id` | property | direct | `CoreAIProviderTests.onDeviceExplicitCoreAISource`, `CoreAIProviderTests.onDeviceRoutesToCoreAI`, `CoreAIProviderTests.staticFactoryMethods` (+6) |
| `OnDeviceProvider.capabilities` | property | direct | `CoreAIProviderTests.onDeviceRoutesToCoreAI`, `CoreAIProviderTests.staticFactoryMethods`, `MLXProviderTests.rejectsUnsafeFallbackWhenAppleModelIsUnavailable` (+2) |
| `OnDeviceProvider.backend` | property | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+16) |
| `OnDeviceProvider.hardwareProfile` | property | direct | `OnDeviceModelSelectorTests.iPadOSPlatformRouting`, `OnDeviceModelSelectorTests.macOSPlatformRouting` |
| `OnDeviceProvider.selectedModel` | property | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` |
| `OnDeviceProvider.selectedGemmaVariant` | property | direct | `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate`, `CoreAIProviderTests.onDeviceRoutesToCoreAI` (+10) |
| `OnDeviceProvider.init()` | init | none | — |
| `OnDeviceProvider.init(appleFoundationModelAvailable:)` | init | direct | `MLXProviderTests.selectsAppleFoundationModelWhenAvailable` |
| `OnDeviceProvider.init(strategy:hardwareProfile:appleFoundationModelAvailable:catalog:)` | init | direct | `AdaptiveModelCatalogTests.failsClosedWhenCatalogCannotFit`, `AdaptiveModelCatalogTests.selectsCoreAICandidateWhenRequested`, `AdaptiveModelCatalogTests.selectsSuppliedNonGemmaCandidate` (+14) |
| `OnDeviceProvider.init(mlxModel:mlxRevision:appleFoundationModelAvailable:)` | init | none | — |
| `OnDeviceProvider.init(mlxSource:appleFoundationModelAvailable:)` | init | none | — |
| `OnDeviceProvider.init(coreAISource:appleFoundationModelAvailable:)` | init | direct | `CoreAIProviderTests.onDeviceExplicitCoreAISource` |
| `OnDeviceProvider.adaptive(preference:runtime:catalog:hardwareProfile:)` | type.method | none | — |
| `OnDeviceProvider.speedFirst()` | type.method | direct | `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.intelligenceFirst()` | type.method | direct | `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.gemma(_:runtime:hardwareProfile:)` | type.method | direct | `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.coreAI(model:)` | type.method | direct | `CoreAIProviderTests.staticFactoryMethods` |
| `OnDeviceProvider.coreAI(source:)` | type.method | none | — |
| `OnDeviceProvider.generate(prompt:tools:options:)` | method | none | — |
| `OnDeviceProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/OpenAIProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `OpenAIProvider` | class | direct | `ExtendedFeaturesTests.testProviderConfigurations`, `OpenAICompatibleStreamingTests.contentDelta`, `OpenAICompatibleStreamingTests.toolCallDelta` (+2) |
| `OpenAIProvider.id` | property | direct | `ExtendedFeaturesTests.testProviderConfigurations` |
| `OpenAIProvider.capabilities` | property | direct | `ExtendedFeaturesTests.testProviderConfigurations`, `OpenAICompatibleStreamingTests.toolCallDelta` |
| `OpenAIProvider.endpoint` | property | none | — |
| `OpenAIProvider.model` | property | none | — |
| `OpenAIProvider.init(apiKey:model:endpoint:capabilities:urlSession:authHeaderField:authValuePrefix:localServerName:)` | init | direct | `ExtendedFeaturesTests.testProviderConfigurations`, `OpenAICompatibleStreamingTests.toolCallDelta`, `ToolDispatcherTests.testZeroCloudModeEnforcement` |
| `OpenAIProvider.generate(prompt:tools:options:)` | method | none | — |
| `OpenAIProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/PrivateCloudComputeProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `PrivateCloudComputeError` | enum | none | — |
| `PrivateCloudComputeError.serviceUnavailable` | enum.case | none | — |
| `PrivateCloudComputeError.cryptographicVerificationFailed(_:)` | enum.case | none | — |
| `PrivateCloudComputeError.contextWindowExceeded` | enum.case | none | — |
| `PrivateCloudComputeError.networkError(_:)` | enum.case | none | — |
| `PrivateCloudComputeError.emptyPrompt` | enum.case | none | — |
| `PrivateCloudComputeError.toolCallingUnsupported` | enum.case | none | — |
| `PrivateCloudComputeError.errorDescription` | property | none | — |
| `PrivateCloudComputeRuntimeResponse` | struct | none | — |
| `PrivateCloudComputeRuntimeResponse.text` | property | none | — |
| `PrivateCloudComputeRuntimeResponse.usage` | property | none | — |
| `PrivateCloudComputeRuntimeResponse.init(text:usage:)` | init | none | — |
| `PrivateCloudComputeRuntime` | protocol | none | — |
| `PrivateCloudComputeRuntime.isAvailable` | property | none | — |
| `PrivateCloudComputeRuntime.respond(systemInstructions:prompt:options:)` | method | none | — |
| `PrivateCloudComputeRuntime.stream(systemInstructions:prompt:options:)` | method | none | — |
| `ApplePrivateCloudComputeRuntime` | struct | none | — |
| `ApplePrivateCloudComputeRuntime.init()` | init | none | — |
| `ApplePrivateCloudComputeRuntime.isAvailable` | property | none | — |
| `ApplePrivateCloudComputeRuntime.respond(systemInstructions:prompt:options:)` | method | none | — |
| `ApplePrivateCloudComputeRuntime.stream(systemInstructions:prompt:options:)` | method | none | — |
| `PrivateCloudComputeProvider` | class | direct | `UnifiedAIProviderTests.privateCloudComputeGeneration` |
| `PrivateCloudComputeProvider.id` | property | none | — |
| `PrivateCloudComputeProvider.capabilities` | property | none | — |
| `PrivateCloudComputeProvider.default` | type.property | none | — |
| `PrivateCloudComputeProvider.isAvailable` | type.property | none | — |
| `PrivateCloudComputeProvider.init(id:capabilities:simulatedDelay:mockResponses:runtime:)` | init | direct | `UnifiedAIProviderTests.privateCloudComputeGeneration` |
| `PrivateCloudComputeProvider.registerMockResponse(forPromptContaining:response:)` | method | direct | `UnifiedAIProviderTests.privateCloudComputeGeneration` |
| `PrivateCloudComputeProvider.generate(prompt:tools:options:)` | method | none | — |
| `PrivateCloudComputeProvider.stream(prompt:tools:options:)` | method | none | — |

### `Providers/UnifiedAIProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ArchonAIModel` | enum | none | — |
| `ArchonAIModel.appleFoundationModel(id:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesAppleFoundation` |
| `ArchonAIModel.privateCloudCompute(id:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesPrivateCloudCompute` |
| `ArchonAIModel.coreAI(variant:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCoreAI` |
| `ArchonAIModel.coreAISource(_:)` | enum.case | none | — |
| `ArchonAIModel.mlx(variant:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesMLX` |
| `ArchonAIModel.mlxSource(_:)` | enum.case | none | — |
| `ArchonAIModel.adaptive(preference:runtime:)` | enum.case | none | — |
| `ArchonAIModel.gemini(apiKey:model:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCloudProviders` |
| `ArchonAIModel.claude(apiKey:model:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCloudProviders` |
| `ArchonAIModel.openAI(apiKey:model:)` | enum.case | direct | `UnifiedAIProviderTests.resolvesCloudProviders` |
| `ArchonAIModel.mistral(apiKey:model:)` | enum.case | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `ArchonAIModel.openrouter(apiKey:model:)` | enum.case | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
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
| `ArchonAIModel.ollama(endpoint:model:)` | enum.case | none | — |
| `ArchonAIModel.lmStudio(baseURL:model:apiKey:)` | enum.case | direct | `LMStudioProviderTests.factoryCoverage` |
| `ArchonAIModel.custom(_:)` | enum.case | none | — |
| `ArchonAI` | enum | direct | `CloudInferenceProvidersTests.azureEndpoint`, `CloudInferenceProvidersTests.bedrockEndpoint`, `CloudInferenceProvidersTests.cloudflareEndpoint` (+12) |
| `ArchonAI.model(_:)` | type.method | direct | `CloudInferenceProvidersTests.azureEndpoint`, `CloudInferenceProvidersTests.bedrockEndpoint`, `CloudInferenceProvidersTests.cloudflareEndpoint` (+11) |
| `ArchonAI.auto` | type.property | direct | `UnifiedAIProviderTests.factoryShortcuts` |
| `ArchonAI.adaptive(preference:runtime:catalog:hardwareProfile:)` | type.method | none | — |
| `ArchonAI.appleFoundation` | type.property | direct | `UnifiedAIProviderTests.factoryShortcuts` |
| `ArchonAI.privateCloudCompute` | type.property | direct | `UnifiedAIProviderTests.factoryShortcuts` |
| `ArchonAI.coreAI(variant:computeUnit:)` | type.method | none | — |
| `ArchonAI.mlx(variant:)` | type.method | none | — |
| `ArchonAI.gemini(apiKey:model:)` | type.method | none | — |
| `ArchonAI.claude(apiKey:model:)` | type.method | none | — |
| `ArchonAI.openAI(apiKey:model:)` | type.method | none | — |
| `ArchonAI.mistral(apiKey:model:)` | type.method | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
| `ArchonAI.openrouter(apiKey:model:)` | type.method | direct | `OpenAICompatibleStreamingTests.toolCallDelta` |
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
| `RealtimeError` | enum | direct | `RealtimeSessionTests.inputBounds`, `RealtimeSessionTests.policyValidation`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` (+3) |
| `RealtimeError.sessionNotStarted` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeError.sessionAlreadyStarted` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeError.invalidPolicy(reason:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle`, `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeError.inputRejected(reason:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeError.speechUnavailable(reason:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeError.generationFailed(reason:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeError.errorDescription` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeFrameSource` | enum | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeFrameSource.camera` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrameSource.screen` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` |
| `RealtimeFrameSource.image` | enum.case | direct | `RealtimeSessionTests.inputBounds`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums`, `VerificationRealtimeSandboxMacroTests.realtimeFrame` (+1) |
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
| `RealtimeEvent.partialTranscript(_:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.finalTranscript(_:)` | enum.case | direct | `RealtimeSessionTests.spokenTurn`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.responseChunk(_:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.responseCompleted(_:interrupted:)` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `RealtimeSessionTests.spokenTurn` (+3) |
| `RealtimeEvent.interrupted(_:)` | enum.case | direct | `RealtimeSessionTests.speechBargeIn`, `RealtimeSessionTests.textBargeIn`, `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeEvent.frameBuffered(source:buffered:)` | enum.case | direct | `RealtimeSessionTests.framesToVisionProvider` |
| `RealtimeEvent.frameDropped(reason:)` | enum.case | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `RealtimeSession` | class | direct | `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.events` | property | direct | `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.init(provider:recognizer:synthesizer:policy:tools:options:systemPrompt:)` | init | direct | `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.start()` | method | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `RealtimeSessionTests.inputBounds` (+5) |
| `RealtimeSession.stop()` | method | direct | `RealtimeSessionTests.inputBounds`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |
| `RealtimeSession.sendText(_:)` | method | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `RealtimeSessionTests.inputBounds` (+4) |
| `RealtimeSession.ingestAudio(samples:sampleRate:)` | method | direct | `RealtimeSessionTests.inputBounds`, `RealtimeSessionTests.speechBargeIn`, `RealtimeSessionTests.spokenTurn` (+1) |
| `RealtimeSession.ingestFrame(_:)` | method | direct | `RealtimeSessionTests.framesToVisionProvider`, `RealtimeSessionTests.framesWithoutVision`, `RealtimeSessionTests.inputBounds` (+1) |
| `RealtimeSession.transcript()` | method | direct | `RealtimeSessionTests.textBargeIn`, `RealtimeSessionTests.textTurn`, `VerificationRealtimeSandboxMacroTests.sessionLifecycle` |

### `Realtime/RealtimeSpeech.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `PartialTranscript` | struct | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `PartialTranscript.text` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `PartialTranscript.isFinal` | property | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `PartialTranscript.init(text:isFinal:)` | init | direct | `VerificationRealtimeSandboxMacroTests.realtimeErrorsAndEnums` |
| `StreamingSpeechRecognizer` | protocol | fixture | fixture: `RealtimeSessionTests:RealtimeSessionTests.swift`, `VerificationRealtimeSandboxMacroTests:VerificationRealtimeSandboxMacroTests.swift` |
| `StreamingSpeechRecognizer.id` | property | fixture | fixture: `RealtimeSessionTests:RealtimeSessionTests.swift`, `VerificationRealtimeSandboxMacroTests:VerificationRealtimeSandboxMacroTests.swift` |
| `StreamingSpeechRecognizer.supportsOnDevice` | property | fixture | fixture: `RealtimeSessionTests:RealtimeSessionTests.swift`, `VerificationRealtimeSandboxMacroTests:VerificationRealtimeSandboxMacroTests.swift` |
| `StreamingSpeechRecognizer.begin()` | method | fixture | fixture: `RealtimeSessionTests:begin`, `VerificationRealtimeSandboxMacroTests:begin` |
| `StreamingSpeechRecognizer.append(samples:sampleRate:)` | method | fixture | fixture: `RealtimeSessionTests:append`, `VerificationRealtimeSandboxMacroTests:append` |
| `StreamingSpeechRecognizer.end()` | method | fixture | fixture: `RealtimeSessionTests:end`, `VerificationRealtimeSandboxMacroTests:end` |
| `SpeechSynthesizer` | protocol | fixture | fixture: `RealtimeSessionTests:RealtimeSessionTests.swift` |
| `SpeechSynthesizer.id` | property | fixture | fixture: `RealtimeSessionTests:RealtimeSessionTests.swift` |
| `SpeechSynthesizer.speak(text:)` | method | fixture | fixture: `RealtimeSessionTests:speak` |
| `SpeechSynthesizer.stop()` | method | fixture | fixture: `RealtimeSessionTests:stop` |
| `SpeechSynthesizer.isSpeaking` | property | fixture | fixture: `RealtimeSessionTests:RealtimeSessionTests.swift` |
| `AppleSpeechSynthesizer` | class | none | — |
| `AppleSpeechSynthesizer.id` | property | none | — |
| `AppleSpeechSynthesizer.init()` | init | none | — |
| `AppleSpeechSynthesizer.speak(text:)` | method | none | — |
| `AppleSpeechSynthesizer.stop()` | method | none | — |
| `AppleSpeechSynthesizer.isSpeaking` | property | none | — |
| `AppleSpeechRecognizer` | class | none | — |
| `AppleSpeechRecognizer.id` | property | none | — |
| `AppleSpeechRecognizer.supportsOnDevice` | property | none | — |
| `AppleSpeechRecognizer.init(locale:)` | init | none | — |
| `AppleSpeechRecognizer.begin()` | method | none | — |
| `AppleSpeechRecognizer.append(samples:sampleRate:)` | method | none | — |
| `AppleSpeechRecognizer.end()` | method | none | — |

### `Realtime/RealtimeTurnPolicy.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `RealtimeTurnPolicy` | struct | direct | `RealtimeSessionTests.policyValidation`, `RealtimeSessionTests.speechBargeIn`, `RealtimeSessionTests.vadMaxUtterance` (+3) |
| `RealtimeTurnPolicy.sampleRate` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.vadEnergyThreshold` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.minSpeechMs` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.silenceHangoverMs` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.maxUtteranceSeconds` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.bargeInEnabled` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.speakResponsesAloud` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.maxBufferedFrames` | property | direct | `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |
| `RealtimeTurnPolicy.init(sampleRate:vadEnergyThreshold:minSpeechMs:silenceHangoverMs:maxUtteranceSeconds:bargeInEnabled:speakResponsesAloud:maxBufferedFrames:)` | init | direct | `RealtimeSessionTests.policyValidation`, `RealtimeSessionTests.speechBargeIn`, `RealtimeSessionTests.vadMaxUtterance` (+3) |
| `RealtimeTurnPolicy.validated()` | method | direct | `RealtimeSessionTests.policyValidation`, `VerificationRealtimeSandboxMacroTests.turnPolicyBoundaries` |

### `Realtime/VoiceActivityDetector.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `VoiceActivityEvent` | enum | direct | `RealtimeSessionTests.vadMaxUtterance` |
| `VoiceActivityEvent.speechStarted` | enum.case | direct | `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityEvent.speechEnded(utteranceMs:)` | enum.case | direct | `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector` | struct | direct | `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector.init(policy:chunkMs:)` | init | direct | `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector.rms(_:)` | type.method | none | — |
| `VoiceActivityDetector.ingest(samples:chunkMs:)` | method | direct | `RealtimeSessionTests.vadMaxUtterance`, `RealtimeSessionTests.vadTurnBoundaries` |
| `VoiceActivityDetector.isInSpeech` | property | none | — |

### `Security/ZeroCloudMode.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ZeroCloudMode` | struct | direct | `CloudInferenceProvidersTests.zeroCloudRefusal`, `ExtendedFeaturesTests.testZeroCloudModeToggles`, `LMStudioProviderTests.zeroCloudAllowsLoopback` (+5) |
| `ZeroCloudMode.isEnabled` | type.property | direct | `ExtendedFeaturesTests.testZeroCloudModeToggles`, `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `ZeroCloudMode.withEnabled(_:)` | type.method | direct | `CloudInferenceProvidersTests.zeroCloudRefusal`, `ExtendedFeaturesTests.testZeroCloudModeToggles`, `LMStudioProviderTests.zeroCloudAllowsLoopback` (+5) |
| `ZeroCloudMode.ensureAllowed(provider:)` | type.method | direct | `ExtendedFeaturesTests.testZeroCloudModeToggles`, `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `ZeroCloudMode.ensureLoopbackServerAllowed(_:provider:)` | type.method | direct | `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `ZeroCloudMode.ensureOllamaEndpointAllowed(_:)` | type.method | direct | `VerificationPersistencePolicyTests.zeroCloudLoopback` |
| `KeychainStorage` | struct | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.init(service:)` | init | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.save(key:value:)` | method | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.get(key:)` | method | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `KeychainStorage.delete(key:)` | method | direct | `VerificationPersistencePolicyTests.keychainStorage` |
| `PIISanitizer` | struct | direct | `ToolDispatcherTests.testPIISanitizer`, `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `PIISanitizer.init()` | init | direct | `VerificationPersistencePolicyTests.piiSanitizerPrompt` |
| `PIISanitizer.sanitize(text:)` | type.method | direct | `ToolDispatcherTests.testPIISanitizer` |
| `PIISanitizer.sanitize(prompt:)` | type.method | direct | `VerificationPersistencePolicyTests.piiSanitizerPrompt` |

### `SwiftUI/AgentChatView.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentChatView` | struct | none | — |
| `AgentChatView.viewModel` | property | none | — |
| `AgentChatView.init(viewModel:)` | init | none | — |
| `AgentChatView.body` | property | none | — |
| `InterruptApprovalBanner` | struct | none | — |
| `InterruptApprovalBanner.interrupt` | property | none | — |
| `InterruptApprovalBanner.onApprove` | property | none | — |
| `InterruptApprovalBanner.onReject` | property | none | — |
| `InterruptApprovalBanner.init(interrupt:onApprove:onReject:)` | init | none | — |
| `InterruptApprovalBanner.body` | property | none | — |
| `TimeTravelInspectorView` | struct | none | — |
| `TimeTravelInspectorView.checkpoints` | property | none | — |
| `TimeTravelInspectorView.onSelect` | property | none | — |
| `TimeTravelInspectorView.init(checkpoints:onSelect:)` | init | none | — |
| `TimeTravelInspectorView.body` | property | none | — |

### `SwiftUI/AgentViewModel.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentViewModel` | class | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.state` | property | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.messages` | property | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle` |
| `AgentViewModel.currentNodeId` | property | none | — |
| `AgentViewModel.isExecuting` | property | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.pendingInterrupt` | property | direct | `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.checkpoints` | property | none | — |
| `AgentViewModel.executionLog` | property | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.activeStreamingText` | property | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle` |
| `AgentViewModel.threadId` | property | none | — |
| `AgentViewModel.init(graph:initialState:threadId:)` | init | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.start(with:)` | method | direct | `ExtendedFeaturesTests.testAgentViewModelLifecycle`, `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.resume(approved:updatedState:)` | method | direct | `ExtendedFeaturesTests.testAgentViewModelResume` |
| `AgentViewModel.cancel()` | method | none | — |

### `Tools/ArchonEcosystemCapabilities.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolRegistry.registerAllEcosystemCapabilities(memoryTools:sandboxTools:searchTools:applePlatformTools:utilityTools:)` | method | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `EcosystemIntegrationTests.testRegistryEcosystemCapabilities` |
| `ToolRegistry.registerMemoryCapabilities(searchTool:storeTool:coreMemoryTool:)` | method | none | — |
| `ToolRegistry.registerSandboxCapabilities(renderTool:patchTool:inspectDOMTool:)` | method | none | — |
| `ToolRegistry.registerSearchCapabilities(searchTool:contentsTool:researchTool:)` | method | none | — |
| `ToolRegistry.registerApplePlatformCapabilities(services:)` | method | none | — |

### `Tools/Builtin/ApplePlatform/ApplePlatformAccessProvider.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CalendarServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `CalendarServiceProtocol.listEvents(startDate:endDate:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `CalendarServiceProtocol.createEvent(title:startDate:endDate:location:notes:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeCalendarValidation`, `VerificationApplePlatformServicesTests:unavailableBundle` |
| `CalendarServiceProtocol.findFreeSlots(startDate:endDate:slotDurationMinutes:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeCalendarValidation`, `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `RemindersServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `RemindersServiceProtocol.listReminders(completed:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `RemindersServiceProtocol.createReminder(title:dueDate:priority:notes:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle`, `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `RemindersServiceProtocol.completeReminder(title:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed`, `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `NotesServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `NotesServiceProtocol.searchNotes(query:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed`, `VerificationApplePlatformServicesTests:unavailableBundle` |
| `NotesServiceProtocol.createNote(title:body:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `NotesServiceProtocol.readNote(title:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ContactsServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ContactsServiceProtocol.searchContacts(query:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle`, `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `ContactsServiceProtocol.getContactDetails(name:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `MailServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `MailServiceProtocol.draftEmail(recipient:subject:body:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle`, `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `MailServiceProtocol.searchMail(query:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `FilesServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeFilesRoundTrip` |
| `FilesServiceProtocol.readFile(path:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds`, `VerificationApplePlatformServicesTests.nativeFilesRoundTrip` |
| `FilesServiceProtocol.writeFile(path:content:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle`, `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `FilesServiceProtocol.listDirectory(path:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `FilesServiceProtocol.fileMetadata(path:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `MapsServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `MapsServiceProtocol.searchPlaces(query:near:)` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `MapsServiceProtocol.calculateDistance(from:to:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeValidation`, `VerificationApplePlatformServicesTests:unavailableBundle` |
| `SystemControlServiceProtocol` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `SystemControlServiceProtocol.getBatteryStatus()` | method | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `SystemControlServiceProtocol.getClipboard()` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `SystemControlServiceProtocol.setClipboard(text:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `SystemControlServiceProtocol.setTimer(durationSeconds:label:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle`, `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `ApplePlatformAccessProvider` | protocol | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.calendar` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.reminders` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.notes` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.contacts` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.mail` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.files` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.maps` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformAccessProvider.systemControl` | property | direct | `VerificationApplePlatformServicesTests.mockBundleSeeds` |
| `ApplePlatformServiceError` | enum | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests`, `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `ApplePlatformServiceError.unavailable(service:capability:)` | enum.case | direct | `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `ApplePlatformServiceError.permissionDenied(service:)` | enum.case | direct | `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `ApplePlatformServiceError.invalidRequest(service:reason:)` | enum.case | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests`, `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `ApplePlatformServiceError.errorDescription` | property | direct | `VerificationApplePlatformServicesTests.serviceErrorDescriptions` |
| `UnavailableApplePlatformService` | class | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.init()` | init | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableServiceFailsClosed` |
| `UnavailableApplePlatformService.listEvents(startDate:endDate:)` | method | none | — |
| `UnavailableApplePlatformService.createEvent(title:startDate:endDate:location:notes:)` | method | none | — |
| `UnavailableApplePlatformService.findFreeSlots(startDate:endDate:slotDurationMinutes:)` | method | none | — |
| `UnavailableApplePlatformService.listReminders(completed:)` | method | none | — |
| `UnavailableApplePlatformService.createReminder(title:dueDate:priority:notes:)` | method | none | — |
| `UnavailableApplePlatformService.completeReminder(title:)` | method | none | — |
| `UnavailableApplePlatformService.searchNotes(query:)` | method | none | — |
| `UnavailableApplePlatformService.createNote(title:body:)` | method | none | — |
| `UnavailableApplePlatformService.readNote(title:)` | method | none | — |
| `UnavailableApplePlatformService.searchContacts(query:)` | method | none | — |
| `UnavailableApplePlatformService.getContactDetails(name:)` | method | none | — |
| `UnavailableApplePlatformService.draftEmail(recipient:subject:body:)` | method | none | — |
| `UnavailableApplePlatformService.searchMail(query:)` | method | none | — |
| `UnavailableApplePlatformService.readFile(path:)` | method | none | — |
| `UnavailableApplePlatformService.writeFile(path:content:)` | method | none | — |
| `UnavailableApplePlatformService.listDirectory(path:)` | method | none | — |
| `UnavailableApplePlatformService.fileMetadata(path:)` | method | none | — |
| `UnavailableApplePlatformService.searchPlaces(query:near:)` | method | none | — |
| `UnavailableApplePlatformService.calculateDistance(from:to:)` | method | none | — |
| `UnavailableApplePlatformService.getBatteryStatus()` | method | none | — |
| `UnavailableApplePlatformService.getClipboard()` | method | none | — |
| `UnavailableApplePlatformService.setClipboard(text:)` | method | none | — |
| `UnavailableApplePlatformService.setTimer(durationSeconds:label:)` | method | none | — |
| `UnavailableApplePlatformServices` | struct | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.calendar` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.reminders` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.notes` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.contacts` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.mail` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.files` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.maps` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.systemControl` | property | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `UnavailableApplePlatformServices.init()` | init | fixture | fixture: `VerificationApplePlatformServicesTests:unavailableBundle` |
| `MockApplePlatformServices` | class | direct | `ApplePlatformToolsTests.calendarToolOperations`, `ApplePlatformToolsTests.contactsAndMailTools`, `ApplePlatformToolsTests.filesMapsSystemTools` (+3) |
| `MockApplePlatformServices.calendar` | property | direct | `ApplePlatformToolsTests.calendarToolOperations` |
| `MockApplePlatformServices.reminders` | property | direct | `ApplePlatformToolsTests.remindersToolOperations` |
| `MockApplePlatformServices.notes` | property | direct | `ApplePlatformToolsTests.notesToolOperations` |
| `MockApplePlatformServices.contacts` | property | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `MockApplePlatformServices.mail` | property | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `MockApplePlatformServices.files` | property | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MockApplePlatformServices.maps` | property | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MockApplePlatformServices.systemControl` | property | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MockApplePlatformServices.init(events:reminderItems:noteItems:contactItems:mailItems:fileStorage:mockPlaces:batteryLevel:)` | init | direct | `ApplePlatformToolsTests.calendarToolOperations`, `ApplePlatformToolsTests.contactsAndMailTools`, `ApplePlatformToolsTests.filesMapsSystemTools` (+3) |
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
| `NativeApplePlatformServices` | class | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip` |
| `NativeApplePlatformServices.calendar` | property | fixture | fixture: `VerificationApplePlatformServicesTests:nativeCalendarValidation` |
| `NativeApplePlatformServices.reminders` | property | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeApplePlatformServices.notes` | property | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeApplePlatformServices.contacts` | property | fixture | fixture: `VerificationApplePlatformServicesTests:nativeValidation` |
| `NativeApplePlatformServices.mail` | property | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeApplePlatformServices.files` | property | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip` |
| `NativeApplePlatformServices.maps` | property | fixture | fixture: `VerificationApplePlatformServicesTests:nativeValidation` |
| `NativeApplePlatformServices.systemControl` | property | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeApplePlatformServices.init(rootDirectory:)` | init | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip` |
| `NativeCalendarService` | class | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeCalendarService.init()` | init | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeCalendarService.listEvents(startDate:endDate:)` | method | none | — |
| `NativeCalendarService.createEvent(title:startDate:endDate:location:notes:)` | method | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeCalendarService.findFreeSlots(startDate:endDate:slotDurationMinutes:)` | method | none | — |
| `NativeRemindersService` | class | fixture | fixture: `VerificationApplePlatformServicesTests:nativeValidation` |
| `NativeRemindersService.init()` | init | fixture | fixture: `VerificationApplePlatformServicesTests:nativeValidation` |
| `NativeRemindersService.listReminders(completed:)` | method | none | — |
| `NativeRemindersService.createReminder(title:dueDate:priority:notes:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeValidation` |
| `NativeRemindersService.completeReminder(title:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeValidation` |
| `NativeNotesService` | class | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeNotesService.init()` | init | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeNotesService.searchNotes(query:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeNotesService.createNote(title:body:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeNotesService.readNote(title:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeContactsService` | class | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeContactsService.init()` | init | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeContactsService.searchContacts(query:)` | method | none | — |
| `NativeContactsService.getContactDetails(name:)` | method | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMailService` | class | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeMailService.init()` | init | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeMailService.draftEmail(recipient:subject:body:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeMailService.searchMail(query:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeFilesService` | class | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.init(rootDirectory:)` | init | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.readFile(path:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.writeFile(path:content:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.listDirectory(path:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeFilesService.fileMetadata(path:)` | method | direct | `VerificationApplePlatformServicesTests.nativeFilesRoundTrip`, `VerificationApplePlatformServicesTests.nativeFilesSandboxEscape` |
| `NativeMapsService` | class | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMapsService.init()` | init | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMapsService.searchPlaces(query:near:)` | method | direct | `ApplePlatformToolsTests.nativeAdaptersValidateRequests` |
| `NativeMapsService.calculateDistance(from:to:)` | method | none | — |
| `NativeSystemControlService` | class | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeSystemControlService.init()` | init | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeSystemControlService.getBatteryStatus()` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |
| `NativeSystemControlService.getClipboard()` | method | none | — |
| `NativeSystemControlService.setClipboard(text:)` | method | none | — |
| `NativeSystemControlService.setTimer(durationSeconds:label:)` | method | fixture | fixture: `VerificationApplePlatformServicesTests:nativeFailClosed` |

### `Tools/Builtin/ApplePlatform/ApplePlatformTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CalendarTool` | struct | direct | `ApplePlatformToolsTests.calendarToolOperations`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `CalendarTool.definition` | property | none | — |
| `CalendarTool.init(service:)` | init | direct | `ApplePlatformToolsTests.calendarToolOperations`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `CalendarTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.calendarToolOperations` |
| `RemindersTool` | struct | direct | `ApplePlatformToolsTests.remindersToolOperations`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `RemindersTool.definition` | property | none | — |
| `RemindersTool.init(service:)` | init | direct | `ApplePlatformToolsTests.remindersToolOperations`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `RemindersTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.remindersToolOperations` |
| `NotesTool` | struct | direct | `ApplePlatformToolsTests.notesToolOperations`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `NotesTool.definition` | property | none | — |
| `NotesTool.init(service:)` | init | direct | `ApplePlatformToolsTests.notesToolOperations`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `NotesTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.notesToolOperations` |
| `ContactsTool` | struct | direct | `ApplePlatformToolsTests.contactsAndMailTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `ContactsTool.definition` | property | none | — |
| `ContactsTool.init(service:)` | init | direct | `ApplePlatformToolsTests.contactsAndMailTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `ContactsTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `MailTool` | struct | direct | `ApplePlatformToolsTests.contactsAndMailTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `MailTool.definition` | property | none | — |
| `MailTool.init(service:)` | init | direct | `ApplePlatformToolsTests.contactsAndMailTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `MailTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.contactsAndMailTools` |
| `FilesTool` | struct | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `FilesTool.definition` | property | none | — |
| `FilesTool.init(service:)` | init | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `FilesTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `MapsTool` | struct | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `MapsTool.definition` | property | none | — |
| `MapsTool.init(service:)` | init | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `MapsTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `SystemControlTool` | struct | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `SystemControlTool.definition` | property | none | — |
| `SystemControlTool.init(service:)` | init | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `SystemControlTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |
| `TimerTool` | struct | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `TimerTool.definition` | property | none | — |
| `TimerTool.init(service:)` | init | direct | `ApplePlatformToolsTests.filesMapsSystemTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `TimerTool.call(argumentsJSON:)` | method | direct | `ApplePlatformToolsTests.filesMapsSystemTools` |

### `Tools/Builtin/CalculatorTool.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `CalculatorTool` | struct | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `MCPToolAdapterTests.mcpToolAdapterConversion`, `MultiProviderTests.testAppleFoundationModelRejectsUnrepresentableTools` (+1) |
| `CalculatorTool.definition` | property | direct | `MultiProviderTests.testAppleFoundationModelRejectsUnrepresentableTools` |
| `CalculatorTool.init()` | init | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `MCPToolAdapterTests.mcpToolAdapterConversion`, `MultiProviderTests.testAppleFoundationModelRejectsUnrepresentableTools` (+1) |
| `CalculatorTool.call(argumentsJSON:)` | method | direct | `ToolDispatcherTests.testCalculatorTool` |

### `Tools/Builtin/FileSystemTool.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `FileSystemTool` | struct | direct | `ToolDispatcherTests.testFileSystemTool`, `ToolDispatcherTests.testToolAuthorizationPolicy`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` (+1) |
| `FileSystemTool.definition` | property | none | — |
| `FileSystemTool.init(rootDirectory:)` | init | direct | `ToolDispatcherTests.testFileSystemTool`, `ToolDispatcherTests.testToolAuthorizationPolicy`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` (+1) |
| `FileSystemTool.call(argumentsJSON:)` | method | direct | `ToolDispatcherTests.testFileSystemTool`, `VerificationToolsTests.toolDefinitionValidation` |
| `WebSearchTool` | struct | direct | `EcosystemIntegrationTests.testSearchTools`, `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls`, `ToolDispatcherTests.webSearchResultsAreUntrusted` (+2) |
| `WebSearchTool.definition` | property | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `WebSearchTool.init()` | init | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `WebSearchTool.init(searchHandler:)` | init | direct | `EcosystemIntegrationTests.testSearchTools`, `VerificationToolsTests.toolDefinitionValidation` |
| `WebSearchTool.init(mockResults:)` | init | direct | `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls`, `ToolDispatcherTests.webSearchResultsAreUntrusted`, `VerificationToolsTests.toolDefinitionValidation` |
| `WebSearchTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSearchTools`, `VerificationToolsTests.toolDefinitionValidation` |
| `DeviceInfoTool` | struct | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `DeviceInfoTool.definition` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `DeviceInfoTool.init()` | init | direct | `MCPToolAdapterTests.mcpServerBridgeExecution`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `DeviceInfoTool.call(argumentsJSON:)` | method | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `WebSearchTool.outputProvenance` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |

### `Tools/Builtin/MemoryTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MemorySearchTool` | struct | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `MemorySearchTool.definition` | property | none | — |
| `MemorySearchTool.init(searchHandler:)` | init | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `MemorySearchTool.init(mockMemories:)` | init | none | — |
| `MemorySearchTool.init()` | init | none | — |
| `MemorySearchTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `MemoryStoreTool` | struct | direct | `EcosystemIntegrationTests.testMemoryTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `MemoryStoreTool.definition` | property | none | — |
| `MemoryStoreTool.init(storeHandler:)` | init | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `MemoryStoreTool.init()` | init | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `MemoryStoreTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testMemoryTools` |
| `CoreMemoryTool` | struct | direct | `EcosystemIntegrationTests.testCoreMemoryTool`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `CoreMemoryTool.definition` | property | none | — |
| `CoreMemoryTool.init(handler:)` | init | none | — |
| `CoreMemoryTool.init(initialBlocks:)` | init | direct | `EcosystemIntegrationTests.testCoreMemoryTool`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `CoreMemoryTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testCoreMemoryTool` |

### `Tools/Builtin/SandboxTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `SandboxRenderTool` | struct | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.definition` | property | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.init(renderHandler:)` | init | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.init()` | init | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxRenderTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxPatchTool` | struct | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `SandboxPatchTool.definition` | property | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxPatchTool.init(patchHandler:)` | init | direct | `EcosystemIntegrationTests.testSandboxTools` |
| `SandboxPatchTool.init()` | init | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `SandboxPatchTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool` | struct | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.definition` | property | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.init(inspectHandler:)` | init | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.init()` | init | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.init(mockDOM:)` | init | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSandboxTools`, `VerificationRealtimeSandboxMacroTests.sandboxTools` |
| `SandboxInspectDOMTool.outputProvenance` | property | direct | `VerificationRealtimeSandboxMacroTests.sandboxTools` |

### `Tools/Builtin/SearchTools.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `WebContentsTool` | struct | direct | `EcosystemIntegrationTests.testSearchTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `WebContentsTool.definition` | property | none | — |
| `WebContentsTool.init(fetchHandler:)` | init | direct | `EcosystemIntegrationTests.testSearchTools` |
| `WebContentsTool.init(mockPages:)` | init | none | — |
| `WebContentsTool.init()` | init | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `WebContentsTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSearchTools` |
| `DeepResearchAgentTool` | struct | direct | `EcosystemIntegrationTests.testSearchTools`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `DeepResearchAgentTool.definition` | property | none | — |
| `DeepResearchAgentTool.init(researchHandler:)` | init | direct | `EcosystemIntegrationTests.testSearchTools` |
| `DeepResearchAgentTool.init()` | init | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `DeepResearchAgentTool.call(argumentsJSON:)` | method | direct | `EcosystemIntegrationTests.testSearchTools` |
| `WebContentsTool.outputProvenance` | property | none | — |
| `DeepResearchAgentTool.outputProvenance` | property | none | — |

### `Tools/MCP/MCPToolAdapter.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `MCPToolSchema` | struct | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments`, `ToolDispatcherTests.importedMCPToolsAreUntrusted` |
| `MCPToolSchema.id` | property | none | — |
| `MCPToolSchema.name` | property | direct | `MCPToolAdapterTests.mcpClientBridgeValidatesArguments`, `MCPToolAdapterTests.mcpServerBridgeExecution`, `MCPToolAdapterTests.mcpToolAdapterConversion` |
| `MCPToolSchema.description` | property | direct | `MCPToolAdapterTests.mcpToolAdapterConversion` |
| `MCPToolSchema.inputSchema` | property | direct | `MCPToolAdapterTests.mcpToolAdapterConversion` |
| `MCPToolSchema.init(name:description:inputSchema:)` | init | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments`, `ToolDispatcherTests.importedMCPToolsAreUntrusted` |
| `MCPToolSchema.validate(argumentsJSON:)` | method | none | — |
| `MCPToolAdapter` | struct | direct | `MCPToolAdapterTests.mcpToolAdapterConversion`, `ToolDispatcherTests.importedMCPToolsAreUntrusted` |
| `MCPToolAdapter.init()` | init | none | — |
| `MCPToolAdapter.toMCPSchema(tool:)` | type.method | direct | `MCPToolAdapterTests.mcpToolAdapterConversion` |
| `MCPToolAdapter.fromMCP(schema:executor:)` | type.method | direct | `ToolDispatcherTests.importedMCPToolsAreUntrusted` |
| `MCPServerBridge` | class | direct | `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPServerBridge.registry` | property | none | — |
| `MCPServerBridge.init(registry:)` | init | direct | `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPServerBridge.listTools()` | method | direct | `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPServerBridge.handleToolCall(name:argumentsJSON:)` | method | direct | `MCPToolAdapterTests.mcpServerBridgeExecution` |
| `MCPClientBridge` | class | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `MCPClientBridge.init(registry:)` | init | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `MCPClientBridge.registerMCPTool(schema:invoker:)` | method | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |

### `Tools/ToolAuthorization.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolAuthorizationRequirement` | enum | direct | `VerificationToolsTests.authorizationPolicy` |
| `ToolAuthorizationRequirement.readOnly` | enum.case | direct | `VerificationToolsTests.authorizationPolicy` |
| `ToolAuthorizationRequirement.explicitApproval` | enum.case | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationToolsTests.authorizationPolicy`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `ToolAuthorizationPolicy` | struct | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+15) |
| `ToolAuthorizationPolicy.init(allowedToolNames:)` | init | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+15) |
| `ToolAuthorizationPolicy.allowAll` | type.property | direct | `GuardrailTests.nameOnlyQuery`, `VerificationPersistencePolicyTests.chatMessages`, `VerificationToolsTests.authorizationPolicy` (+1) |
| `ToolAuthorizationPolicy.allows(named:)` | method | direct | `GuardrailTests.nameOnlyQuery`, `VerificationToolsTests.authorizationPolicy`, `VerificationToolsTests.dispatcherLedgerReplay` |
| `Tool.authorizationRequirement` | property | direct | `VerificationToolsTests.authorizationPolicy` |
| `FileSystemTool.authorizationRequirement` | property | none | — |
| `MemoryStoreTool.authorizationRequirement` | property | none | — |
| `CoreMemoryTool.authorizationRequirement` | property | none | — |
| `SandboxPatchTool.authorizationRequirement` | property | none | — |
| `WebSearchTool.authorizationRequirement` | property | none | — |
| `WebContentsTool.authorizationRequirement` | property | none | — |
| `DeepResearchAgentTool.authorizationRequirement` | property | none | — |
| `CalendarTool.authorizationRequirement` | property | none | — |
| `RemindersTool.authorizationRequirement` | property | none | — |
| `NotesTool.authorizationRequirement` | property | none | — |
| `ContactsTool.authorizationRequirement` | property | none | — |
| `MailTool.authorizationRequirement` | property | none | — |
| `FilesTool.authorizationRequirement` | property | none | — |
| `MapsTool.authorizationRequirement` | property | none | — |
| `SystemControlTool.authorizationRequirement` | property | none | — |
| `TimerTool.authorizationRequirement` | property | none | — |

### `Tools/ToolDefinition.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolDefinition` | struct | direct | `CoreAIProviderTests.coreAIToolDispatch`, `CoreAIProviderTests.explicitTextGenerationAdapter`, `Group1RuntimeHardeningTests.streamRejectsToolsWithoutAdapter` (+4) |
| `ToolDefinition.id` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolDefinition.name` | property | direct | `EcosystemIntegrationTests.testRegistryEcosystemCapabilities`, `VerificationPersistencePolicyTests.chatMessages`, `VerificationRealtimeSandboxMacroTests.sandboxTools` (+2) |
| `ToolDefinition.description` | property | direct | `VerificationPersistencePolicyTests.chatMessages`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolDefinition.parametersJSONSchema` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolDefinition.init(name:description:parametersJSONSchema:)` | init | direct | `CoreAIProviderTests.coreAIToolDispatch`, `CoreAIProviderTests.explicitTextGenerationAdapter`, `Group1RuntimeHardeningTests.streamRejectsToolsWithoutAdapter` (+4) |
| `ToolDefinition.validate(argumentsJSON:)` | method | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError` | enum | direct | `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.invalidJSON` | enum.case | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.invalidSchema(_:)` | enum.case | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.invalidArguments(_:)` | enum.case | direct | `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry`, `VerificationToolsTests.toolDefinitionValidation` |
| `ToolValidationError.errorDescription` | property | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `Tool` | protocol | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `Tool.definition` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `Tool.authorizationRequirement` | property | direct | `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `Tool.outputProvenance` | property | fixture | fixture: `GuardrailTests:GuardrailTests.swift`, `VerificationToolsTests:VerificationToolsTests.swift` |
| `Tool.call(argumentsJSON:)` | method | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `Tool.outputProvenance` | property | direct | `VerificationToolsTests.authorizationPolicy`, `VerificationToolsTests.builtinToolAuthorizationAndDefinitions` |
| `ClosureTool` | struct | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+10) |
| `ClosureTool.definition` | property | direct | `VerificationToolsTests.toolDefinitionValidation` |
| `ClosureTool.init(name:description:parametersSchema:handler:)` | init | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+10) |
| `ClosureTool.call(argumentsJSON:)` | method | direct | `VerificationToolsTests.toolDefinitionValidation` |

### `Tools/ToolDispatcher.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolRegistry` | class | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `EcosystemIntegrationTests.testRegistryEcosystemCapabilities`, `GraphDurabilityTests.testLedgerCollisionFailsClosed` (+20) |
| `ToolRegistry.init()` | init | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `EcosystemIntegrationTests.testRegistryEcosystemCapabilities`, `GraphDurabilityTests.testLedgerCollisionFailsClosed` (+20) |
| `ToolRegistry.register(_:)` | method | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+16) |
| `ToolRegistry.definitions()` | method | direct | `EcosystemIntegrationTests.testRegistryEcosystemCapabilities`, `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolRegistry.tool(named:)` | method | direct | `MCPToolAdapterTests.mcpClientBridgeImport`, `MCPToolAdapterTests.mcpClientBridgeValidatesArguments` |
| `ToolDispatcher` | struct | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+17) |
| `ToolDispatcher.registry` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.authorizationPolicy` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.effectLedger` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.untrustedContextRequiresApproval` | property | direct | `VerificationToolsTests.dispatcherLedgerReplay` |
| `ToolDispatcher.init(registry:authorizationPolicy:effectLedger:untrustedContextRequiresApproval:)` | init | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+17) |
| `ToolDispatcher.dispatch(toolCalls:conversationHistory:)` | method | direct | `ToolDispatcherTests.untrustedBatchOutputGatesLaterCalls` |
| `ToolDispatcher.execute(call:conversationHistory:)` | method | direct | `EcosystemIntegrationTests.testFullEcosystemAgentGraph`, `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce` (+16) |

### `Tools/ToolEffectLedger.swift`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolEffectReceipt` | struct | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.callID` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.toolName` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.output` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.recordedAt` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReceipt.init(callID:toolName:output:recordedAt:)` | init | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReservation` | enum | none | — |
| `ToolEffectReservation.execute` | enum.case | direct | `VerificationToolsTests.effectLedgerConcurrency`, `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReservation.replay(_:)` | enum.case | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectReservation.inFlight` | enum.case | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedger` | protocol | direct | `VerificationToolsTests.effectLedgerConcurrency` |
| `ToolEffectLedger.reserve(callID:toolName:)` | method | direct | `VerificationToolsTests.effectLedgerConcurrency` |
| `ToolEffectLedger.record(_:)` | method | none | — |
| `ToolEffectLedger.release(callID:)` | method | none | — |
| `InMemoryToolEffectLedger` | class | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+4) |
| `InMemoryToolEffectLedger.init()` | init | direct | `GraphDurabilityTests.testLedgerCollisionFailsClosed`, `GraphDurabilityTests.testLedgerConcurrentReserveExecutesOnce`, `GraphDurabilityTests.testLedgerReleaseAfterFailureAllowsRetry` (+4) |
| `InMemoryToolEffectLedger.reserve(callID:toolName:)` | method | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `InMemoryToolEffectLedger.record(_:)` | method | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `InMemoryToolEffectLedger.release(callID:)` | method | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError` | enum | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError.callIDCollision(callID:)` | enum.case | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError.unreservedCall(_:)` | enum.case | direct | `VerificationToolsTests.effectLedgerLifecycle` |
| `ToolEffectLedgerError.errorDescription` | property | direct | `VerificationToolsTests.effectLedgerLifecycle` |

### `Sources/ArchonAgentMacros`

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `ToolMacro` | struct | none | — (declaration site compiled in `macrosAreInertAnnotations`) |
| `ToolMacro.expansion(of:in:)` | type.method | none | — |
| `ArchonGraphMacro` | struct | none | — (declaration site compiled in `macrosAreInertAnnotations`) |
| `ArchonGraphMacro.expansion(of:providingMembersOf:conformingTo:in:)` | type.method | none | — |
| `AgentNodeMacro` | struct | none | — (declaration site compiled in `macrosAreInertAnnotations`) |
| `AgentNodeMacro.expansion(of:providingPeersOf:in:)` | type.method | none | — |
