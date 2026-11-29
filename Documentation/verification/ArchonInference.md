# ArchonInference verification report

- Product / target: `ArchonInference` (test target `ArchonInferenceTests`)
- Base commit: `4b24fe25ff85d85d7c2a944bd361dc5407a48301`
- Branch: `devin/verification-archoninference-4b24fe25`
- Toolchain: `/Applications/Xcode-27.0-RC.app/Contents/Developer` (Swift 6.4), host macOS 26.6.2
- Status: **partial** — every inventoried public API has a behavioral test, but tests that need the
  native llama.cpp slice (`LlamaFramework`, macOS-only) or Core AI could not execute on this host (see Limitations).

## Purpose

`ArchonInference` is the local-first, on-device inference product. It selects an explicitly supplied
Apple Core AI model when Core AI is available, otherwise an explicit GGUF model run through llama.cpp
(`LlamaLocalProvider`). It never selects a cloud provider implicitly. Before any native load it validates
configuration, file paths and symlink policy, parses the GGUF header (`LlamaGGUFInspector`), estimates peak
memory (`LlamaGGUFMetadata.estimatedMemory`), and enforces a device memory budget. `LlamaModelManager` and
`LlamaModelRuntimeAdapter` manage resident models, switching, thermal/memory pressure, and `ArchonModels` integration.

## Inventory method

1. Source scan of `Sources/ArchonInference/*.swift` for `public` declarations and enum `case`s of public enums
   (`grep -n "^\s*public \|^\s*case "`), deduplicated by hand against each file.
2. Cross-checked against the existing tests and the module surface imported by `@testable import ArchonInference`.
3. `swift package dump-symbol-graph` was **not** run: it rebuilds every package dependency (MLX, Core AI models)
   for the host, which is the step that fails on this macOS 26 host. The source scan is the inventory of record.

Result: **117 public declarations + 26 public enum cases = 143 APIs**. Internal seams (`LlamaBackendDriver`,
`LlamaLoadedSession`, `LlamaStreamTokenEvent`, GGUF reader, stream decoders, chat formatting) are not counted.

## API coverage matrix

Test-file abbreviations: **VV** = `LlamaVerificationValueTests.swift`, **VL** = `LlamaVerificationLifecycleTests.swift`,
**IS** = `InferenceSelectionTests.swift`, **GI** = `LlamaGGUFInspectorTests.swift`, **LP** = `LlamaLocalProviderTests.swift`,
**MM** = `LlamaModelManagerTests.swift`.

