# ArchonKit Verification Report

## Executive summary

This report integrates the per-product verification audit of ArchonKit. Fifteen
product branches, each scoped to one product's `Sources/`, `Tests/` and
`Documentation/verification/` paths, were merged without conflicts into
`devin/exhaustive-verification-4b24fe25`.

- **Products audited:** 15 of 15 package library products. Every product has an
  evidence file in [`Documentation/verification/`](Documentation/verification/);
  no product is missing.
- **Public API units inventoried:** 6076, of which 5513 are mapped to tests by
  the product reports. The mapping depth differs by product (see
  [Limitations](#limitations)); it is not a line-coverage figure.
- **Tests added:** 1071 test functions. The package now declares 2,254 test
  functions (`@Test` and XCTest `func test…`) across 15 test targets.
- **Product bugs fixed:** 58, each inside the owning product's sources. Per-bug
  reproduction evidence is in the product reports.
- **Result:** the package and all 15 test targets build. On the macOS 26.6.2
  verification host, 6 test bundles load and pass (513 tests). The other 9
  bundles need macOS 27 frameworks and could not be executed on macOS; 14 of 15
  targets were executed on the iOS 27 simulator instead.
- **Not exhaustive.** 8 of 15 products report `partial` status, 563 inventoried
  API units have no mapped test (502 of them in ArchonAgent), and no test was
  executed on macOS 27 or visionOS by this audit.

## Package, commit, toolchain, timestamp

| Item | Value |
| --- | --- |
| Package | ArchonKit, `https://github.com/VM451/ArchonKit` |
| Base commit | `4b24fe25ff85d85d7c2a944bd361dc5407a48301` (`main`) |
| Integration branch | `devin/exhaustive-verification-4b24fe25` |
| Verified tree | merge of the 15 product branches listed below, plus one integration cleanup commit (`b431443`) |
| Host | macOS 26.6.2 (25G83), arm64 |
| Toolchain | Xcode 27.0 (27A266a), Apple Swift 6.4 (swiftlang-6.4.0.34.1) |
| Simulator | iPhone 17, iOS 27.0 |
| Evidence collected | 2026-11-29, 14:35–15:10 UTC |

## Products, API and test counts

Counts are taken from each product's report. "Inventoried" is the number of
public API units the product report lists; "Covered" is the number it maps to
at least one asserting test. Execution results are from the integrated branch
(see [Raw evidence summary](#raw-evidence-summary)).

| Product (matrix link) | Status | Inventoried | Covered | Tests added | Bugs fixed | Execution on the integrated branch | Branch head |
| --- | --- | ---: | ---: | ---: | ---: | --- | --- |
| [ArchonCore](Documentation/verification/ArchonCore.md) | complete | 180 | 180 | 54 | 3 | macOS host: 88 tests / 9 suites pass; iOS sim: 85 tests / 9 suites pass | `ad3b3d7` |
| [ArchonModels](Documentation/verification/ArchonModels.md) | partial | 632 | 632 | 70 | 6 | macOS host: bundle cannot load; iOS sim: 195 tests / 11 suites pass, 1 known issue (Keychain) | `92c7397` |
| [ArchonAgent](Documentation/verification/ArchonAgent.md) | partial | 1777 | 1275 | 95 | 3 | macOS host: bundle cannot load; iOS sim: 367 tests / 49 suites, 6 tests fail (8 issues), 1 skipped | `b5b3001` |
| [ArchonContext](Documentation/verification/ArchonContext.md) | complete | 72 | 72 | 55 | 1 | macOS host: 78 tests / 7 suites pass; iOS sim: 78 / 7 pass | `f5a9d8a` |
| [ArchonMemory](Documentation/verification/ArchonMemory.md) | partial | 873 | 867 | 156 | 7 | macOS host: bundle cannot load; iOS sim: 250 tests / 39 suites pass | `3fc31fa` |
| [ArchonMemoryProxima](Documentation/verification/ArchonMemoryProxima.md) | complete | 65 | 60 | 45 | 1 | macOS host: bundle cannot load; iOS sim: 81 tests / 12 suites pass (gated benchmarks skipped) | `1e136ab` |
| [ArchonSearch](Documentation/verification/ArchonSearch.md) | partial | 1136 | 1120 | 125 | 10 | macOS host: bundle cannot load; iOS sim: 289 tests / 49 suites pass | `0aa3928` |
| [ArchonSandbox](Documentation/verification/ArchonSandbox.md) | partial | 382 | 373 | 105 | 9 | macOS host: bundle cannot load; iOS sim: 182 tests / 20 suites pass | `3ea4ced` |
| [ArchonConnect](Documentation/verification/ArchonConnect.md) | complete | 246 | 245 | 67 | 4 | macOS host: 117 tests / 11 suites pass; iOS sim: 117 / 11 pass | `902f851` |
| [ArchonComputerUse](Documentation/verification/ArchonComputerUse.md) | complete | 214 | 213 | 78 | 5 | macOS host: 112 tests / 17 suites pass; iOS sim: 99 tests / 15 suites pass | `17506cd` |
| [ArchonVision](Documentation/verification/ArchonVision.md) | complete | 101 | 99 | 49 | 1 | macOS host: 53 tests / 4 suites pass; iOS sim: run hangs (see limitations) | `46dad0c` |
| [ArchonAutomation](Documentation/verification/ArchonAutomation.md) | complete | 138 | 123 | 52 | 3 | macOS host: 65 tests / 4 suites pass; iOS sim: 65 / 4 pass | `82ed4c6` |
| [ArchonModelsUI](Documentation/verification/ArchonModelsUI.md) | partial | 54 | 54 | 36 | 2 | macOS host: bundle cannot load; iOS sim: 51 tests / 7 suites pass | `3985095` |
| [ArchonInference](Documentation/verification/ArchonInference.md) | partial | 143 | 143 | 35 | 3 | macOS host: bundle cannot load; iOS sim: 49 tests / 7 suites pass (2 skipped by their traits) | `3740084` |
| [ArchonFull](Documentation/verification/ArchonFull.md) | partial | 63 | 57 | 49 | 0 | macOS host: bundle cannot load; iOS sim: 56 tests / 5 suites pass (35 macOS-only tests compiled, not run) | `0635dad` |
| **Total** | 7 complete, 8 partial | **6076** | **5513** | **1071** | **58** | | |

Notes on the counts:

- ArchonAgent's inventory is 1,771 `ArchonAgent` symbols plus 6
  `ArchonAgentMacros` symbols. 98 symbols are referenced only from fixtures and
  404 have no test reference.
- ArchonAutomation's 138 inventoried symbols include 15 inherited actor-runtime
  helpers that the product report excludes; 123 of 123 product symbols are
  covered.
- ArchonFull declares no symbols of its own. Its 63 units are re-exports, CLI
  commands and options, and the example-app launch contract.
- ArchonCore added 57 test functions and removed 3 that were moved unchanged
  into a serialized suite, a net of 54.

Merged branches, all based on `4b24fe25`:
`devin/verification-archon{agent,automation,computeruse,connect,context,core,full,inference,memory,memoryproxima,models,modelsui,sandbox,search,vision}-4b24fe25`.

## Integration audit

- **Scope:** every branch changes only `Sources/<Product>/`,
  `Tests/<Product>Tests/` and its own `Documentation/verification/<Product>.md`.
  No branch touched `Package.swift`, CI, or another product.
- **Conflicts:** none; all 15 merges were clean.
- **Secrets:** a pattern scan of the added lines (GitHub, OpenAI, AWS, Slack,
  Hugging Face and Google key formats, private-key headers) found nothing.
- **Weak tests:** one tautological expectation
  (`isCoreAIAvailable == isCoreAIAvailable`) was removed from
  `Tests/ArchonInferenceTests/LlamaVerificationValueTests.swift`. Two
  `#expect(error == error)` reflexivity checks remain in the ArchonSandbox and
  ArchonVision tests next to real description and inequality assertions.
- **Whitespace:** one trailing-whitespace line in
  `Sources/ArchonSandbox/Sync/AssetChunkManager.swift` was fixed.
- **Test-count cross-check:** the number of added test functions per target in
  the diff equals the number each product report claims.
- **CI skips:** `.github/workflows/ci.yml` previously ran
  `swift test --skip ArchonAgentTests --skip ArchonConnectTests`. Neither skip
  had a reproducible reason: ArchonConnectTests passes 117 of 117 tests on the
  macOS host and on the simulator, and the ArchonAgentTests failures seen in
  this audit are simulator Keychain entitlement errors that are not expected on a
  macOS run. Both skips are removed; CI now runs `swift test -j 2` over every
  target. The `swift test` helper hang cited in the old comment could not be
  checked locally because `swift test` cannot load the macOS 27 bundles on this
  host, so the pull request's CI run is the evidence for it.

## Reproduction commands

All commands run from the repository root.

```bash
export DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer

# Hygiene and repository verifiers
git diff --check 4b24fe25 HEAD
swift Tools/verify-product-scope.swift
swift Tools/verify-dependency-licenses.swift
swift Tools/verify-competitor-scorecard.swift

# Build everything, then every test target
swift build
swift build --build-tests

# Run each test bundle directly (needed on a pre-macOS-27 host)
for t in Core Context Connect ComputerUse Automation Vision Agent Models ModelsUI \
         Memory MemoryProxima Search Sandbox Inference Full; do
  xcrun xctest ".build/out/Products/Debug/Archon${t}Tests.xctest"
done

# On a macOS 27 host (what CI runs)
swift test -j 2
```

iOS 27 simulator run. The llama xcframework has no simulator slice and
`coreai-models` does not resolve CoreAI for the simulator, so this uses a
scratch copy of the tree outside the repository whose `Package.swift` differs
in exactly two ways: the `LlamaFramework` and `CoreAILM` dependencies of
`ArchonInference` are restricted to `.when(platforms: [.macOS])`, and the two
macOS-only executables (`archon-model`, `archon-example-app`) are removed.
Sources and tests are unmodified.

```bash
xcodebuild test -skipMacroValidation -skipPackagePluginValidation \
  -scheme ArchonKit-Package \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -skip-testing:ArchonVisionTests
```

## Raw evidence summary

Seven tests were skipped by their own traits on the simulator: one in
ArchonSearchTests, one in ArchonAgentTests, two in ArchonInferenceTests and
three latency/recall benchmarks in ArchonMemoryTests and
ArchonMemoryProximaTests.

| Command | Result |
| --- | --- |
| `git diff --check 4b24fe25 HEAD` | exit 0, no output |
| `swift Tools/verify-product-scope.swift` | `PRODUCT_SCOPE_CHECK=PASS (18 targets)` |
| `swift Tools/verify-dependency-licenses.swift` | `LICENSE_CHECK=PASS (22 resolved packages, 1 binary targets)` |
| `swift Tools/verify-competitor-scorecard.swift` | `SCORECARD_CHECK=PASS (7 weighted tables, 6 capability tables, 17 products)` |
| `swift build` | `Build complete!`, exit 0 (124.5 s clean) |
| `swift build --build-tests` | `Build complete!`, exit 0; all 15 `.xctest` bundles produced |
| `swift test --skip-build --filter ArchonConnectTests` | exit 1 on this host: SwiftPM loads every bundle and `ArchonSearchTests` fails `dlopen` |

Direct `xcrun xctest` on the macOS 26.6.2 host:

| Bundle | Result |
| --- | --- |
| ArchonCoreTests | 88 tests in 9 suites passed |
| ArchonContextTests | 78 tests in 7 suites passed |
| ArchonConnectTests | 117 tests in 11 suites passed |
| ArchonComputerUseTests | 112 tests in 17 suites passed |
| ArchonAutomationTests | 65 tests in 4 suites passed |
| ArchonVisionTests | 53 tests in 4 suites passed |
| ArchonAgentTests, ArchonInferenceTests, ArchonFullTests | not loaded: `Library not loaded: /System/Library/Frameworks/CoreAI.framework` |
| ArchonModelsTests, ArchonModelsUITests, ArchonMemoryTests, ArchonMemoryProximaTests | not loaded: `Symbol not found` for AppIntents `allowedExecutionTargets` |
| ArchonSearchTests | not loaded: `Symbol not found` for FoundationModels `Generable.promptRepresentation` |
| ArchonSandboxTests | not loaded: `Symbol not found` for CloudKit `CKDatabase._save` |

iOS 27 simulator, integrated tree, Swift Testing results per target:

| Target | Result |
| --- | --- |
| ArchonSearchTests | 289 tests in 49 suites passed (1 skipped by its trait) |
| ArchonSandboxTests | 182 tests in 20 suites passed |
| ArchonModelsUITests | 51 tests in 7 suites passed |
| ArchonModelsTests | 195 tests in 11 suites passed with 1 known issue (Keychain unavailable) |
| ArchonMemoryTests | 250 tests in 39 suites passed (gated benchmark tests skipped) |
| ArchonMemoryProximaTests | 81 tests in 12 suites passed (gated benchmark tests skipped) |
| ArchonInferenceTests | 49 tests in 7 suites passed (2 skipped by their traits) |
| ArchonFullTests | 56 tests in 5 suites passed |
| ArchonCoreTests | 85 tests in 9 suites passed |
| ArchonContextTests | 78 tests in 7 suites passed |
| ArchonConnectTests | 117 tests in 11 suites passed |
| ArchonComputerUseTests | 99 tests in 15 suites passed |
| ArchonAutomationTests | 65 tests in 4 suites passed |
| ArchonAgentTests | 367 tests in 49 suites: 6 tests failed with 8 issues, 1 skipped |
| ArchonVisionTests | did not complete (hang, see below) |

The 6 ArchonAgentTests failures: 5 report `Keychain write error: -34018`
(`errSecMissingEntitlement`; an unhosted SwiftPM test bundle has no Keychain
entitlement on the simulator). The sixth, "SQLite crash and reopen resumes the
interrupted thread to completion", finds no stored checkpoint; the ArchonAgent
report records that it also failed at the base commit on the simulator and
passes on a macOS host.

No GitHub Actions result is recorded here. CI for the pull request runs after
this report is committed and is the only macOS 27 execution evidence.

## Limitations

1. **macOS 27 execution.** The host is macOS 26.6.2. Nine test bundles cannot
   load there, so `swift test` cannot run locally and macOS-only code paths in
   those products are compiled but not executed by this audit.
2. **visionOS** was neither built nor run.
3. **ArchonVisionTests hangs on the iOS 27 simulator.** With the 53-test bundle
   every Swift concurrency worker thread was blocked inside the synchronous
   `VNImageRequestHandler.perform` call made by
   `AppleVisionAnalyzer.analyze(frame:)` (`VisionAnalyzer.swift:124`), waiting
   in `VNControlledCapacityTasksQueue dispatchGroupWait`, and no test finished
   in about 5 minutes. The same bundle passes on the macOS host. The cause was
   not isolated; it may be a simulator limitation or a product defect in how
   `analyze` blocks cooperative threads under parallel load. It is open.
4. **Coverage depth is uneven.** ArchonAgent covers 1,275 of 1,777 symbols by
   index-store reference. ArchonModels, ArchonSearch, ArchonSandbox and
   ArchonMemory map symbols to tests by name or reference match with partial
   manual review. Pre-existing tests were not re-audited for assertion quality.
5. **Platform services are contract-tested only:** Keychain round trips,
   CloudKit sync, Core Spotlight, BackgroundTasks, Foundation Models, Core AI,
   Private Cloud Compute, native llama.cpp sessions, real background
   `URLSession` transfers, live network catalogs, real model loads, live MCP
   servers, the `agent-browser` and `cua-driver` CLIs, Accessibility/TCC, and
   SwiftUI interaction flows.
6. **Macros.** The three ArchonAgent macros expand to nothing, and macro
   expansion is untested because it needs a `Package.swift` change.
7. **Known defects and observations left unchanged**, described in the product
   reports: `HuggingFaceCatalog.searchPage` can drop surplus matches on a
   server page; `LLMAsJudgeEvaluator` passes when the judge output has no
   parsable score; `ContextBuilder.summarizedSnapshot` does not re-apply the
   budget to summarizer output; ArchonSandbox CRDT equal-timestamp
   non-convergence, substring-based patch success detection and CloudKit
   cache-before-validate; ArchonComputerUse CLI argument injection and missing
   CLI timeout; `EmbeddingRerankTests.languageCodeRegions()` is
   non-deterministic on the simulator (it passed in this run).
8. **Bug reproduction.** Four of the ten ArchonSearch fixes were established by
   source inspection with a regression test added, without a retained pre-fix
   failure log.
9. **Build warning.** SwiftPM reports one unhandled file
   (`Tests/ArchonSearchTests/Fixtures/answer-quality.json`); fixing it needs a
   `Package.swift` change, which was out of scope.
10. **Simulator harness.** `xcodebuild test` did not exit after the last test
    target finished and was terminated manually; the results above are from its
    log.

## Approval status

**Not approved as exhaustively verified.** The integrated branch builds, passes
every repository verifier, and passes every test that could be executed except
the simulator Keychain and checkpoint failures listed above. Approval for merge
depends on the pull request's CI run on macOS 27, which now includes
ArchonAgentTests and ArchonConnectTests. The limitations above remain open
after merge.
