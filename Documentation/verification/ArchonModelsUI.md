# ArchonModelsUI verification

Branch: `devin/verification-archonmodelsui-4b24fe25`, based on `4b24fe25ff85d85d7c2a944bd361dc5407a48301`.
Toolchain: `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer` (Swift 6.4). Host: macOS 26.6.2 (25G83).

## Purpose

`ArchonModelsUI` is the SwiftUI layer over `ArchonModels`: it lists, discovers, downloads,
updates, inspects and deletes **MLX-only** models. It provides a `@MainActor`
`ModelLibraryViewModel` (state machine + error redaction), the screens `ModelLibraryView`,
`ModelBrowserView` (aliases `ModelDiscoveryView`, `ModelDownloadView`), `ModelDetailView`,
`ModelStorageView`, `ModelDeviceSummaryCard`, and stable accessibility identifiers in
`ModelAccessibilityIDs`. All views are `@available(iOS 27, macOS 27, visionOS 27, *)`.

## Inventory method

1. Symbol graph extracted from the built module:
   ```sh
   DEVELOPER_DIR=… xcrun swift-symbolgraph-extract -module-name ArchonModelsUI \
     -target arm64-apple-macosx27.0 -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
     -I .build/out/Products/Debug -F .build/out/Products/Debug \
     -minimum-access-level public -output-dir ~/sg
   ```
   4321 public symbols, of which **54 are declared in `Sources/ArchonModelsUI`** (the rest are
   inherited SwiftUI `View` protocol-extension members such as `.padding`, not product API).
2. Cross-checked with `grep -n "public " Sources/ArchonModelsUI/*.swift` and the three
   pre-existing test files. No public protocols, error types, or stored configuration options
   exist in the target; configuration is through initializer parameters (listed below).
   `ModelBrowserView.statusText(_:attempt:)` and `ModelBrowserRowView` / `ModelLogoView`
   are internal and tested via `@testable import`.

## API coverage matrix

Legend — E: existing test, N: new test (this branch). Suites: `EC` = "ArchonModelsUI Edge Cases",
`HT` = "ModelLibrary SwiftUI Hardening Tests", `MS` = "Models Stack UI Tests",
`VM` = "ModelLibraryViewModel Verification", `RD` = "Redaction Verification",
`PC` = "Presentation Contract Verification", `RC` = "SwiftUI Render Contract Verification".

