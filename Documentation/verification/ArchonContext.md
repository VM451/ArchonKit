# ArchonContext verification report

- Product: `ArchonContext` (library target `ArchonContext`, test target `ArchonContextTests`)
- Branch: `devin/verification-archoncontext-4b24fe25`, based on `4b24fe25ff85d85d7c2a944bd361dc5407a48301`
- Toolchain: Xcode 27.0 (27A266a), Apple Swift 6.4 (swiftlang-6.4.0.34.1), `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer`
- Host: macOS 26.6.2 (arm64). The bundle loads and runs on this host even though the package deployment target is macOS 27, because ArchonContext uses only Foundation/ArchonCore.

## Purpose

`ArchonContext` assembles request-scoped model context from registered `ContextContributor`s. It runs contributors concurrently, puts fragments in a deterministic order (priority descending, then identity), applies optional byte/fragment/token budgets with truncation marking, optionally routes fragments through a host-supplied `ContextSummarizer`, and enforces optional per-contributor latency budgets that fail closed. It does not persist anything, execute tools, or judge trust.

## Inventory method

1. Symbol graph: `xcrun swift-symbolgraph-extract -module-name ArchonContext -I .build/out/Products/Debug -target arm64-apple-macosx27.0 -sdk $(xcrun --show-sdk-path) -minimum-access-level public -output-dir /tmp/sg`. It emitted 114 public symbols.
2. 39 of those have no source location in this module. They are stdlib/Foundation inherited or synthesized members: `!=`, `hash(into:)`, `hashValue`, `LocalizedError` `failureReason`/`helpAnchor`/`recoverySuggestion`/`localizedDescription`, actor `assertIsolated`/`assumeIsolated`/`preconditionIsolated`/`withSerialExecutor`, Swift Testing `rawAttachmentValueRepresentation`/`makeFromRawAttachmentValue`, synthesized `ContextTrust.init(from:)`/`encode(to:)`/`init(rawValue:)`. 3 more (`isCancellation` on the three error enums) are declared in `Sources/ArchonCore/ArchonCore.swift` and belong to ArchonCore. **That leaves 72 symbols declared in `Sources/ArchonContext`, and those are the inventory below.**
3. Cross-checked by reading all 4 source files (`ArchonContext.swift`, `ContributorLatency.swift`, `Summarization.swift`, `TokenProfiles.swift`). Behavior from conformances (`Codable` encode/decode, `Equatable`, `CaseIterable.allCases`, `RawRepresentable`, `Identifiable`, `LocalizedError.localizedDescription`) is also asserted where it matters, but it is not counted in the 72.

## API coverage matrix (72/72 declared symbols covered by behavioral assertions)

Test file abbreviations: **ACT** = `ArchonContextTests.swift` (existing), **CLT** = `ContributorLatencyTests.swift` (existing), **ST** = `SummarizationTests.swift` (existing), **TPT** = `TokenProfileTests.swift` (existing), **MV** = `ContextModelVerificationTests.swift` (new), **BV** = `ContextBuilderVerificationTests.swift` (new), **SLV** = `SummarizationLatencyVerificationTests.swift` (new).

