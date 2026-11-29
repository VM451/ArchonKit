# ArchonFull verification report

- Branch: `devin/verification-archonfull-4b24fe25` (base `4b24fe25ff85d85d7c2a944bd361dc5407a48301`)
- Scope: `ArchonFull` library, `ArchonModelCLI` (`archon-model`), `ArchonExampleApp` (`archon-example-app`)
- Toolchain: `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer` (Swift 6.4, macOS 27 SDK)
- Host: macOS 26.6.2 (arm64). The package's minimum platform is macOS 27.
- Status: **partial**. All tests compile. The 56 cross-platform tests (including the 14 new re-export tests) **passed** on the iOS 27 Simulator. The 35 macOS-only executable-contract tests compile but could not run on this macOS 26 host (see Limitations).

## Integration update at `6bd132d` (2026-11-29)

The first direct macOS 27 `.xctest` run exposed two executable-contract defects in `archon-model`: `inspect` printed the byte-count description of `Data` instead of the JSON manifest, and the documented `--coreai-models` spelling was not accepted because ArgumentParser synthesized `--core-ai-models`. Both are fixed in `Tools/ArchonModelCLI/main.swift`; the target builds locally. The CLI cannot execute on the macOS 26 verification host because `CoreAI.framework` is absent, so final runtime evidence is the macOS 27 CI run recorded in the top-level `VERIFICATION_REPORT.md`.

## 1. Product purpose

| Target | Product | Purpose |
| --- | --- | --- |
| `ArchonFull` | library `ArchonFull` | Umbrella import. `Sources/ArchonFull/ArchonFull.swift` has exactly 12 `@_exported import` lines and no declarations of its own. |
| `ArchonModelCLI` | executable `archon-model` | Developer CLI: inspect, validate, package, search, download, convert, benchmark, catalog-lint, device-fit, prep-recipe. |
| `ArchonExampleApp` | executable `archon-example-app` | SwiftUI sample host. Shows the model library, Hugging Face discovery, storage, the Apple system model and runtime status. |

Behavior for each re-exported module is tested in that module's own test target (`ArchonCoreTests`, `ArchonModelsTests`, `ArchonAgentTests`, ...). The ArchonFull tests prove three things: each module is reachable through `import ArchonFull` alone, a representative behavior works through that import, and the products integrate with each other.

## 2. Public API inventory

How the inventory was built:
- **Source scan:** `grep -E "^\s*(public|open) "` over `Sources/ArchonFull`, `Tools/ArchonModelCLI` and `Examples/ArchonExampleApp` found **0** public/open declarations. The only declarations in `ArchonFull` are the 12 re-exports. All CLI types are `private`, and the `@main struct ArchonModelCLI` is internal. The example app's only non-private type is the internal `@main struct ArchonExampleApp: App`.
- **Manifest:** `Package.swift` was read, not edited. ArchonFull's dependency list is the same 12 modules as the re-exports. This is checked by a test.
- **CLI surface:** every `@Option` / `@Flag` / `@Argument` in `Tools/ArchonModelCLI/main.swift` was listed per command (39 parameters).
- **Symbol graph:** `swift build --target ArchonFull -Xswiftc -emit-symbol-graph` (separate scratch path) emitted `ArchonFull.symbols.json` with 176,614 symbols. Classifying each symbol by the module in its mangled precise identifier gives **0** symbols owned by `ArchonFull`. Every symbol comes from a re-exported module or from one of those modules' own transitive exports (largest groups: SwiftUI 152,038, Foundation 6,578, ArchonAgent 1,929, ArchonSearch 1,210, ArchonMemory 872, ArchonModels 657). This agrees with the source scan.

The public contract therefore has these units:

| Unit kind | Count |
| --- | --- |
| Re-exported modules (`@_exported import`) | 12 |
| CLI commands (root `archon-model` + 10 subcommands) | 11 |
| CLI parameters (options, flags, arguments) | 39 |
| Example app launch contract | 1 |
| **Total inventoried** | **63** |
| **Mapped to concrete behavioral tests** | **57** |
| Not covered (network, runtime or hardware bound; see §7) | 6 |

"Mapped" means a test asserts observable behavior for the unit. It does **not** mean the test was executed on this host: no ArchonFullTests could execute here (§7.1).

## 3. Coverage matrix

### 3.1 Re-exports (`Tests/ArchonFullTests/ArchonFullReExportTests.swift`, suite "ArchonFull re-export surface")

This file imports only `Foundation`, `Testing` and `ArchonFull`. Each symbol therefore resolves through the umbrella import. Where a module name does not collide with a type name, the reference is module-qualified (for example `ArchonModels.ArchonModelManifest`). Two modules, `ArchonCore` and `ArchonSearch`, declare a type with the same name as the module, so their symbols are referenced unqualified.