| # | Public symbol | Coverage (test names) |
|---|---|---|
| 1 | `enum ModelAccessibilityIDs` | E MS "New model accessibility identifiers stay stable"; N PC "Accessibility identifiers embed IDs verbatim and stay unique per surface" |
| 2 | `ModelAccessibilityIDs.browserBenchmark(variantID:)` | E MS, N PC (empty ID boundary, uniqueness) |
| 3 | `ModelAccessibilityIDs.detailBenchmark(variantID:)` | E MS, N PC |
| 4 | `ModelAccessibilityIDs.librarySize(modelID:)` | E MS, N PC |
| 5 | `ModelAccessibilityIDs.storageRow(modelID:)` | E MS, N PC (slash/space IDs verbatim) |
| 6 | `ModelAccessibilityIDs.storageTemp` | E MS, N PC |
| 7 | `ModelAccessibilityIDs.storageStaging` | E MS, N PC |
| 8 | `enum ModelLibraryPresentationState` | E EC "Presentation state equality covers error boundary"; N PC "Presentation state cases are pairwise distinct" |
| 9 | `.idle` | E EC "Initial presentation state is idle with empty collections"; N PC |
| 10 | `.loading` | N PC (equality); transient — set before every async await, not observable after it returns |
| 11 | `.loaded` | E EC "Refresh on an empty library reaches loaded with no models"; N VM refresh/delete/update tests |
| 12 | `.offline` | N VM "Update check maps URLError and network-described failures to offline", "Transport network failure records the attempt and ends offline with a safe message" |
| 13 | `.failed(_:)` | E EC "Download rejects non-MLX variants…"; N VM refresh/delete/update/download failure tests |
| 14 | `final class ModelLibraryViewModel` | all VM tests |
| 15 | `init(library:catalog:downloadManager:device:)` | E EC "Device override is used verbatim"; N VM "Without a device override…", "A plain catalog is wrapped in the MLX-only boundary exactly once", "The supplied download manager instance is retained" |
| 16 | `models` | E EC; N VM "Refresh lists installed MLX models and clears earlier errors", "Refresh excludes non-MLX artifacts from the user-facing list", "Delete removes an installed model…", "Concurrent refreshes…" |
| 17 | `updates` | N VM "Update check maps a newer catalog revision to a candidate keyed by installation", "Update check with an identical revision yields no candidates" |
| 18 | `progress` | E HT "Progress recording clamps to 0...1", MS; N VM "Progress clamps NaN and infinities…", "User cancellation clears progress…" |
| 19 | `attempts` | E MS "Attempt and progress mapping retains the latest snapshot"; N VM "Attempt recording overwrites…", "Transport network failure records the attempt…", cancellation test |
| 20 | `state` | see rows 9–13 |
| 21 | `lastError` | N VM refresh/delete/update/download failure + cancellation tests |
| 22 | `userVisibleError` | N VM "Initial published collections…", refresh/update/download failure tests |
| 23 | `library` | N VM "Initial published collections…" (identity `===`) |
| 24 | `catalog` | N VM "A plain catalog is wrapped in the MLX-only boundary exactly once" |
| 25 | `downloadManager` | N VM "The supplied download manager instance is retained" |
| 26 | `device` | E EC "Device override is used verbatim"; N VM "Without a device override the view model reports the live device snapshot" |
| 27 | `refresh()` | E EC; N VM refresh success / non-MLX filter / failure / concurrency |
| 28 | `checkForUpdates()` | E EC "Check for updates without a catalog is a no-op"; N VM four update tests |
| 29 | `recordProgress(variantID:value:)` | E HT, MS; N VM "Progress clamps NaN and infinities fail-closed and keys stay independent" |
| 30 | `recordAttempt(variantID:attempt:)` | E MS; N VM "Attempt recording overwrites per variant and empty errors are hidden" |
| 31 | `attemptDisplayError(variantID:)` | E MS "Attempt errors are redacted for display"; N VM (empty error → nil) |
| 32 | `static redactedMessage(for:)` | E HT "Network errors map to an offline-safe message", "Redaction strips paths…"; N RD "Non-network errors use the redacted localized description" |
| 33 | `static redactedText(_:)` | E MS "Raw failure text redaction…"; N RD all five tests (keywords, schemes, paths/quotes, 300-char bound, trimming/fallback) |
| 34 | `download(_:)` | E EC non-MLX rejection; N VM format mismatch, over-budget, no URL, transport failure, cancellation |
| 35 | `delete(modelID:)` | E EC absent model; N VM "Delete removes an installed model…", "Delete failure surfaces failed state and a redacted message" |
| 36 | `struct ModelBrowserView` | N RC "Public screens construct and render their initial state"; internal `statusText` E MS "Status text appends bounded try counts", N PC "Status text uses clamped attempt values…" |
| 37 | `ModelBrowserView.init(title:catalog:library:downloadManager:device:)` | N RC "Public screens…" |
| 38 | `ModelBrowserView.body` | N RC "Public screens…" (hosted in `UIWindow`, laid out at 390×400); row branches N RC "Row view renders every download phase and compatibility outcome" |
| 39 | `typealias ModelDiscoveryView` | N PC "Architecture-doc aliases resolve to ModelBrowserView" |
| 40 | `typealias ModelDownloadView` | N PC same |
| 41 | `struct ModelLibraryView` | N RC "Public screens…" |
| 42 | `ModelLibraryView.init(library:catalog:downloadManager:device:)` | N RC |
| 43 | `ModelLibraryView.body` | N RC |
| 44 | `struct ModelDetailView` | N RC |
| 45 | `ModelDetailView.init(model:device:onSelectVariant:library:downloadManager:)` | N RC (with and without `onSelectVariant`) |
| 46 | `ModelDetailView.model` | N RC (`detail.model == descriptor`) |
| 47 | `ModelDetailView.body` | N RC (MLX + GGUF variants, benchmarks, source URL) |
| 48 | `struct ModelStorageView` | N RC |
| 49 | `ModelStorageView.init(library:)` | N RC |
| 50 | `ModelStorageView.body` | N RC |
| 51 | `struct ModelDeviceSummaryCard` | N RC "Device summary card renders for every platform" |
| 52 | `ModelDeviceSummaryCard.init(device:)` | N RC (every `ArchonPlatform` case) |
| 53 | `ModelDeviceSummaryCard.device` | N RC (`card.device == device`) |
| 54 | `ModelDeviceSummaryCard.body` | N RC (laid out at 390×80 for every platform) |