| API (count) | Behavior asserted | Tests |
|---|---|---|
| `InferenceSelectionError` type, `.noAvailableBackend`, `errorDescription` (3) | exact description; thrown when no model supplied | VV `inferenceSelectionErrorDescription`; IS `rejectsMissingModels` |
| `ArchonInference` enum, `CoreAIModel` + `directory`, `maxContextTokens`, `predictedPeakMemoryBytes`, `init` (6) | stored values; defaults | VV `coreAIModelAndSelection` |
| `ArchonInference.isCoreAIAvailable` (1) | matches platform; Core AI model rejected/validated accordingly | VV `coreAIModelAndSelection`; IS `validatesNativeModelBeforeConsideringGGUFFallback` (Core AI hosts only) |
| `ArchonInference.makeProvider(coreAIModel:ggufModelURL:llamaConfiguration:)` (1) | no backend → error; GGUF without native runtime → never selects unavailable backend | VV `coreAIModelAndSelection`; IS `rejectsMissingModels`, `selectsExplicitGGUFWithoutCoreAI` (native hosts only) |
| `LlamaConfiguration` type, 15 stored options, `init`, `.standard`, `.memoryConstrained` (19) | exact default/preset values; Codable round-trip; Hashable | VV `configurationDefaultsAndPresets`, `configurationCodableAndHashable` |
| `LlamaConfiguration.validate()` (1) | every inclusive/exclusive bound (context 128…1 048 576, batch 1…context, threads, topK, minP, repeat penalty/lastN, grammar) | VV `configurationValidationBoundaries`; LP `validatesInputsFailClosed`; VL `managerStateTransitions` |
| `LlamaProviderError` type, 16 cases, `errorDescription` (18) | distinct payload-bearing description per case; Equatable on payload; thrown on the matching paths | VV `providerErrorDescriptions`; VL `memoryGateBoundaries`, `backendFailurePropagates`, `managerUnregistered`, `nativeBackendPlatformContract`; LP `validatesInputsFailClosed` |
| `LlamaModelSource` type, `.localFile`, `.splitLocalFiles`, `fileURLs`, `primaryURL`, `identifier` (6) | accessors for single, split, empty sources; stable identifiers | VV `modelSourceAccessors`; VL `providerIdentityAndCapabilities` |
| `LlamaRuntimeInfo` type, 6 properties, `init` (8) | Codable/Equatable; values | VV `runtimeInfoContract` |
| `LlamaNativeRuntime` type, `info()` (2) | deterministic; exact "unavailable" value without llama slice; live capabilities with slice | VV `runtimeInfoContract`; LP `linksLlamaFramework` (macOS slice only) |
| `LlamaMemoryEstimate` type, 6 properties, `init` (8) | exact arithmetic, heuristic flag, Codable | VV `memoryEstimateExactArithmetic`, `memoryEstimateHeuristicAndClamping`, `metadataCodable` |
| `LlamaGGUFMetadata` type, 19 properties, `init` (21) | parsed from real GGUF bytes; defaults; Codable | VV `metadataCodable`, `inspectorDerivesKVFromHeadMetadata`; GI `parsesSyntheticGGUFv3`, `inspectsSplitGGUFShards`, `interopsWithNativeGGUFWriter` |
| `LlamaGGUFMetadata.estimatedMemory(contextLength:)` (1) | exact KV path, heuristic path, context clamping, `UInt64` saturation | VV `memoryEstimateExactArithmetic`, `memoryEstimateHeuristicAndClamping`, `memoryEstimateSaturatesOnOverflow` |
| `LlamaGGUFInspector` type, `inspect(source:allowSymlinks:)` (2) | empty/non-file/directory/missing/truncated/bad magic/version/KV count rejected; symlink opt-in | VV `inspectorRejectsMalformedSources`, `inspectorSymlinkOptIn`; GI `failsClosedOnInvalidInputs` |
| `LlamaLocalProvider` type, `id`, `capabilities`, `source`, `configuration`, `predictedPeakMemoryBytes`, 2 inits (8) | id format incl. shards; capabilities derived from config or overridden | VV/VL `providerIdentityAndCapabilities` |
| `LlamaLocalProvider.inspectMetadata()`, `predictedPeakMemory()` (2) | read header without loading; error on missing file | VL `inspectAndPredictWithoutLoading` |
| `LlamaLocalProvider.prepare()`, `unload()` (2) | single cached load, concurrent dedup, idempotent unload, reload; memory gate equal/over/zero; unload racing load | VL `prepareCachingAndConcurrentDedup`, `memoryGateBoundaries`, `unloadDuringInFlightLoadDoesNotResurrectSession`; LP `rejectsModelExceedingMemoryBudget` |
| `LlamaLocalProvider.generate(prompt:tools:options:)`, `stream(prompt:tools:options:)` (2) | text, usage, finish reason; stop sequences; JSON; tool calls in an `ArchonAgent` graph; serialized concurrency; cancellation | VL `generateReportsUsage`, `streamValidationErrors`, `concurrentGenerationsSerialize`, `cancelledQueuedStreamNeverRuns`, `cancelledGenerateThrows`; LP `streamsGeneratesAndRespectsZeroCloud`, `parsesToolCallsAndRunsInAgentGraph`, `cancelsStreamingCleanly` |
| `LlamaManagedModelState` type + 7 cases (8) | raw values; each state reached by the manager | VL `registeredModelDefaults`, `managerStateTransitions`, `managerUnloadWhileWarming` |
| `LlamaRegisteredModel` type, 5 properties, `init` (7) | defaults and overrides | VL `registeredModelDefaults` |
| `LlamaModelManager` type, `init`, `register`, `state`, `loadedModelIDs`, `loadedMemoryBytes`, `provider`, `load`, `switchTo`, `unload`, `unloadAll`, `handleMemoryPressure` (12) | state machine, thermal critical → 0 budget, budget equal/over, concurrent load dedup, unload while warming, pressure levels | VL `managerUnregistered`, `managerStateTransitions`, `managerThermalAndBudgetBoundaries`, `managerConcurrentLoadDedup`, `managerUnloadWhileWarming`, `managerMemoryPressure`; MM `managesResidentModelsAndMemoryPressure` |
| `LlamaModelRuntimeAdapter` type, `init`, `load(model:)`, `unload(model:)`, `provider(for:)` (5) | resolves first sorted `.gguf`, provider reuse, missing dir / no gguf / non-gguf format / bad config / zero estimate, symlinks | VL `runtimeAdapterResolution`; MM `runtimeAdapterValidationAndLifecycle` |
| **Total** | | **143 inventoried / 143 with a behavioral test** |