| Module | Test | Behavior asserted |
| --- | --- | --- |
| (all 12) | `reExportListMatchesManifestDependencies` | Every line of ArchonFull.swift is `@_exported import`. The set equals the ArchonFull dependencies in Package.swift. No duplicates. `ArchonInference` is not exported. |
| ArchonCore | `archonCore` | `ArchonOSVersion` ordering and the redaction output |
| ArchonModels | `archonModels` | Manifest validation passes for a valid manifest. Empty-ID and GGUF manifests are rejected. Prep recipes fail closed. |
| ArchonAgent | `archonAgent` | Local-only routing never picks cloud and reports unavailability |
| ArchonContext | `archonContext` | Budgets reject negative values. The token estimator is deterministic. |
| ArchonMemory | `archonMemory` | Error values and filters carry the concrete values given |
| ArchonSearch | `archonSearch` | On-device configuration stays native-only |
| ArchonSandbox | `archonSandbox` | Secure configuration and workspace mutation |
| ArchonConnect | `archonConnect` | `JSONValue` round-trips through Codable. MCP risk tiers are stable. |
| ArchonComputerUse | `archonComputerUse` | An approval is valid inside its time window only |
| ArchonVision | `archonVision` | Frame validation enforces byte-size, MIME and dimension limits |
| ArchonAutomation | `archonAutomation` | Triggers validate their required fields |
| ArchonModelsUI | `archonModelsUI` (`@MainActor`) | Accessibility identifiers and view-model state transitions |
| cross-product | `crossProductManifestToCompatibility` | An ArchonModels manifest drives `ModelCompatibilityAnalyzer` device-fit decisions |

Existing ArchonFull tests (unchanged) add integration coverage through the umbrella:
- `ArchonFullCoverageTests.swift` has 37 tests: ContextBuilder contributors and failures, ComputerUseController policy and approval expiry, MCP/connect paths.
- `ArchonFullSearchSandboxTests.swift` has 5 tests: search configuration and `SearchError`, sandbox, CRDT merge and chunk reassembly, local index limits, CSP and cancellation.

### 3.2 `archon-model` (`Tests/ArchonFullTests/ArchonModelCLIContractTests.swift`, suite "archon-model CLI contract")

How the tests run the CLI:
- Black-box: each test runs the built binary as a child process (`ArchonExecutableSupport.swift`).
- `HOME` and `CFFIXED_USER_HOME` point to a throwaway directory, so the real model library is never touched.
- All fixtures are temporary manifests and directories. Nothing touches the network and no model is downloaded.
- Only mock: `convert` calls the external developer tool `uv`. A temporary `uv` shell script is placed on `PATH` in its place. This is external I/O; the CLI itself is not mocked.

| Command / parameter | Tests | Edge cases |
| --- | --- | --- |
| root `archon-model` | `rootHelp`, `usageErrors` | Help lists all 10 subcommands. Unknown subcommand gives exit 64. |
| all subcommands `--help` | `subcommandHelp` (10 arguments) | Each prints `USAGE: archon-model <name>` and exits 0 |
| `inspect <manifestPath>` | `inspectRoundTrip`, `inspectRelativePath`, `inspectErrors`, `usageErrors` | Pretty JSON decodes back to the same value. Relative paths resolve against the working directory. Missing files, malformed JSON and a missing argument fail. |
| `validate <manifestPath> [--artifact] [--json]` | `validateValid`, `validateInvalid`, `validateArtifact` | All 4 validator errors are reported. Exit 64. JSON counts match. Size mismatch (7 vs 8 bytes), missing artifact and runtime/format mismatch are caught. The no-artifact warning appears. |
| `package --manifest --artifact --output` | `packageCreatesDirectory`, `packageRefusesExistingOutput`, `packageRejectsInvalidArtifact`, `usageErrors` | `artifactPath` is sanitized (`my model` becomes `my_model`). The source is left unmodified. An existing output is refused untouched. An invalid artifact creates no output. A missing required option fails. |
| `search [query] --offline --local-path --limit --compatible-only` | `searchOffline`, `searchLimits`, `searchCompatibleOnly` | Exact `id\tname:format` lines. Query filtering works. `--limit 0` is clamped to 1. An empty catalog prints nothing. Non-integer `--limit` gives exit 64. A 900 TB model is excluded by `--compatible-only`. |
| `catalog-lint --local-path --limit --json` | `catalogLintClean`, `catalogLintFindings`, `catalogLintEmpty`, `catalogLintLimit` | Runtime/format mismatch gives exit 1 with an exact error. Raw, experimental and unsized variants produce warnings and counts. An empty directory gives 0 descriptors. `--limit 1` lints 1 descriptor. |
| `device-fit --manifest/--variant-id --local-path --device-profile --list-profiles --task --json` | `deviceFitProfiles`, `deviceFitFits`, `deviceFitTooLarge`, `deviceFitErrors`, `deviceFitVariantLookup`, `deviceFitKnownTasks` (6 arguments) | The 5 profiles print in order. Stable JSON keys. A 200 GB model on `iphone-8gb` gives `canLoad: false` with reasons. No source, unknown profile, unknown task and unknown variant are each rejected with exit 64. Lookup of a local catalog variant works. |
| `prep-recipe --from --to --family --json` | `prepRecipe`, `prepRecipeFamily`, `prepRecipeErrors`, `usageErrors` | Format input is case-insensitive. `Core-AI` is normalized to `coreAI`. A known family adds a prelude step. Unknown format, runtime and family fail. A runnable source (`mlx` to `mlx`) fails closed with nothing on stdout. |
| `convert <input> --output --coreai-models --platform --compression --max-context-length` | `convertWithoutUV`, `convertInputValidation`, `convertExporterFailure`, `convertSuccess` | Missing `uv` produces guidance. Bad directory, existing destination and `--max-context-length 0` are rejected before the exporter runs. Exporter stderr is surfaced. The exact exporter argv is passed. The `.aimodel` is moved into place. The scratch directory is always removed. |
| `benchmark <manifestPath> --artifact` | `benchmarkPreconditions` | Missing `artifactPath`, an `artifactPath` that escapes the manifest directory (`../outside`) and a missing artifact are all rejected before any runtime is prepared |