Internal helpers also covered: `ModelLogoView` (N RC "Logo view renders with provider fallbacks…",
"Bundled provider logos ship in the module resource bundle and decode"), `ModelBrowserRowView`
(N RC, all 11 `DownloadPhase?` values × installed/not × compatible/over-budget).

**Depth caveat (honest):** rows 36–54 (view `init`/`body`) are covered at render-contract depth:
each view is hosted in a real `UIWindow`/`UIHostingController`, laid out, and must stay attached
with the expected size without crashing. Interaction flows behind `body` (search debounce,
pagination, filters, file import/drop, update/redownload, storage cleanup, alerts) are **not**
driven by these tests; they need a hosted XCUITest app, which this package does not have.

## Mocks / test doubles

Only external I/O is replaced: `StaticCatalog` / `ThrowingCatalog` (in-memory
`ModelCatalogProvider`, standing in for the Hugging Face network catalog) and
`ModelDownloadManager(byteStreamProvider:)` transports (throwing `URLError`, or a transport that
streams one 64 KiB chunk then stalls). `ModelLibrary`, `ModelDownloadManager`, `MLXModelCatalog`
and the view model are real; libraries use per-test temp directories on disk.

## Bugs found and fixed (in `Sources/ArchonModelsUI/ModelLibraryViewModel.swift`)

1. **User cancellation surfaced as a failure.**
   - Reproducing test: VM "User cancellation clears progress and attempts and is not reported as a failure".
   - Expected: after `downloadManager.cancel(variantID:)`, progress/attempts are cleared and no error is shown.
   - Actual (base commit): `ModelDownloadManager` ends the stream with
     `finish(throwing: ArchonModelsError.cancelled)`; the view model only special-cased
     `CancellationError`, so it set `lastError`/`userVisibleError = "The model download was cancelled."`
     and `state = .failed(…)`, and kept the stale attempt. (Observed: 3 issues at lines 407/408/410.)
   - Fix: treat `ArchonModelsError.cancelled` like `CancellationError`, and also drop the attempt
     snapshot. This matches `ModelBrowserView`, which already maps `.cancelled` to a cancelled state.
2. **NaN progress was stored as NaN.**
   - Reproducing test: VM "Progress clamps NaN and infinities fail-closed and keys stay independent".
   - Expected: `recordProgress(value: .nan)` stores a value in `0...1`.
   - Actual (base commit): `min(max(.nan, 0), 1)` returned `nan` (observed `progress["a"] → nan`),
     which would feed `ProgressView` an invalid value.
   - Fix: `value.isNaN ? 0 : min(max(value, 0), 1)`.

Both tests were run against the base implementation (source change stashed) and failed, then
passed with the fix.

## Commands and evidence (all run in this session)

| Command | Result |
|---|---|
| `DEVELOPER_DIR=… swift build --target ArchonModelsUI` | `Build complete!` exit 0 |
| `DEVELOPER_DIR=… swift build --target ArchonModelsUITests` | `Build complete!` exit 0 |
| `DEVELOPER_DIR=… swift build --build-tests` | `Build complete! (69.96 secs)` exit 0 |
| `DEVELOPER_DIR=… xcrun xctest .build/out/Products/Debug/ArchonModelsUITests.xctest` | **cannot load**: `Symbol not found: _$s10AppIntents11EntityQueryP23allowedExecutionTargets…` (built for macOS 27.0, host is 26.6.2) — environment limitation |
| iOS 27 simulator, baseline (base commit tests only) | `Test run with 15 tests in 3 suites passed` |
| iOS 27 simulator, final (see below) | `Test run with 51 tests in 7 suites passed after 1.241 seconds.` `** TEST SUCCEEDED **` |
| iOS 27 simulator, `-only-testing:ArchonModelsUITests/ModelLibraryViewModelVerificationTests` with the source fix stashed | `Test run with 21 tests in 1 suite failed … with 4 issues` (the two bug tests above) |