| Symbol(s) | Count | Covering tests (behavior asserted) |
| --- | --- | --- |
| `enum ContextTrust`, cases `trusted`/`untrusted`/`unknown` | 4 | MV `trustRawValues` (raw values, invalid raw values, allCases, JSON round trip); ACT `tokenBudgetAndProvenance`; ST `hostSummarizer`; SLV `summarizerOutputReordered` |
| `struct ContextFragment`, `init(id:source:content:priority:metadata:provenance:trust:)`, `id`, `source`, `content`, `priority`, `metadata`, `provenance`, `trust` | 9 | MV `fragmentDefaults` (UUID default id, defaults), `fragmentExplicitFields` (every field, Identifiable), `fragmentRoundTrip`; BV `truncationMetadataMerge` |
| `ContextFragment.init(from:)` | 1 | MV `fragmentRoundTrip`, `fragmentLegacyDecoding` (missing or null optional keys), `fragmentInvalidDecoding` (7 malformed payloads) |
| `struct ContextBudget`, `init(maxUTF8Bytes:maxFragments:maxTokens:)`, `maxUTF8Bytes`, `maxFragments`, `maxTokens` | 5 | MV `budgetValidValues` (nil/0/Int.max, Equatable), `budgetRejectsNegatives` (each field, Int.min); ACT `invalidBudget`; BV budget tests |
| `enum ContextBuilderError`, `.invalidBudget`, `errorDescription` | 3 | MV `budgetRejectsNegatives`, `builderErrorDescription` (exact text plus `localizedDescription`); ACT `invalidBudget` |
| `struct ContextSnapshot`, `init(fragments:createdAt:)`, `fragments`, `createdAt` | 4 | MV `snapshotOrdering`, `snapshotOrderingIsTotal`, `snapshotCodable` (explicit and default `createdAt`) |
| `ContextSnapshot.init(from:)` | 1 | MV `snapshotCodable`, `snapshotInvalidDecoding`; ACT `decodingIsDeterministic` |
| `ContextSnapshot.assembledText` | 1 | MV `assembledTextFormat` (exact header/separator, empty); BV `byteBudgetBoundaries` |
| `protocol ContextContributor`, `id`, `makeContextFragment()` | 3 | BV registry tests (`duplicateInitIDs`, `blankIdentifierVariants`, `contributorInvocationCount`); ACT `blankContributorIDIgnored`, `contributorThrowFailsClosed` |
| `protocol ContextTokenEstimator`, `estimateTokens(_:)` | 2 | BV `injectedEstimator`, `multiFragmentTokenBudget` (custom character-count estimator drives budget); TPT `budgetInterplay` |
| `struct UTF8ContextTokenEstimator`, `init()`, `estimateTokens(_:)` | 3 | MV `utf8Estimator` (0/1/4/5 bytes, multibyte, grapheme, 4 000 bytes); TPT `fallbackParity` |
| `actor ContextBuilder`, `init(contributors:tokenEstimator:)` | 2 | BV `emptyBuilder`, `duplicateInitIDs`, `blankIdentifierVariants`, `injectedEstimator` |
| `ContextBuilder.register(_:)` | 1 | BV `registerAddsAndReplaces`, `blankIdentifierVariants`, `concurrentMutation` |
| `ContextBuilder.removeContributor(id:)` | 1 | BV `removeContributor` (unknown/empty ids are no-ops, removed contributor never invoked), `blankIdentifierVariants`, `concurrentMutation` |
| `ContextBuilder.snapshot(budget:latencyPolicy:)` | 1 | BV (all budget, ordering, concurrency, cancellation tests); ACT; CLT |
| `ContextBuilder.summarizedSnapshot(budget:summarizer:fallbackToTruncation:latencyPolicy:)` | 1 | SLV summarization tests; ST; CLT `composesWithSummarization` |
| `enum TimeoutAction`, `.failClosed` | 2 | SLV `latencyPolicyValues` |
| `struct ContributorLatencyPolicy`, `init(perContributorTimeout:onTimeout:)`, `perContributorTimeout`, `onTimeout` | 4 | SLV `latencyPolicyValues` (stored values, default, 1 ns minimum, Equatable, -1 ns rejected); CLT `invalidPolicy` |
| `enum ContributorLatencyError`, `.invalidPolicy`, `.contributorTimeout(id:)`, `errorDescription` | 4 | SLV `latencyErrorDescriptions`, `timeoutIsPrompt`, `timeoutNotMaskedBySummarizationFallback`; CLT `timeoutFailsClosed` |
| `protocol ContextSummarizer`, `summarize(_:budget:)` | 2 | SLV `summarizerInputs` (receives ordered, untruncated fragments plus the exact budget, `ContextBudget()` when nil), `summarizerOutputReordered` |
| `enum ContextSummarizationError`, `.unavailable(_:)`, `.failed(_:)`, `errorDescription` | 4 | SLV `summarizationErrorDescriptions`, `failedSummarizer`; ST `throwingSummarizer` |
| `enum ModelFamilyTokenProfile` + 7 cases | 8 | MV `familyDivisorTable` (raw value, `init(rawValue:)`, allCases order); TPT `perFamilyDivisors` |
| `struct FamilyAwareTokenEstimator`, `init(family:charsPerToken:)`, `family`, `charsPerToken`, `estimateTokens(_:)`, `divisor(for:)` | 6 | MV `familyDivisorTable` (every family divisor and rounding), `familyOverride` (override, Int.min clamp, multibyte); TPT `overrideClamp`, `fallbackParity`, `budgetInterplay` |
| **Total** | **72** | |