The 11 `LlamaConfiguration` options that only change native llama.cpp behavior (`gpuLayerCount`, `threadCount`,
`useMemoryMap`, `useFlashAttention`, `topK`, `minP`, `repeatPenalty`, `repeatLastN`, `seed`, `chatTemplateOverride`,
`customGBNFGrammar`) are covered at the value, validation and Codable level only; their effect inside llama.cpp
was not executed on this host.

## Tests added (35)

`LlamaVerificationValueTests.swift` — suite "ArchonInference verification: configuration, errors, sources, metadata, runtime info" (15):
`configurationDefaultsAndPresets`, `configurationValidationBoundaries`, `configurationCodableAndHashable`,
`providerErrorDescriptions`, `inferenceSelectionErrorDescription`, `modelSourceAccessors`,
`memoryEstimateExactArithmetic`, `memoryEstimateHeuristicAndClamping`, `memoryEstimateSaturatesOnOverflow`,
`metadataCodable`, `inspectorDerivesKVFromHeadMetadata`, `inspectorRejectsMalformedSources`, `inspectorSymlinkOptIn`,
`runtimeInfoContract`, `coreAIModelAndSelection`.

`LlamaVerificationLifecycleTests.swift` — suite "ArchonInference verification: provider lifecycle, concurrency, cancellation" (12):
`providerIdentityAndCapabilities`, `inspectAndPredictWithoutLoading`, `prepareCachingAndConcurrentDedup`,
`memoryGateBoundaries`, `backendFailurePropagates`, `generateReportsUsage`, `streamValidationErrors`,
`concurrentGenerationsSerialize`, `unloadDuringInFlightLoadDoesNotResurrectSession`, `cancelledQueuedStreamNeverRuns`,
`cancelledGenerateThrows`, `nativeBackendPlatformContract`.

Suite "ArchonInference verification: LlamaModelManager and LlamaModelRuntimeAdapter" (8):
`managerUnregistered`, `registeredModelDefaults`, `managerStateTransitions`, `managerThermalAndBudgetBoundaries`,
`managerConcurrentLoadDedup`, `managerUnloadWhileWarming`, `managerMemoryPressure`, `runtimeAdapterResolution`.

### External I/O stub

`LlamaVerificationSupport.swift` defines `VerificationBackend` / `VerificationSession`, which conform to the
internal `LlamaBackendDriver` / `LlamaLoadedSession` seam. They replace **only** the native llama.cpp call
(model load + token decode), which is unavailable on the iOS Simulator slice. Everything above that seam —
configuration validation, real GGUF file parsing from bytes written to a temp directory, memory gating,
session caching, generation serialization, cancellation, prompt formatting, stop-sequence and tool-call parsing,
the manager state machine and the `ArchonModels` adapter — is the real product code. The stub records loads,
unloads, requests and maximum concurrent generations so tests assert observable effects.

## Bugs fixed

All three were reproduced by running the new tests against the unmodified base sources
(`git stash push -- Sources/ArchonInference`), then re-run with the fix.

1. **Unload during an in-flight load resurrected the session** (`LlamaSessionCoordinator.swift`).
   - Test: `unloadDuringInFlightLoadDoesNotResurrectSession`.
   - Expected: `prepare()` that loses a race with `unload()` throws `CancellationError`, the late session is unloaded, and the next `prepare()` loads again.
   - Actual (base): `prepare()` succeeded, the late session was cached after `unload()` returned (native memory kept resident), `sessionUnloads == 0`, and the next `prepare()` did not reload.
   - Fix: loads run in a shared in-flight `Task`; concurrent callers await it; if `unload()` cleared it while in flight, the result is unloaded and `CancellationError` is thrown.
2. **A stream cancelled while queued for the generation slot still ran on the llama context** (`LlamaSessionCoordinator.swift`).
   - Test: `cancelledQueuedStreamNeverRuns`.
   - Expected: cancelling a queued request removes it from the queue; the backend sees one request.
   - Actual (base): the cancelled request ran after the first one finished (`requests == 2` instead of 1, 3 instead of 2).
   - Fix: waiters are tagged with a UUID and removed/resumed with `CancellationError` from a task-cancellation handler; `Task.checkCancellation()` runs right after the slot is acquired.