Not covered (6 units):
- `download` command, plus its `repository` and `--variant-id` parameters: running them requires Hugging Face network access and a model download, which the audit forbids. Only `--help` and the missing-argument usage error are asserted.
- `convert --experimental`: the follow-up `ModelArtifactInspector` step needs a real exported `.aimodel`.
- `benchmark --iterations` and `--warmup-iterations`: these only matter after a real MLX or Core AI runtime prepares a real model.

### 3.3 `archon-example-app` (`Tests/ArchonFullTests/ArchonExampleAppLaunchTests.swift`)

| Contract | Test |
| --- | --- |
| The product is built as a 64-bit Mach-O executable | `builtExecutable` |
| It launches under an isolated HOME, stays alive for 5 s of scene setup, and exits on SIGTERM without `Fatal error` | `launchesAndTerminates` |

Window contents (library, discover, storage, system model, status) are not inspected. That would need UI automation and a macOS 27 host.

## 4. Commands run and evidence (this session)

| Command | Result |
| --- | --- |
| `DEVELOPER_DIR=… swift build --target ArchonFull` | **PASS**: `Build complete!` |
| `DEVELOPER_DIR=… swift build --target ArchonFullTests` (with all new test files) | **PASS**: `Build complete! (20.46 secs)` |
| `DEVELOPER_DIR=… swift build --product archon-model` / `--product archon-example-app` | **PASS** (both linked into `.build/out/Products/Debug`) |
| `DEVELOPER_DIR=… swift test --skip-build --filter ArchonFullTests` | **FAIL (environment)**: SwiftPM requires every test bundle to be built (`ArchonVisionTests.xctest doesn't exist`) |
| `xcrun xctest .build/out/Products/Debug/ArchonFullTests.xctest` | **FAIL (environment)**: exit 83, `Library not loaded: /System/Library/Frameworks/CoreAI.framework … built for macOS 27.0 which is newer than running OS` |
| `swiftpm-testing-helper --test-bundle-path …/ArchonFullTests --testing-library swift-testing` | **FAIL (environment)**: `Library not loaded: @rpath/XCTest.framework … built for macOS 27.0` |
| `.build/out/Products/Debug/archon-model --help` | **FAIL (environment)**: dyld cannot load `CoreAI.framework` (macOS 27 only) |
| Diagnostic: `archon-model` re-linked with `-Xlinker -weak_framework -Xlinker CoreAI` (separate scratch path, no source change) | **FAIL (environment)**: `Symbol not found … AppIntents.EntityQuery.allowedExecutionTargets` in the system AppIntents. The binary also depends on macOS 27 symbols in other system frameworks, so weak-linking CoreAI cannot make it run on macOS 26. |
| iOS 27 Simulator run. Scratch copy of the repo; its `Package.swift` drops `ArchonInference`/`LlamaFramework` (no iOS-simulator slice) and the two macOS-only executables. The committed `Package.swift` is unchanged. Command: `DEVELOPER_DIR=… xcodebuild test -scheme ArchonKit-Package -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:ArchonFullTests -skipMacroValidation -skipPackagePluginValidation` | **PASS**: `✔ Test run with 56 tests in 5 suites passed`, `** TEST SUCCEEDED **`. Suites: "ArchonFull re-export surface", "ArchonFull Search+Sandbox Coverage", ComputerUseCoverageSuite, ConnectCoverageSuite, ContextCoverageSuite |
| `git diff --check` | clean |