Simulator command (external scratch package, repo `Package.swift` untouched): `~/archon-sim-scratch`
symlinks `Sources Tests Tools Examples Benchmarks` to the repo, copies `Package.resolved`, and drops
`LlamaFramework`, `ArchonInference`(+tests), `ArchonModelCLI`, `ArchonExampleApp` (the Llama
XCFramework has no simulator slice). Then:

```sh
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer xcodebuild test -skipMacroValidation \
  -scheme ArchonKit-Package \
  -destination 'platform=iOS Simulator,id=E0224A22-F874-4B8C-83FB-EB084492C493' \
  -only-testing:ArchonModelsUITests -derivedDataPath ~/archon-sim-dd
```

(iPhone 17, iOS 27.0 runtime.)

## Edge cases proven

- Progress: NaN → 0, ±∞ → 1/0, exact 0 and 1 preserved, per-variant keys independent; real
  transfer publishes exactly 0.5 after one of two 64 KiB chunks.
- Redaction: all 9 credential keywords case-insensitively (`token`, `SECRET`, `Password`,
  `credential`, `authorization`, `api_key`, `api-key`, `API KEY`, `cookie`); arbitrary URL schemes
  (`HTTP`, `s3`, `file`, `git+ssh`); quote-terminated paths; output capped at 300 characters;
  whitespace-only input falls back to "The model library operation failed."
- `redactedMessage`: `URLError` and any description containing "network" (any case) → offline copy.
- Update check: newer revision → candidate keyed by installation ID; same revision → none;
  URLError / "Network…" error → `.offline`; other error → `.failed(raw)` with redacted visible copy.
- Downloads: non-MLX runtime and MLX-runtime-with-non-MLX-format rejected before the manager;
  over-budget variants rejected before transfer (transport asserts it is never called); missing
  URL fails; transport `URLError` → `.offline` with attempt recorded; user cancel clears state.
- Library: non-MLX installs hidden from the list; unwritable root (file instead of directory)
  makes refresh/delete `.failed` with no path in `userVisibleError`; 8 concurrent refreshes
  converge to `.loaded` with one model.
- Catalog wrapping: plain provider wrapped as `mlx-only.<id>`; already-MLX catalog not double-wrapped.
- Status text: `attempt: 0, maxAttempts: 0` clamps to "try 1/1"; nil attempt returns base unchanged.
- Accessibility IDs: empty/slash/space IDs embedded verbatim; all six surfaces distinct and `archon.models.`-prefixed.
- Resources: the four bundled PNG logos exist in `Bundle.module` and decode via `UIImage`.

## Unavoidable limitations

- **macOS execution:** the macOS test bundle cannot be loaded on this macOS 26 host (AppIntents
  macOS 27 symbols). All execution evidence is from the iOS 27 simulator; macOS-only branches
  (`#if os(macOS)` `.searchable` search field and primary-action filter toolbar in `ModelBrowserView`)
  are compiled but not executed; the iOS `bottomSearchBar` path is what ran.
- **visionOS:** not built or run (no runtime used in this session).
- **Device/hardware:** `ModelDeviceSummaryCard` and `ArchonDeviceCapabilities.current` are
  hardware-bound; tests pass synthetic capabilities for every platform and compare the live
  snapshot field-by-field, but the card's accessibility label text is private and not asserted.
- **Rendering:** `ImageRenderer` crashes (`no current update to enqueue action to`) when flattening
  UIKit-backed `NavigationStack`, so views are hosted in a `UIWindow` instead. That proves layout
  without crashing, not pixel output. SwiftUI logs `CUICatalog … unable to find a bundle` because
  the resources are loose PNGs (no asset catalog); the `UIImage` loading test passes.
- **Interaction flows** behind view `body` (see depth caveat) require a hosted UI-test app.
- **Network:** no real Hugging Face traffic; catalog and transport are in-memory doubles.
- `ModelLibraryPresentationState.loading` is only set between `await` points and is not observed.