3. **Cancelling `generate` mid-stream returned a partial response as success** (`LlamaLocalProvider.swift`).
   - Test: `cancelledGenerateThrows`.
   - Expected: `CancellationError`.
   - Actual (base): a successful `ModelResponse` with truncated text.
   - Fix: `try Task.checkCancellation()` after the stream loop in `generate`.

## Commands and evidence

All commands run in `/Users/devin/repos/ArchonKit-verify-inference` unless noted.

| Command | Result |
|---|---|
| `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonInference` | exit 0, `Build complete!` |
| `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonInferenceTests` | exit 0, `Build complete!` |
| Direct macOS execution of the built test bundle (`xcrun xctest` on the `.xctest` produced by the build above) | **not runnable**: `Library not loaded: /System/Library/Frameworks/CoreAI.framework`, then AppIntents symbol mismatch, then segfault (exit 139) — host is macOS 26, bundle requires macOS 27 frameworks |
| iOS 27.0 simulator (iPhone 17), scratch copy (see below): `xcodebuild test -scheme ArchonKit-Package -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' -derivedDataPath ./dd -only-testing:ArchonInferenceTests -skipMacroValidation -skipPackagePluginValidation` | **exit 0** — `✔ Test run with 49 tests in 7 suites passed` (47 passed, 2 skipped by their own `.enabled(if:)` traits). Repeated 3 times, all passed (1.20–1.23 s). |
| Same simulator command with `Sources/ArchonInference` reverted to base | exit 65 — 7 issues in exactly the 3 regression tests above; the other 44 executed tests passed (2 skipped) |
| `git diff --check` | clean |

Simulator scratch copy: `/Users/devin/repos/.archon-inference-scratch` contains symlinks to this worktree's
`Sources/` and `Tests/` plus a copy of `Package.swift` with the macOS-only executables removed and
`LlamaFramework` / `CoreAILM` restricted to macOS (the llama xcframework has no simulator slice and `coreai-models`
cannot resolve `CoreAI` for the simulator). The repository `Package.swift` was not changed.

## Edge cases proven

- Configuration bounds at both inclusive edges and one past each (e.g. context 127/128 and 1 048 576/1 048 577; batch 0/1/context/context+1).
- Memory gate: peak == budget loads; budget + 1 fails with the exact payload; zero estimate fails closed; GGUF-derived estimate enforced when no explicit peak.
- Thermal `.critical` gives a zero budget; `.fair` loads.
- `estimatedMemory` exact KV arithmetic, heuristic fallback flag, non-positive context clamping, `UInt64.max` saturation.
- GGUF inspector: empty split source, non-file URL, directory, missing file, truncated header, symlink rejected by default and followed only with `allowSymlinks`.
- Concurrency: 6 concurrent `prepare()` → 1 load; 5 concurrent manager loads → 1 load; 4 concurrent `generate` → max 1 active generation.
- Cancellation: queued stream, in-flight `generate`, unload racing a provider load, unload of a warming manager model (`.cancelled` state, session released).
- Integration: `ArchonModels.InstalledModel` → `LlamaModelRuntimeAdapter` (directory resolution, format rejection), `ArchonCore.ArchonDeviceCapabilities` budgets, `ArchonModels.ModelMemoryPressure`, and `ArchonAgent` graph tool calls (existing LP test).

## Limitations

- **Native llama.cpp not executed.** `LlamaFramework` ships only a macOS slice, and the macOS test bundle cannot load on this macOS 26 host. On the simulator `canImport(llama)` is false, so `LlamaNativeBackend`, `LlamaNativeSession`, native prompting/sampling and the native-only configuration options were not exercised. `linksLlamaFramework` is not compiled there and `selectsExplicitGGUFWithoutCoreAI` is skipped. The strongest runnable contract is `nativeBackendPlatformContract` and `runtimeInfoContract`: without the slice the provider fails closed with `unavailableOnPlatform` and `info()` returns the exact unavailable value.
- **Core AI not executed.** `ArchonInference.isCoreAIAvailable` is false on the simulator, so `validatesNativeModelBeforeConsideringGGUFFallback` is skipped; `coreAIModelAndSelection` asserts the unavailable-branch behavior.
- **Symbol graph not generated** (see Inventory method); the inventory comes from a source scan.
- Timing-based cancellation tests use 30–400 ms windows; they passed in 3 of 3 runs plus the base-revision run.