## Test categories

- **Normal**: ordering by priority, assembly format, summarizer pass-through, estimator values.
- **Boundary/limits**: byte budget at every header/separator boundary (`byteBudgetBoundaries`: Int.max, 20, 19, 15, 14, 9, 8, 4, 3 bytes); zero byte/token/fragment budgets; `Int.max`/`Int.min` priorities and limits; 1 ns timeout; grapheme-cluster-safe truncation (ZWJ emoji, combining accents).
- **Invalid input/errors**: negative budgets per field, non-positive timeouts, 7 malformed fragment JSON payloads, 3 malformed snapshot payloads, typed contributor/summarizer/timeout errors propagate unmasked.
- **State/lifecycle**: duplicate ids, register-replace, remove (known, unknown, padded ids), invocation counts, non-mutation across budgeted and unbudgeted snapshots.
- **Concurrency/cancellation**: 64 concurrent registrations, interleaved removals and snapshots, a failing contributor cancels a 60 s sibling (finishes in < 10 s), pre-cancelled task never invokes contributors, mid-flight cancellation with and without a latency policy (CancellationError, not timeout), cancellation honored after a summarizer that ignores cancellation, summarizer-thrown `CancellationError` never masked by fallback, timeouts not masked by summarization fallback.
- **Integration/cross-product**: see limitations. Covered within the product: summarization combined with latency policy and budgets, injected estimators combined with budgets.

## Mocks and doubles

Only the host-supplied seams are doubled: `ContextContributor` (`StaticContributor`, `FailingContributor`, `CountingContributor` in `VerificationSupport.swift`), `ContextSummarizer` (recording/throwing/empty/cancellation-ignoring summarizers), and `ContextTokenEstimator` (`CharacterCountEstimator`). The system under test (`ContextBuilder`, `ContextSnapshot`, estimators, policies) always runs for real. There is no external I/O.

## Bug fixed: snapshot order depended on contributor completion order

- **Doc contract**: `Documentation/reference/products/context.md` says contributor work is "normalized into deterministic order before the snapshot is returned".
- **Reproducing tests**:
  - `ContextBuilderVerificationTests.completionOrderIndependence`: two contributors (`c1`, `c2`) return fragments with the same `id`, `source` and `priority` and different content; each run delays a different one by 150 ms.
  - `ContextModelVerificationTests.snapshotOrderingIsTotal`: permutes `ContextSnapshot(fragments:)` input that contains duplicate id/source fragments.
- **Expected**: the same order regardless of which contributor finishes first or how the input is permuted.
- **Actual before the fix** (session log, 78 tests, 7 issues, all in these 2 tests):
  - `Expectation failed: c1Slow == c2Slow`
  - `Expectation failed: ContextSnapshot(fragments: Array(permutation)).fragments == expected` (×3)
- **Root cause**:
  - `collectFragments` appended fragments in task-group completion order.
  - `ContextSnapshot.ordered` broke ties only by `priority`, `id`, `source`, so equal keys kept that nondeterministic order.