Runtime results:

- **56/56 passed** on the iOS 27 Simulator: 14 new re-export tests and 42 existing tests.
- **0 of 35 executed** for the macOS-only tests (33 `archon-model` + 2 `archon-example-app`). These are compiled only under `#if os(macOS)`, and neither the macOS test bundle nor the two binaries can load on macOS 26.

Every CLI assertion was written from the exact strings, exit codes and control flow in `Tools/ArchonModelCLI/main.swift` and the ArchonModels sources it calls (validator, `LocalModelCatalog`, `StaticModelCatalog`, `ModelSearchRequest` limit clamp, `ModelPrepRecipeIndex`). None was confirmed by execution.

To run the suite on a macOS 27 host:

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer
swift build --product archon-model && swift build --product archon-example-app
swift test --filter ArchonFullTests
# optional: ARCHON_EXECUTABLE_DIR=<dir containing the two binaries>
```

If a binary is missing, the executable tests record a failure that names the build command. They never skip.

## 5. Bugs fixed

None. No defect was found in `Sources/ArchonFull`, `Tools/ArchonModelCLI` or `Examples/ArchonExampleApp` during source review. No product source was changed.

## 6. Edge cases covered

The re-export and existing ArchonFull tests ran on the iOS 27 Simulator. The CLI and app edge cases below are written but have not been executed.

Boundaries:
- `--limit 0` is clamped to 1.
- Off-by-one artifact size (7 vs 8 bytes).
- `--max-context-length 0`.
- `contextLength 0`.
- 200 GB and 900 TB models.
- Empty catalogs.

Invalid input:
- Malformed JSON.
- Missing files.
- Unknown subcommand, profile, task, format, runtime, family and variant.
- Non-integer options.
- An `artifactPath` that escapes the manifest directory.

State and lifecycle:
- `package` and `convert` never overwrite existing outputs.
- Failed `package` runs create no output.
- `convert` scratch directories are removed on every path.
- App launch and SIGTERM shutdown.

Concurrency:
- Child-process output is drained on background threads.
- The `ArchonModelsUI` view-model test runs on `@MainActor`.

Integration:
- A manifest drives compatibility analysis.
- Local catalog to `device-fit --variant-id`.
- `package` output re-validates through `ModelManifestValidator`.

## 7. Limitations

1. **Host OS (blocks runtime evidence for the executables).** The VM runs macOS 26.6.2. The package, its frameworks (CoreAI, AppIntents symbols) and the Xcode 27 XCTest/Testing runtime need macOS 27. The macOS test bundle and both executables fail in dyld before any test code runs. The cross-platform tests were run on the iOS 27 Simulator instead. `archon-model` and `archon-example-app` are macOS-only executables and cannot run there.
2. **No downloads.** `archon-model download` is checked only for its help and usage contract.
3. **Hardware/runtime-bound paths.** `benchmark` beyond its preconditions and `convert --experimental` need real Core AI or MLX runtimes and real model artifacts.
4. **UI.** `archon-example-app` gets a launch/terminate contract only. Its SwiftUI content is not driven.
5. **Symbol graph tooling.** Running `swift-symbolgraph-extract` on the already-built module failed with missing Clang modules (`_NumericsShims`, then `yyjson`). The compiler-emitted graph (§8) was used instead. The per-module symbol graphs of the 12 re-exported modules are inventoried and tested by their own product audits, not here.
6. **Out-of-scope warnings seen in builds, not fixed:** deprecated GRDB API, and the unhandled fixture `Tests/ArchonSearchTests/Fixtures/answer-quality.json`.

## 8. Symbol-graph attempt

Command: `DEVELOPER_DIR=… swift build --target ArchonFull --scratch-path <tmp> -Xswiftc -emit-symbol-graph -Xswiftc -emit-symbol-graph-dir -Xswiftc <dir>`. Result: `Build complete! (96.91 secs)`.

| Graph | Symbols |
| --- | --- |
| `ArchonFull.symbols.json`, total | 176,614 |
| owned by module `ArchonFull` (by mangled module prefix) | **0** |
| `ArchonFull@*.symbols.json` extension graphs (Swift, Dispatch, ObjectiveC, AppKit, …) | 3,878; all are extensions declared by re-exported or transitive modules |

The result shows that ArchonFull is a re-export-only surface. Coverage of the re-exported symbols belongs to the product-specific test targets.