- **Fix** (`Sources/ArchonContext/ArchonContext.swift`):
  - (1) Child tasks return `(index, fragment)` and results are placed by contributor-id order, not completion order.
  - (2) The tie-break continues with `content`, then `provenance` (nil first), `trust.rawValue`, and sorted `metadata`, so the order is total for distinct fragments.
  - No public API changed, and the documented priority→id→source precedence is unchanged.
- **After the fix**: 78/78 pass (session log), and 5 consecutive reruns each pass 78/78.

## Commands and evidence (all run in this session)

| Command | Result |
| --- | --- |
| `DEVELOPER_DIR=… swift build --target ArchonContext` | `Build complete!`, exit 0 |
| `DEVELOPER_DIR=… swift build --target ArchonContextTests` | `Build complete!`, exit 0. Only warning is the pre-existing package-level "found 1 file(s) which are unhandled". |
| `DEVELOPER_DIR=… swift build --target ArchonMemory` (downstream consumer of ArchonContext) | `Build complete!`, exit 0 |
| `DEVELOPER_DIR=… xcrun xctest .build/out/Products/Debug/ArchonContextTests.xctest` on base commit, before any changes | `Test run with 23 tests in 4 suites passed` |
| Same, with new tests and before the fix | `Test run with 78 tests in 7 suites failed … with 7 issues` (only the 2 reproducing tests) |
| Same, after the fix | `✔ Test run with 78 tests in 7 suites passed after 1.233 seconds.` |
| Same, repeated 5 times | 5 × `✔ Test run with 78 tests in 7 suites passed` (0.625–0.662 s) |
| `DEVELOPER_DIR=… swift test --skip-build --filter ArchonContextTests` | Exit 1: `ArchonVisionTests.xctest doesn't exist`. `swift test` requires every test bundle to be built; unrelated to ArchonContext. Direct `xctest` execution above is the complete run. |
| `git diff --check` | clean |

The full `ArchonContextTests` suite (78 tests: 23 existing + 55 new) runs on this VM, so nothing is skipped.

## Edge cases proven

- When exactly the next header fits (`maxUTF8Bytes` = used + separator + header), the fragment is kept with empty content and marked `archon.truncated = "true"`. This is pinned behavior.
- Truncation never splits a `Character`. A fragment whose first grapheme does not fit is kept with empty content and marked truncated.
- Only the final included fragment is truncated, and assembly stops after it.
- A pre-existing `archon.truncated: "false"` is preserved when content is whole and overwritten with `"true"` when truncated. Other metadata, provenance, trust, id, source and priority are preserved.
- A `nil` summarizer always truncates, even with `fallbackToTruncation: false`. This matches the source doc comment. The reference doc wording ("A nil or throwing summarizer falls back … when `fallbackToTruncation` is set") is ambiguous about this.
- Summarizers receive all ordered fragments before any budget is applied.
- Contributor failures and timeouts in `summarizedSnapshot` propagate even with fallback enabled, and the summarizer is not invoked.

## Observations (not changed)

- `summarizedSnapshot` returns summarizer output as-is and does **not** re-apply the budget. A summarizer that ignores its budget can exceed it (`summarizerOutputNotRebudgeted` pins this). The docs do not promise post-summarization enforcement, so this is reported, not changed. Maintainers may want to re-apply `budget` to summarizer output to fail closed.

## Limitations

- **Cross-product integration**: `ArchonContextTests` depends only on `ArchonContext` in `Package.swift`, which this audit may not edit. So `ArchonMemory.CoreMemoryBlockContributor` (the only in-repo `ContextContributor` outside this product) and the `ArchonFull` re-export cannot be exercised from this target. Their compile compatibility with the fix was checked by building `ArchonMemory`.
- No platform-, permission- or hardware-bound APIs exist in this product.
- Wall-clock bounds in the cancellation/timeout tests (< 10 s against 60 s sleeps) are deliberately loose to avoid flakiness. They prove promptness, not precise latency.
- Swift's `sort` is stable in practice but not documented as stable. Determinism now also comes from contributor-order collection and the total tie-break, so it does not rely on sort stability for distinct fragments.
