# ArchonModels verification report

Branch `devin/verification-archonmodels-4b24fe25`, based on `4b24fe25ff85d85d7c2a944bd361dc5407a48301`.
Scope: target `ArchonModels` only (`Sources/ArchonModels`, `Tests/ArchonModelsTests`).
All evidence below was generated in this verification session.

## Purpose of the product

`ArchonModels` is the model-management layer of ArchonKit: catalog search (Hugging Face, Core AI model zoo,
remote JSON, static/registry, direct URL, local, and the MLX/Official/Composite wrappers), device compatibility
and memory-fit analysis, manifests and their validation, artifact inspection, the on-disk `ModelLibrary`,
foreground and background downloads with integrity/licence policy, runtime load lifecycle (`ModelLoadManager`),
preparation recipes, and App Intents for Siri/Shortcuts.

## Status

**Partial.** Every one of the 632 public declarations is named by a test (three protocols only through test doubles), and no public
function is left unexecuted, but this is not a proof of exhaustive behavioral coverage:

- The API-to-test mapping is partly mechanical (see "How the matrix was built"); a name reference is weaker than
  a reviewed per-API assertion. The tests added in this session were written to assert concrete values; the
  pre-existing tests were sampled, not individually re-audited.
- Tests could only be executed on the iOS 27 simulator, not on macOS 27 or visionOS 27.
- Real background `URLSession` transfers, real network catalogs and a working Keychain were not exercised.
- Line coverage is 56.67%–100% per file (table below), so private branches remain unexecuted.

## Environment and commands

| Item | Value |
|---|---|
| Host | macOS 26.6.2 (25G83), Xcode 27.0 (27A266a), Swift 6.4 |
| Test runtime | iOS 27.0 simulator, iPhone 17 |

Required builds (both ran after the final source and test edits):

```
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonModels       # Build complete!
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonModelsTests  # Build complete!
```

Direct bundle execution on the host is not possible:

```
DEVELOPER_DIR=... swift build --build-tests                                   # Build complete!
xcrun xctest .build/out/Products/Debug/ArchonModelsTests.xctest
  The bundle "ArchonModelsTests" couldn't be loaded.
  Symbol not found: _$s10AppIntents11EntityQueryP23allowedExecutionTargetsAA06IntentfG0VvgZTq
  (built for macOS 27.0 which is newer than running OS)
```

The whole `ArchonModelsTests` target was therefore run on the iOS 27 simulator. Because the root package cannot be
tested per-target with `xcodebuild` without building every product, a throwaway package outside the repository
(not committed) symlinked `Sources/ArchonCore`, `Sources/ArchonModels` and `Tests/ArchonModelsTests` unchanged:

```
xcodebuild test -skipMacroValidation -scheme ArchonModelsScratch \
  -destination 'platform=iOS Simulator,id=<iPhone 17, iOS 27.0>' -derivedDataPath ./DD -enableCodeCoverage YES
```

## Results

| Run | Result |
|---|---|
| Baseline at `4b24fe25` | 125 tests in 7 suites passed |
| Final | **195 tests in 11 suites passed, 1 known issue** (`** TEST SUCCEEDED **`) |

70 tests were added (195 − 125). The known issue is the Keychain limitation described below.

Coverage of `Sources/ArchonModels` from the final run (`llvm-cov report` on the simulator test binary):

| File | Regions | Functions | Lines |
|---|---|---|---|
| CoreAIModelZooCatalog.swift | 79.73% | 71.05% | 92.41% |
| HuggingFaceCatalog.swift | 80.00% | 88.28% | 92.94% |
| Integrations/AppIntents/ModelLibraryAppIntents.swift | 100.00% | 100.00% | 100.00% |
| ModelArtifactInspector.swift | 86.07% | 93.18% | 91.79% |
| ModelBackgroundTransfer.swift | 70.20% | 79.82% | 71.21% |
| ModelLibrary.swift | 76.20% | 83.26% | 87.38% |
| ModelPrepRecipes.swift | 93.02% | 94.44% | 96.62% |
| ModelTypes.swift | 87.53% | 91.81% | 93.85% |
| RemoteModelCatalog.swift | 56.67% | 75.00% | 77.61% |

Baseline line coverage for comparison: AppIntents 38.60%, ModelBackgroundTransfer 54.15%, ModelLibrary 66.63%,
ModelTypes 67.83%, RemoteModelCatalog 53.33%.

## Bugs fixed

All are in `Sources/ArchonModels`; each was reproduced by a failing test before the fix.

| # | Defect | Reproducing test | Expected | Actual before fix | Fix |
|---|---|---|---|---|---|
| 1 | `MLXModelCatalog.searchPage` skips results | "MLX catalog pagination returns every MLX entry exactly once when provider pages mix runtimes" | paging yields `org/a, org/c, org/d, org/e` | entries beyond the caller limit were truncated yet the continuation advanced past them | request only `limit - models.count` from the wrapped provider (`ModelTypes.swift`) |
| 2 | `OfficialModelCatalog.searchPage` skips results | "Official catalog pagination returns every official entry exactly once past community entries" | `apple/a, apple/c, apple/d, apple/e` | same loss as #1 | same remaining-limit request |
| 3 | `CompositeModelCatalog.searchPage` skips results | "Composite catalog pagination returns every entry exactly once across providers", "Composite catalog keeps the tail of the last provider when earlier providers partially fill a page" | every provider entry exactly once | each provider was asked for a full page, the surplus was cut and its offset still advanced | request only the remaining count per provider |
| 4 | Negative continuation offsets crash the process | "MLX catalog rejects non-MLX runtime/format filters and malformed continuation tokens", "Official catalog rejects non-MLX filters and malformed or negative continuation tokens", "Composite catalog deduplicates, supports plain providers, and validates tokens", "Static catalog offsets beyond the end and directly mutated negative offsets are safe" | `ArchonModelsError.invalidResponse` / empty page | `Fatal error: Can't drop a negative number of elements from a collection`; composite accepted the token | decoders reject negative offsets; `StaticModelCatalog` clamps the offset |
| 5 | `ModelDownloadPolicy.backoffDelay` with `initialBackoff == 0` | "Download policy constants, defaults and backoff boundaries" | 0 for every retry index | `maximumBackoff` (30 s) for retry indexes ≥ ~1025, because `0 * inf` is NaN | return 0 when `initialBackoff` is 0 (`ModelLibrary.swift`) |
| 6 | `ModelBackgroundTransferCoordinator.bindDestinationRoot` not idempotent | "Destination root binding is idempotent, immutable, and file-only" | binding the same root twice succeeds | second call threw `invalidRequest("destination root cannot change after binding")` when the first call created the directory (URL gained a trailing slash) | create the directory first and compare paths (`ModelBackgroundTransfer.swift`) |

(Six rows: #4 covers the three decoders and the static catalog as one defect class.)

## Observation not fixed

`HuggingFaceCatalog.searchPage` over-fetches up to 3× the limit when filtering locally and stops at `limit`, while
its continuation is the Hub's `Link` cursor for the next server page. Matches after the limit on the current server
page are therefore never returned. Found by source inspection only; not reproduced with a test and not fixed,
because a correct fix needs a new continuation-token format rather than a minimal change.

## Platform limitations

- **macOS 27 / visionOS 27**: not executed (host is macOS 26.6.2; no visionOS run attempted). Compile-only evidence on macOS.
- **Keychain** (`KeychainModelTokenStore`, resume-data encryption in `FileModelBackgroundDownloadStore`): the unhosted
  simulator bundle has no Keychain access. "Keychain token store round-trips or fails closed with invalidResponse"
  asserts the full round trip when the Keychain works and otherwise asserts the fail-closed contract; which branch
  ran was not recorded. "In-memory and file stores replace, remove, and list records" proves resume data and
  credential headers never reach disk in clear text, and records the dropped resume data as the one known issue.
  A successful Keychain round trip is unverified.
- **Background `URLSession`** (`ModelBackgroundTransferCoordinator`): no real transfer was started. Validation,
  root binding, record/state errors, reconnect with no tasks, and the pre-existing observer/cancellation tests ran;
  `pause` of a live task, real progress events and relaunch hand-off are unverified.
- **Network**: `HuggingFaceCatalog`, `RemoteModelCatalog`, `CoreAIModelZooCatalog` and downloads run against
  in-test `ModelHTTPClient` / byte-stream doubles (external I/O only). No live endpoint was contacted.
- **App Intents**: `perform()` and entity queries were called directly; Siri/Shortcuts donation and UI are untested.
- **Runtime adapters**: `ModelRuntimeAdapter` is the external inference boundary and is replaced by a recording
  double; no real model was loaded.
- `ModelLibrary.makeDefault()` is checked for its path only; the user's real library directory is not touched.

## Tests added in this session


`Tests/ArchonModelsTests/VerificationCatalogTests.swift` (14 tests)

- MLX catalog pagination returns every MLX entry exactly once when provider pages mix runtimes
- MLX catalog rejects non-MLX runtime/format filters and malformed continuation tokens
- MLX catalog over a non-paginated provider filters variants and honors includeVariants
- Official catalog pagination returns every official entry exactly once past community entries
- Official catalog rejects non-MLX filters and malformed or negative continuation tokens
- Official policy normalizes organizations and decides per source
- Composite catalog pagination returns every entry exactly once across providers
- Composite catalog keeps the tail of the last provider when earlier providers partially fill a page
- Composite catalog deduplicates, supports plain providers, and validates tokens
- Static catalog filters by query, task, runtime, format and compatibility
- Static catalog offsets beyond the end and directly mutated negative offsets are safe
- Curated Apple and Archon registry catalogs expose stable identifiers and static entries
- Direct URL catalog carries every supplied field onto its single variant
- Local catalog ignores missing locations, plain files and undecodable manifests

`Tests/ArchonModelsTests/VerificationModelTypesTests.swift` (18 tests)

- Enum raw values and case lists are the persisted wire contract
- Compatibility status and fit display names are exact and unique
- canLoad and canDownload gate on status for every case
- License metadata aliases mirror stored fields and policy normalizes its sets
- Capability requirements default to no optional features and round-trip
- Resource defaults generate unique identifiers and preserve fields
- Variant decoding applies documented defaults for absent keys and rejects missing required keys
- Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults
- Download attempt clamps counters, drops negative byte counts and bounds the error text
- Family benchmark validity boundaries
- Storage accounting clamps negatives, sorts entries and saturates on overflow
- Search request clamps offset and limit and defaults
- Analyzer reports each rejection status in documented precedence order
- Fit rating tracks the ratio of predicted peak memory to the device budget
- Peak memory estimate components for declared, parameter-derived and artifact-derived bases
- Recommended variant and quantization alternatives filter by task and loadability
- Measured benchmark lookup prefers explicit valid records and normalizes the family
- Every ArchonModelsError case has its exact localized description

`Tests/ArchonModelsTests/VerificationLifecycleTests.swift` (20 tests)

- Download policy constants, defaults and backoff boundaries
- Download state exposes attempt info only for downloading, paused and failed
- Download request stores every field and defaults optionals to nil
- Managed state and memory pressure raw values
- Default runtime adapter fails closed and leaves the model non-resident
- Prewarm, markIdle and reload walk the resident state machine
- Runtime load failure is surfaced, recorded as failed, and retryable
- switchTo restores the previous resident model when the replacement fails
- Background transition unloads only idle models unless unloadAll is requested
- Memory pressure: normal keeps, warning drops idle, critical drops all
- Thermal state: only serious and critical unload resident models
- unloadIdleModels honors the age cutoff and never touches active models
- cancelLoad for an unknown model is a harmless no-op
- Installed model resolves artifact and resource URLs and rejects path escapes
- Manifest schema and experimental copies change only the targeted field
- Manifest validator reports each invalid scalar field
- Library storage accounting, temporary cleanup and MLX-only views
- Deleting or replacing an installed model unloads it from the load manager first
- Default library root is the ArchonKit/Models application-support directory
- Intent registry instances are isolated from the shared registry

`Tests/ArchonModelsTests/VerificationTransferTests.swift` (14 tests)

- Background transfer value types store fields, clamp bookkeeping and round-trip
- Background transfer states, events and errors expose exact payloads
- Coordinator validation reports the exact reason for each rejected request
- Destination root binding is idempotent, immutable, and file-only
- Coordinator state errors: missing records, active records, and identifier mismatch
- In-memory and file stores replace, remove, and list records
- Keychain token store round-trips or fails closed with invalidResponse
- Hugging Face catalog configuration normalizes the organization filter
- Download manager rejects operations on variants it has never seen
- Manifest withArtifactPath replaces only the artifact path
- Prep recipe index publishes exactly the tuned families
- Prep recipe validation errors name each structural defect
- Remaining stored configuration and reserved enum cases keep their contract
- Hugging Face catalog keeps the injected HTTP client

`Tests/ArchonModelsTests/ModelLibraryAppIntentsTests.swift` (4 tests added; suite made `.serialized` because it mutates the shared registry)

- Every intent and the entity query fail closed when no library is registered
- List, storage and delete-by-ID intents expose only MLX models
- Installed model entity stores its fields and applies defaults
- Intent and entity metadata shown in Shortcuts is stable

Edge cases these prove, by category:

- **Boundary**: offsets past the end and negative; limit clamping; backoff at index 0, negative and `Int.max`;
  attempt/byte clamping; storage overflow saturation; fit-rating bands; benchmark validity bounds.
- **Invalid input**: malformed, foreign, out-of-range and negative continuation tokens; non-HTTPS and non-file
  transfer requests; destinations escaping the bound root; empty identifiers; manifests with each invalid field;
  resource paths escaping the artifact; corrupt store file; unknown variants in the download manager.
- **State/lifecycle**: load → idle → reload → unload; failed load then retry; `switchTo` rollback; background,
  memory-pressure and thermal transitions; delete/replace unloading first; temporary-storage cleanup; registry
  register/replace/unregister.
- **Concurrency/cancellation**: covered by pre-existing tests (load cancellation, concurrent loads, background
  observer cancellation); this session added only the unknown-model `cancelLoad`/`cancel`/`pause` no-ops.
- **Cross-product**: `ArchonCore` device capabilities, thermal state, OS version and runtime enums drive the
  compatibility and load-manager tests.

## API inventory

Source: `xcrun swift-symbolgraph-extract -module-name ArchonModels -minimum-access-level public` on the final
sources: 951 symbols, of which **632 are declared in `Sources/ArchonModels`** (the rest are synthesized or
inherited conformance members with no source location, e.g. `==`, `hash(into:)`, `encode(to:)`, and are not listed).

| Kind | Count |
|---|---|
| property | 247 |
| method | 113 |
| enum.case | 97 |
| init | 64 |
| struct | 48 |
| type.property | 20 |
| enum | 17 |
| type.method | 12 |
| class | 7 |
| protocol | 6 |
| typealias | 1 |

### How the matrix was built

For each declaration a script (1) looked up its `llvm-cov` execution count in the final run where the declaration
has a body, and (2) searched every `@Test` body for a reference to the declaration's name (`.name` for members,
`Type(` for initializers, the type name for types). "Tests" lists up to two matching test names, preferring tests
that also mention the owning type; "refs" is the number of matching tests; "exec" is the execution count (blank for
stored properties, cases and types). Result: 629 of 632 declarations are referenced inside a test body, the other three (the protocols
`ModelRuntimeAdapter`, `ModelCatalogProvider`, `PaginatedModelCatalogProvider`) are implemented by the test doubles those
tests drive, and no
declaration with a body has an execution count of 0. Short member names such as `id` can match unrelated tests, so
treat a row as "named and exercised", not as a reviewed proof.

### Coverage matrix


#### CoreAIModelZooCatalog.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| struct | `CoreAIModelZooCatalog` |  | 9 | Decodes only verified recipes with a published bundle; Invalid index document fails closed |
| property | `CoreAIModelZooCatalog.id` | 6 | 64 | Decodes only verified recipes with a published bundle; Pagination honors offset and limit with hasMore |
| type.property | `CoreAIModelZooCatalog.defaultIndexEndpoint` |  | 1 | Hugging Face catalog configuration normalizes the organization filter |
| init | `CoreAIModelZooCatalog.init(models:)` | 4 | 6 | Query filters by family and repository; Runtime and format filters apply to variants only |
| init | `CoreAIModelZooCatalog.init(indexEndpoint:session:)` | 2 | 6 | Query filters by family and repository; Runtime and format filters apply to variants only |
| method | `CoreAIModelZooCatalog.search(_:)` | 9 | 27 | Query filters by family and repository; Runtime and format filters apply to variants only |
| method | `CoreAIModelZooCatalog.searchPage(_:)` | 11 | 13 | Pagination honors offset and limit with hasMore |
| type.method | `CoreAIModelZooCatalog.descriptors(from:)` | 8 | 6 | Decodes only verified recipes with a published bundle; Invalid index document fails closed |

#### HuggingFaceCatalog.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| protocol | `ModelTokenStore` |  | 1 | Keychain token store round-trips or fails closed with invalidResponse |
| method | `ModelTokenStore.token(for:)` |  | 1 | Keychain token store round-trips or fails closed with invalidResponse |
| method | `ModelTokenStore.setToken(_:for:)` |  | 1 | Keychain token store round-trips or fails closed with invalidResponse |
| protocol | `ModelHTTPClient` |  | 1 | Hugging Face catalog keeps the injected HTTP client |
| method | `ModelHTTPClient.data(for:)` |  | 1 | Manifests without a family decode with nil |
| struct | `KeychainModelTokenStore` |  | 2 | Keychain token store round-trips or fails closed with invalidResponse; Hugging Face catalog configuration normalizes the organization filter |
| property | `KeychainModelTokenStore.accessGroup` |  | 1 | Keychain token store round-trips or fails closed with invalidResponse |
| init | `KeychainModelTokenStore.init(accessGroup:)` | 4 | 1 | Keychain token store round-trips or fails closed with invalidResponse |
| method | `KeychainModelTokenStore.token(for:)` | 2 | 1 | Keychain token store round-trips or fails closed with invalidResponse |
| method | `KeychainModelTokenStore.setToken(_:for:)` | 2 | 1 | Keychain token store round-trips or fails closed with invalidResponse |
| struct | `HuggingFaceCatalog` |  | 11 | Hugging Face metadata maps licenses and artifact formats without live networking; Official Hugging Face discovery scopes requests to first-party namespaces |
| property | `HuggingFaceCatalog.id` | 52 | 64 | Official Hugging Face discovery scopes requests to first-party namespaces; Official Hugging Face discovery probes namespaces concurrently |
| property | `HuggingFaceCatalog.baseURL` |  | 1 | Hugging Face catalog configuration normalizes the organization filter |
| property | `HuggingFaceCatalog.session` |  | 1 | Hugging Face catalog keeps the injected HTTP client |
| property | `HuggingFaceCatalog.tokenStore` |  | 1 | Hugging Face catalog configuration normalizes the organization filter |
| property | `HuggingFaceCatalog.organization` |  | 1 | Hugging Face catalog configuration normalizes the organization filter |
| init | `HuggingFaceCatalog.init(baseURL:session:tokenStore:organization:)` | 52 | 11 | Hugging Face metadata maps licenses and artifact formats without live networking; Official Hugging Face discovery scopes requests to first-party namespaces |
| method | `HuggingFaceCatalog.search(_:)` | 7 | 27 | Hugging Face metadata maps licenses and artifact formats without live networking; Official Hugging Face discovery scopes requests to first-party namespaces |
| method | `HuggingFaceCatalog.searchPage(_:)` | 47 | 13 | Hugging Face pages follow the provider cursor instead of restarting discovery |
| method | `HuggingFaceCatalog.inspect(repositoryID:revision:)` | 6 | 7 | Hugging Face inspection rejects unsafe repository paths before requesting them; Hugging Face catalog carries family and never invents scores |

#### Integrations/AppIntents/ModelLibraryAppIntents.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| struct | `InstalledModelEntity` |  | 4 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| type.property | `InstalledModelEntity.typeDisplayRepresentation` |  | 1 | Intent and entity metadata shown in Shortcuts is stable |
| type.property | `InstalledModelEntity.defaultQuery` |  | 1 | Intent and entity metadata shown in Shortcuts is stable |
| property | `InstalledModelEntity.id` |  | 64 | List, storage and delete-by-ID intents expose only MLX models; Installed model entity stores its fields and applies defaults |
| property | `InstalledModelEntity.displayName` |  | 3 | Installed model entity stores its fields and applies defaults |
| property | `InstalledModelEntity.runtime` |  | 17 | Installed model entity stores its fields and applies defaults |
| property | `InstalledModelEntity.format` |  | 20 | Installed model entity stores its fields and applies defaults |
| init | `InstalledModelEntity.init(id:displayName:runtime:format:)` | 11 | 4 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| property | `InstalledModelEntity.displayRepresentation` | 3 | 1 | Intent and entity metadata shown in Shortcuts is stable |
| struct | `InstalledModelEntityQuery` |  | 3 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| init | `InstalledModelEntityQuery.init()` | 4 | 2 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| method | `InstalledModelEntityQuery.entities(for:)` | 2 | 2 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| method | `InstalledModelEntityQuery.suggestedEntities()` | 2 | 2 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| struct | `ListInstalledModelsIntent` |  | 3 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| type.property | `ListInstalledModelsIntent.title` |  | 1 | Intent and entity metadata shown in Shortcuts is stable |
| type.property | `ListInstalledModelsIntent.description` |  | 1 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| init | `ListInstalledModelsIntent.init()` | 4 | 2 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| method | `ListInstalledModelsIntent.perform()` | 3 | 3 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| struct | `DeleteInstalledModelEntityIntent` |  | 5 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| type.property | `DeleteInstalledModelEntityIntent.title` |  | 1 | Intent and entity metadata shown in Shortcuts is stable |
| type.property | `DeleteInstalledModelEntityIntent.description` |  | 1 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `DeleteInstalledModelEntityIntent.model` |  | 1 | Installed model entity stores its fields and applies defaults |
| init | `DeleteInstalledModelEntityIntent.init()` | 2 | 4 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| init | `DeleteInstalledModelEntityIntent.init(model:)` | 4 | 4 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| method | `DeleteInstalledModelEntityIntent.perform()` | 4 | 3 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| struct | `ModelLibraryStorageIntent` |  | 3 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| type.property | `ModelLibraryStorageIntent.title` |  | 1 | Intent and entity metadata shown in Shortcuts is stable |
| type.property | `ModelLibraryStorageIntent.description` |  | 1 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| init | `ModelLibraryStorageIntent.init()` | 4 | 2 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| method | `ModelLibraryStorageIntent.perform()` | 3 | 3 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| struct | `ArchonModelAppShortcuts` |  | 1 | Model library actions are published as discoverable App Shortcuts |
| type.property | `ArchonModelAppShortcuts.appShortcuts` | 1 | 1 | Model library actions are published as discoverable App Shortcuts |
| struct | `DeleteInstalledModelIntent` |  | 4 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| type.property | `DeleteInstalledModelIntent.title` |  | 1 | Intent and entity metadata shown in Shortcuts is stable |
| type.property | `DeleteInstalledModelIntent.description` |  | 1 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `DeleteInstalledModelIntent.modelID` |  | 14 | Installed model entity stores its fields and applies defaults |
| init | `DeleteInstalledModelIntent.init()` | 2 | 3 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| init | `DeleteInstalledModelIntent.init(modelID:)` | 6 | 3 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |
| method | `DeleteInstalledModelIntent.perform()` | 6 | 3 | Every intent and the entity query fail closed when no library is registered; List, storage and delete-by-ID intents expose only MLX models |

#### ModelArtifactInspector.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| struct | `ModelArtifactInspection` |  | 2 | Artifact inspection runnable flags and manifest synthesis; Remaining stored configuration and reserved enum cases keep their contract |
| property | `ModelArtifactInspection.format` |  | 20 | Artifact inspection runnable flags and manifest synthesis |
| property | `ModelArtifactInspection.runtime` |  | 17 | Hugging Face metadata maps licenses and artifact formats without live networking; MLX catalog boundary hides non-MLX model variants |
| property | `ModelArtifactInspection.modelName` |  | 3 | Installed model App Entity resolves through the registered library; List, storage and delete-by-ID intents expose only MLX models |
| property | `ModelArtifactInspection.modelArchitecture` |  | 2 | Artifact inspector detects MLX resources while preserving model architecture separately; Generic Transformers directories remain conversion-required |
| property | `ModelArtifactInspection.supportedDeviceArchitectures` |  | 3 | Artifact inspector detects a runnable Core AI file and imports it without a manifest; Artifact inspector detects MLX resources while preserving model architecture separately |
| property | `ModelArtifactInspection.modelSizeBytes` |  | 1 | Remaining stored configuration and reserved enum cases keep their contract |
| property | `ModelArtifactInspection.checksum` |  | 1 | Artifact inspector detects a runnable Core AI file and imports it without a manifest |
| property | `ModelArtifactInspection.modelResources` |  | 3 | Artifact inspector detects MLX resources while preserving model architecture separately; MLX directory variants download every declared resource and install atomically |
| property | `ModelArtifactInspection.tokenizerResources` |  | 3 | Artifact inspector detects MLX resources while preserving model architecture separately; Directory model packages validate and preserve declared resource files |
| property | `ModelArtifactInspection.manifest` |  | 8 | Artifact inspector detects a runnable Core AI file and imports it without a manifest; Embedded experimental manifests stay blocked after library import |
| init | `ModelArtifactInspection.init(format:runtime:modelName:modelArchitecture:supportedDeviceArchitectures:modelSizeBytes:checksum:modelResources:tokenizerResources:manifest:)` | 25 | 2 | Artifact inspection runnable flags and manifest synthesis; Remaining stored configuration and reserved enum cases keep their contract |
| property | `ModelArtifactInspection.requiresConversion` | 9 | 4 | Artifact inspection runnable flags and manifest synthesis |
| property | `ModelArtifactInspection.isRunnable` | 6 | 3 | Artifact inspection runnable flags and manifest synthesis |
| method | `ModelArtifactInspection.makeManifest(modelID:sourceRepository:sourceRevision:license:logoURL:isExperimental:)` | 15 | 1 | Artifact inspection runnable flags and manifest synthesis |
| enum | `ModelArtifactInspector` |  | 5 | Artifact inspector rejects missing paths; Artifact inspector detects a runnable Core AI file and imports it without a manifest |
| type.method | `ModelArtifactInspector.inspect(at:)` | 18 | 7 | Artifact inspector rejects missing paths; Artifact inspector detects a runnable Core AI file and imports it without a manifest |

#### ModelBackgroundTransfer.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| struct | `ModelBackgroundDownloadRequest` |  | 13 | In-memory background download store round-trips; File background download store round-trips |
| property | `ModelBackgroundDownloadRequest.identifier` |  | 8 | File background download store round-trips; Background download records survive store recreation |
| property | `ModelBackgroundDownloadRequest.url` |  | 5 | Background transfer value types store fields, clamp bookkeeping and round-trip |
| property | `ModelBackgroundDownloadRequest.destinationURL` |  | 2 | Background transfer value types store fields, clamp bookkeeping and round-trip; Coordinator state errors: missing records, active records, and identifier mismatch |
| property | `ModelBackgroundDownloadRequest.headers` |  | 4 | Background download records survive store recreation; Background stores persist attempt fields with bounds |
| init | `ModelBackgroundDownloadRequest.init(identifier:url:destinationURL:headers:)` | 48 | 13 | In-memory background download store round-trips; File background download store round-trips |
| enum | `ModelBackgroundTransferStatus` |  | 2 | Background transfer value types store fields, clamp bookkeeping and round-trip; Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferStatus.queued` |  | 5 | Background transfer value types store fields, clamp bookkeeping and round-trip; Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferStatus.downloading` |  | 13 | Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferStatus.paused` |  | 8 | Background transfer value types store fields, clamp bookkeeping and round-trip; Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferStatus.ready` |  | 22 | Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferStatus.failed` |  | 13 | Download state equality covers progress boundary; Reconnect marks missing active background tasks resumable |
| enum.case | `ModelBackgroundTransferStatus.cancelled` |  | 12 | Load manager cancellation surfaces cancelled state; Error descriptions are present for key cases |
| struct | `ModelBackgroundDownloadRecord` |  | 10 | In-memory background download store round-trips; File background download store round-trips |
| property | `ModelBackgroundDownloadRecord.request` |  | 5 | File background download store round-trips; Background download records survive store recreation |
| property | `ModelBackgroundDownloadRecord.taskIdentifier` |  | 3 | Reconnect marks missing active background tasks resumable; Background transfer value types store fields, clamp bookkeeping and round-trip |
| property | `ModelBackgroundDownloadRecord.resumeData` |  | 4 | Reconnect marks missing active background tasks resumable; Background stores persist attempt fields with bounds |
| property | `ModelBackgroundDownloadRecord.status` |  | 20 | Cancelling an orphaned background record finishes its observer; Reconnect marks missing active background tasks resumable |
| property | `ModelBackgroundDownloadRecord.bytesDownloaded` |  | 3 | Background download records survive store recreation; Background transfer value types store fields, clamp bookkeeping and round-trip |
| property | `ModelBackgroundDownloadRecord.totalBytes` |  | 5 | Background download records survive store recreation; Background transfer value types store fields, clamp bookkeeping and round-trip |
| property | `ModelBackgroundDownloadRecord.lastError` |  | 6 | Reconnect marks missing active background tasks resumable; Background stores persist attempt fields with bounds |
| property | `ModelBackgroundDownloadRecord.attempt` |  | 8 | Background stores persist attempt fields with bounds; Background transfer value types store fields, clamp bookkeeping and round-trip |
| property | `ModelBackgroundDownloadRecord.resumedFromBytes` |  | 6 | Background stores persist attempt fields with bounds; Background transfer value types store fields, clamp bookkeeping and round-trip |
| property | `ModelBackgroundDownloadRecord.deltaReusedBytes` |  | 6 | Background stores persist attempt fields with bounds; Background transfer value types store fields, clamp bookkeeping and round-trip |
| init | `ModelBackgroundDownloadRecord.init(request:taskIdentifier:resumeData:status:bytesDownloaded:totalBytes:lastError:attempt:resumedFromBytes:deltaReusedBytes:)` | 48 | 10 | In-memory background download store round-trips; File background download store round-trips |
| init | `ModelBackgroundDownloadRecord.init(from:)` | 2 | 10 | In-memory background download store round-trips; File background download store round-trips |
| enum | `ModelBackgroundTransferState` |  | 2 | Cancelling an orphaned background record finishes its observer; Background transfer states, events and errors expose exact payloads |
| enum.case | `ModelBackgroundTransferState.queued` |  | 5 | Background transfer states, events and errors expose exact payloads |
| enum.case | `ModelBackgroundTransferState.downloading(bytesDownloaded:totalBytes:)` |  | 13 | Cancelling an orphaned background record finishes its observer; Background transfer states, events and errors expose exact payloads |
| enum.case | `ModelBackgroundTransferState.paused` |  | 8 | Background transfer states, events and errors expose exact payloads |
| enum.case | `ModelBackgroundTransferState.ready(_:)` |  | 22 | Background transfer states, events and errors expose exact payloads |
| enum.case | `ModelBackgroundTransferState.failed(_:)` |  | 13 | Background transfer states, events and errors expose exact payloads |
| enum.case | `ModelBackgroundTransferState.cancelled` |  | 12 | Cancelling an orphaned background record finishes its observer; Background transfer states, events and errors expose exact payloads |
| struct | `ModelBackgroundTransferEvent` |  | 1 | Background transfer states, events and errors expose exact payloads |
| property | `ModelBackgroundTransferEvent.identifier` |  | 8 | Background transfer states, events and errors expose exact payloads |
| property | `ModelBackgroundTransferEvent.state` |  | 35 | Background transfer states, events and errors expose exact payloads |
| init | `ModelBackgroundTransferEvent.init(identifier:state:)` | 9 | 1 | Background transfer states, events and errors expose exact payloads |
| enum | `ModelBackgroundTransferError` |  | 6 | Background coordinator rejects non-network or non-file requests before starting; Background transfer states, events and errors expose exact payloads |
| enum.case | `ModelBackgroundTransferError.invalidRequest(_:)` |  | 4 | Background transfer states, events and errors expose exact payloads; Coordinator validation reports the exact reason for each rejected request |
| enum.case | `ModelBackgroundTransferError.alreadyActive(_:)` |  | 2 | Background transfer states, events and errors expose exact payloads; Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferError.noRecord(_:)` |  | 2 | Background transfer states, events and errors expose exact payloads; Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferError.notActive(_:)` |  | 2 | Background transfer states, events and errors expose exact payloads; Coordinator state errors: missing records, active records, and identifier mismatch |
| enum.case | `ModelBackgroundTransferError.persistence(_:)` |  | 2 | Background transfer states, events and errors expose exact payloads; In-memory and file stores replace, remove, and list records |
| property | `ModelBackgroundTransferError.errorDescription` | 10 | 5 | Background transfer states, events and errors expose exact payloads |
| protocol | `ModelBackgroundDownloadStore` |  | 1 | In-memory and file stores replace, remove, and list records |
| method | `ModelBackgroundDownloadStore.record(for:)` |  | 35 | In-memory and file stores replace, remove, and list records |
| method | `ModelBackgroundDownloadStore.save(_:)` |  | 9 | In-memory and file stores replace, remove, and list records |
| method | `ModelBackgroundDownloadStore.remove(identifier:)` |  | 3 | In-memory and file stores replace, remove, and list records |
| method | `ModelBackgroundDownloadStore.allRecords()` |  | 3 | In-memory and file stores replace, remove, and list records |
| class | `InMemoryModelBackgroundDownloadStore` |  | 6 | In-memory background download store round-trips; Cancelling a background event consumer detaches only that observer |
| init | `InMemoryModelBackgroundDownloadStore.init()` | 15 | 6 | In-memory background download store round-trips; Cancelling a background event consumer detaches only that observer |
| method | `InMemoryModelBackgroundDownloadStore.record(for:)` | 39 | 35 | In-memory background download store round-trips; Cancelling a background event consumer detaches only that observer |
| method | `InMemoryModelBackgroundDownloadStore.save(_:)` | 20 | 9 | In-memory background download store round-trips; Cancelling a background event consumer detaches only that observer |
| method | `InMemoryModelBackgroundDownloadStore.remove(identifier:)` | 4 | 3 | In-memory background download store round-trips; In-memory and file stores replace, remove, and list records |
| method | `InMemoryModelBackgroundDownloadStore.allRecords()` | 16 | 3 | In-memory background download store round-trips; In-memory and file stores replace, remove, and list records |
| class | `FileModelBackgroundDownloadStore` |  | 5 | File background download store round-trips; Background download records survive store recreation |
| property | `FileModelBackgroundDownloadStore.fileURL` | 9 | 1 | In-memory and file stores replace, remove, and list records |
| init | `FileModelBackgroundDownloadStore.init(fileURL:)` | 9 | 5 | File background download store round-trips; Background download records survive store recreation |
| method | `FileModelBackgroundDownloadStore.record(for:)` | 9 | 35 | File background download store round-trips; Background download records survive store recreation |
| method | `FileModelBackgroundDownloadStore.save(_:)` | 7 | 9 | File background download store round-trips; Background download records survive store recreation |
| method | `FileModelBackgroundDownloadStore.remove(identifier:)` | 3 | 3 | File background download store round-trips; In-memory and file stores replace, remove, and list records |
| method | `FileModelBackgroundDownloadStore.allRecords()` | 6 | 3 | File background download store round-trips; In-memory and file stores replace, remove, and list records |
| class | `ModelBackgroundTransferCoordinator` |  | 8 | Cancelling a background event consumer detaches only that observer; Cancelling an orphaned background record finishes its observer |
| init | `ModelBackgroundTransferCoordinator.init(sessionIdentifier:store:waitsForConnectivity:destinationRootURL:)` | 13 | 8 | Cancelling a background event consumer detaches only that observer; Cancelling an orphaned background record finishes its observer |
| method | `ModelBackgroundTransferCoordinator.bindDestinationRoot(_:)` | 6 | 1 | Destination root binding is idempotent, immutable, and file-only |
| method | `ModelBackgroundTransferCoordinator.start(_:)` | 15 | 4 | Background cancellation wins over a late completion callback; Background coordinator rejects non-network or non-file requests before starting |
| method | `ModelBackgroundTransferCoordinator.resume(identifier:request:)` | 5 | 3 | Model downloads pause and resume from the staged byte range; Coordinator state errors: missing records, active records, and identifier mismatch |
| method | `ModelBackgroundTransferCoordinator.pause(identifier:)` | 1 | 3 | Model downloads pause and resume from the staged byte range; Coordinator state errors: missing records, active records, and identifier mismatch |
| method | `ModelBackgroundTransferCoordinator.cancel(identifier:)` | 5 | 9 | Cancelling a background event consumer detaches only that observer; Cancelling an orphaned background record finishes its observer |
| method | `ModelBackgroundTransferCoordinator.events(for:)` | 5 | 3 | Cancelling a background event consumer detaches only that observer; Cancelling an orphaned background record finishes its observer |
| method | `ModelBackgroundTransferCoordinator.reconnect()` | 7 | 3 | Reconnect marks missing active background tasks resumable |
| method | `ModelBackgroundTransferCoordinator.record(for:)` | 7 | 35 | Cancelling a background event consumer detaches only that observer; Cancelling an orphaned background record finishes its observer |
| method | `ModelBackgroundTransferCoordinator.isActive(identifier:)` | 3 | 3 | Background cancellation wins over a late completion callback |

#### ModelLibrary.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| class | `ModelLibraryIntentRegistry` |  | 5 | Intent registry fails closed when unregistered; Installed model App Entity resolves through the registered library |
| type.property | `ModelLibraryIntentRegistry.shared` |  | 4 | Installed model App Entity resolves through the registered library; Every intent and the entity query fail closed when no library is registered |
| init | `ModelLibraryIntentRegistry.init()` | 3 | 2 | Intent registry fails closed when unregistered; Intent registry instances are isolated from the shared registry |
| method | `ModelLibraryIntentRegistry.register(_:)` | 5 | 4 | Intent registry fails closed when unregistered; Installed model App Entity resolves through the registered library |
| method | `ModelLibraryIntentRegistry.unregister()` | 6 | 5 | Intent registry fails closed when unregistered; Installed model App Entity resolves through the registered library |
| method | `ModelLibraryIntentRegistry.current()` | 23 | 2 | Intent registry fails closed when unregistered; Intent registry instances are isolated from the shared registry |
| struct | `ModelDownloadRequest` |  | 26 | Model downloads fail before transfer when the device budget is exceeded; Download manager enforces an injected license policy before transfer |
| property | `ModelDownloadRequest.variant` |  | 5 | Download request stores every field and defaults optionals to nil |
| property | `ModelDownloadRequest.modelName` |  | 3 | Download request stores every field and defaults optionals to nil |
| property | `ModelDownloadRequest.family` |  | 12 | Download request stores every field and defaults optionals to nil |
| property | `ModelDownloadRequest.license` |  | 3 | Download request stores every field and defaults optionals to nil |
| property | `ModelDownloadRequest.logoURL` |  | 6 | MLX directory variants download every declared resource and install atomically; Download request stores every field and defaults optionals to nil |
| property | `ModelDownloadRequest.sourceRepository` |  | 2 | Download request stores every field and defaults optionals to nil |
| property | `ModelDownloadRequest.sourceRevision` |  | 1 | Download request stores every field and defaults optionals to nil |
| property | `ModelDownloadRequest.replacementInstallationID` |  | 1 | Download request stores every field and defaults optionals to nil |
| init | `ModelDownloadRequest.init(variant:modelName:family:license:logoURL:sourceRepository:sourceRevision:replacementInstallationID:)` | 31 | 26 | Model downloads fail before transfer when the device budget is exceeded; Download manager enforces an injected license policy before transfer |
| struct | `ModelDownloadPolicy` |  | 16 | Download policy clamps invalid bounds; Model downloads pause and resume from the staged byte range |
| type.property | `ModelDownloadPolicy.maximumAllowedAttempts` |  | 2 | Download policy clamps attempts and backoff; Download policy constants, defaults and backoff boundaries |
| type.property | `ModelDownloadPolicy.maximumRetryBackoff` |  | 2 | Download policy clamps attempts and backoff; Download policy constants, defaults and backoff boundaries |
| property | `ModelDownloadPolicy.maxAttempts` |  | 6 | Download policy clamps invalid bounds; Download policy clamps attempts and backoff |
| property | `ModelDownloadPolicy.initialBackoff` |  | 2 | Download policy clamps invalid bounds; Download policy constants, defaults and backoff boundaries |
| property | `ModelDownloadPolicy.maximumBackoff` |  | 2 | Download policy clamps invalid bounds; Download policy constants, defaults and backoff boundaries |
| property | `ModelDownloadPolicy.maximumDownloadBytes` |  | 2 | Download policy clamps invalid bounds; Download policy constants, defaults and backoff boundaries |
| init | `ModelDownloadPolicy.init(maxAttempts:initialBackoff:maximumBackoff:maximumDownloadBytes:)` | 37 | 16 | Download policy clamps invalid bounds; Model downloads pause and resume from the staged byte range |
| method | `ModelDownloadPolicy.backoffDelay(forRetryIndex:)` | 18 | 2 | Download policy clamps attempts and backoff; Download policy constants, defaults and backoff boundaries |
| typealias | `ModelByteStreamProvider` |  | 2 | Model update replaces the selected installation when the catalog variant ID changes; Model downloads enforce an absolute byte cap without Content-Length reliance |
| enum | `ModelDownloadState` |  | 6 | Download state equality covers progress boundary; Model download emits verification and ready states before completing |
| enum.case | `ModelDownloadState.queued` |  | 5 | Download state equality covers progress boundary; Download state exposes attempt info only for downloading, paused and failed |
| enum.case | `ModelDownloadState.resolving` |  | 2 | Download state exposes attempt info only for downloading, paused and failed |
| enum.case | `ModelDownloadState.downloading(progress:bytesDownloaded:totalBytes:attempt:)` |  | 13 | Download state equality covers progress boundary; Download state exposes attempt info only for downloading, paused and failed |
| enum.case | `ModelDownloadState.paused(attempt:)` |  | 8 | Download state equality covers progress boundary; Download state exposes attempt info only for downloading, paused and failed |
| enum.case | `ModelDownloadState.verifying` |  | 2 | Model download emits verification and ready states before completing; Download state exposes attempt info only for downloading, paused and failed |
| enum.case | `ModelDownloadState.installing` |  | 2 | Model download emits verification and ready states before completing; Download state exposes attempt info only for downloading, paused and failed |
| enum.case | `ModelDownloadState.ready(_:)` |  | 22 | Model download emits verification and ready states before completing; MLX directory variants download every declared resource and install atomically |
| enum.case | `ModelDownloadState.updateAvailable(_:)` |  | 1 | Download state exposes attempt info only for downloading, paused and failed |
| enum.case | `ModelDownloadState.failed(_:attempt:)` |  | 13 | Download state equality covers progress boundary; Failed model downloads emit a failed state and preserve the typed error |
| enum.case | `ModelDownloadState.cancelled` |  | 12 | Download state equality covers progress boundary; Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelDownloadState.attempt` | 11 | 8 | Download state exposes attempt info only for downloading, paused and failed |
| struct | `ModelDownloadEvent` |  | 1 | Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelDownloadEvent.variantID` |  | 1 | Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelDownloadEvent.state` |  | 35 | Download state exposes attempt info only for downloading, paused and failed |
| init | `ModelDownloadEvent.init(variantID:state:)` | 117 | 1 | Download state exposes attempt info only for downloading, paused and failed |
| enum | `ManagedModelState` |  | 2 | Managed state and memory pressure raw values; Remaining stored configuration and reserved enum cases keep their contract |
| enum.case | `ManagedModelState.installed` |  | 1 | Remaining stored configuration and reserved enum cases keep their contract |
| enum.case | `ManagedModelState.warming` |  | 1 | Load manager cancellation surfaces cancelled state |
| enum.case | `ManagedModelState.ready` |  | 22 | Load manager loads and fast-paths ready models; Model download emits verification and ready states before completing |
| enum.case | `ManagedModelState.idle` |  | 2 | Prewarm, markIdle and reload walk the resident state machine; unloadIdleModels honors the age cutoff and never touches active models |
| enum.case | `ManagedModelState.unloaded` |  | 10 | Model load manager delegates lifecycle only after compatibility passes; Model load manager switches resident models explicitly |
| enum.case | `ManagedModelState.cancelled` |  | 12 | Load manager cancellation surfaces cancelled state; Error descriptions are present for key cases |
| enum.case | `ManagedModelState.failed` |  | 13 | Download state equality covers progress boundary; Reconnect marks missing active background tasks resumable |
| enum | `ModelMemoryPressure` |  | 1 | Managed state and memory pressure raw values |
| enum.case | `ModelMemoryPressure.normal` |  | 1 | Memory pressure: normal keeps, warning drops idle, critical drops all |
| enum.case | `ModelMemoryPressure.warning` |  | 1 | Memory pressure: normal keeps, warning drops idle, critical drops all |
| enum.case | `ModelMemoryPressure.critical` |  | 6 | Model manager unloads resident models on critical pressure; Runtime load failure is surfaced, recorded as failed, and retryable |
| protocol | `ModelRuntimeAdapter` |  | 0 | (shared test fixture/helper) |
| method | `ModelRuntimeAdapter.load(model:)` |  | 19 | Load manager loads and fast-paths ready models; Load manager rejects incompatible models |
| method | `ModelRuntimeAdapter.unload(model:)` |  | 3 | Model load manager delegates lifecycle only after compatibility passes; Unloading during a load cannot be overwritten by the suspended load |
| struct | `UnavailableModelRuntimeAdapter` |  | 2 | Load manager rejects incompatible models; Default runtime adapter fails closed and leaves the model non-resident |
| init | `UnavailableModelRuntimeAdapter.init()` | 52 | 2 | Load manager rejects incompatible models; Default runtime adapter fails closed and leaves the model non-resident |
| method | `UnavailableModelRuntimeAdapter.load(model:)` | 3 | 19 | Load manager rejects incompatible models; Default runtime adapter fails closed and leaves the model non-resident |
| method | `UnavailableModelRuntimeAdapter.unload(model:)` | 5 | 3 | Model load manager delegates lifecycle only after compatibility passes; Unloading during a load cannot be overwritten by the suspended load |
| class | `ModelLoadManager` |  | 22 | Load manager loads and fast-paths ready models; Load manager rejects incompatible models |
| init | `ModelLoadManager.init(adapter:)` | 75 | 22 | Load manager loads and fast-paths ready models; Load manager rejects incompatible models |
| method | `ModelLoadManager.state(for:)` | 38 | 35 | Load manager loads and fast-paths ready models; Load manager cancellation surfaces cancelled state |
| method | `ModelLoadManager.loadedModelIDs()` | 11 | 8 | Load manager loads and fast-paths ready models; Model load manager switches resident models explicitly |
| method | `ModelLoadManager.loadedModel(id:)` | 6 | 5 | Load manager loads and fast-paths ready models; Load manager memory accounting saturates on overflow |
| method | `ModelLoadManager.loadedModelMemoryBytes()` | 5 | 3 | Load manager memory accounting saturates on overflow; Default runtime adapter fails closed and leaves the model non-resident |
| method | `ModelLoadManager.load(_:on:)` | 34 | 19 | Load manager loads and fast-paths ready models; Load manager rejects incompatible models |
| method | `ModelLoadManager.cancelLoad(modelID:)` | 3 | 3 | Load manager cancellation surfaces cancelled state; Model loading can be cancelled while warming |
| method | `ModelLoadManager.prewarm(_:on:)` | 1 | 1 | Prewarm, markIdle and reload walk the resident state machine |
| method | `ModelLoadManager.switchTo(_:on:)` | 2 | 2 | Model load manager switches resident models explicitly; switchTo restores the previous resident model when the replacement fails |
| method | `ModelLoadManager.markIdle(modelID:)` | 5 | 4 | Prewarm, markIdle and reload walk the resident state machine; Background transition unloads only idle models unless unloadAll is requested |
| method | `ModelLoadManager.handleApplicationDidEnterBackground(unloadAll:)` | 2 | 1 | Background transition unloads only idle models unless unloadAll is requested |
| method | `ModelLoadManager.handleMemoryPressure(_:)` | 4 | 2 | Model manager unloads resident models on critical pressure; Memory pressure: normal keeps, warning drops idle, critical drops all |
| method | `ModelLoadManager.handleThermalState(_:)` | 5 | 1 | Thermal state: only serious and critical unload resident models |
| method | `ModelLoadManager.unloadIdleModels(olderThan:)` | 3 | 1 | unloadIdleModels honors the age cutoff and never touches active models |
| method | `ModelLoadManager.unload(_:)` | 12 | 3 | Model load manager delegates lifecycle only after compatibility passes; Unloading during a load cannot be overwritten by the suspended load |
| class | `ModelLibrary` |  | 46 | Intent registry fails closed when unregistered; Model downloads fail before transfer when the device budget is exceeded |
| property | `ModelLibrary.rootURL` |  | 2 | Library storage accounting, temporary cleanup and MLX-only views; Default library root is the ArchonKit/Models application-support directory |
| property | `ModelLibrary.loadManager` |  | 1 | Library storage accounting, temporary cleanup and MLX-only views |
| init | `ModelLibrary.init(rootURL:loadManager:)` | 50 | 46 | Intent registry fails closed when unregistered; Model downloads fail before transfer when the device budget is exceeded |
| type.method | `ModelLibrary.makeDefault()` | 1 | 1 | Default library root is the ArchonKit/Models application-support directory |
| method | `ModelLibrary.installedModels()` | 67 | 8 | Embedded experimental manifests stay blocked after library import; Directory model packages validate and preserve declared resource files |
| method | `ModelLibrary.installedMLXModels()` | 16 | 2 | Installed model App Entity resolves through the registered library; Library storage accounting, temporary cleanup and MLX-only views |
| method | `ModelLibrary.contains(modelID:)` | 15 | 31 | Artifact inspector detects a runnable Core AI file and imports it without a manifest; Artifact inspector detects MLX resources while preserving model architecture separately |
| method | `ModelLibrary.installedModel(id:)` | 15 | 3 | Model library atomically replaces an installed model and preserves it on failed updates; Model update replaces the selected installation when the catalog variant ID changes |
| method | `ModelLibrary.checkForUpdates(using:)` | 4 | 4 | Model library reports newer catalog revisions without downloading them; Update check pages past popular entries to find the installed repository |
| method | `ModelLibrary.stagingURL(for:)` | 30 | 2 | Retry preserves staging while redownload clears it; Delta bookkeeping reports verified complete resources |
| method | `ModelLibrary.install(downloadedArtifactAt:request:)` | 15 | 4 | Model library atomically replaces an installed model and preserves it on failed updates; Model library deletes only the selected installed model |
| method | `ModelLibrary.inspectArtifact(at:)` | 1 | 1 | Library storage accounting, temporary cleanup and MLX-only views |
| method | `ModelLibrary.importArtifact(at:manifest:)` | 20 | 16 | Direct imports reject artifacts that fail manifest integrity checks; Artifact inspector detects a runnable Core AI file and imports it without a manifest |
| method | `ModelLibrary.delete(modelID:)` | 5 | 3 | Artifact inspector detects a runnable Core AI file and imports it without a manifest; Model library deletes only the selected installed model |
| method | `ModelLibrary.prepareForReplacement(modelID:)` | 3 | 2 | Library storage accounting, temporary cleanup and MLX-only views; Deleting or replacing an installed model unloads it from the load manager first |
| method | `ModelLibrary.clearTemporaryStorage()` | 1 | 1 | Library storage accounting, temporary cleanup and MLX-only views |
| method | `ModelLibrary.diskUsageBytes()` | 4 | 3 | Model download cancellation emits cancellation and removes its staging artifact; Model library writes manifest and artifact into a managed directory |
| method | `ModelLibrary.mlxDiskUsageBytes()` | 5 | 2 | Library storage accounting, temporary cleanup and MLX-only views |
| method | `ModelLibrary.storageBreakdown()` | 4 | 2 | Storage breakdown math splits installed, staging, and temp bytes; Library storage accounting, temporary cleanup and MLX-only views |
| class | `ModelDownloadManager` |  | 24 | Model downloads fail before transfer when the device budget is exceeded; Download manager enforces an injected license policy before transfer |
| init | `ModelDownloadManager.init(session:tokenStore:policy:licensePolicy:byteStreamProvider:)` | 25 | 24 | Model downloads fail before transfer when the device budget is exceeded; Download manager enforces an injected license policy before transfer |
| method | `ModelDownloadManager.download(_:into:on:)` | 24 | 19 | Model downloads fail before transfer when the device budget is exceeded; Download manager enforces an injected license policy before transfer |
| method | `ModelDownloadManager.downloadInBackground(_:into:using:on:)` | 2 | 2 | Cancelling a background download consumer cancels the manager job; Background model manager enforces license policy before scheduling transfer |
| method | `ModelDownloadManager.pause(variantID:)` | 3 | 3 | Model downloads pause and resume from the staged byte range; Download manager rejects operations on variants it has never seen |
| method | `ModelDownloadManager.resume(variantID:into:on:)` | 2 | 3 | Model downloads pause and resume from the staged byte range; Download manager rejects operations on variants it has never seen |
| method | `ModelDownloadManager.resumeInBackground(variantID:into:using:on:)` | 1 | 2 | Background resume rejects reconstructed metadata for another variant; Download manager rejects operations on variants it has never seen |
| method | `ModelDownloadManager.resumeInBackground(variantID:request:into:using:on:)` | 1 | 2 | Background resume rejects reconstructed metadata for another variant; Download manager rejects operations on variants it has never seen |
| method | `ModelDownloadManager.retry(variantID:into:backoff:on:)` | 2 | 2 | Retry preserves staging while redownload clears it; Download manager rejects operations on variants it has never seen |
| method | `ModelDownloadManager.redownload(variantID:into:on:)` | 2 | 2 | Retry preserves staging while redownload clears it; Download manager rejects operations on variants it has never seen |
| method | `ModelDownloadManager.update(_:into:on:)` | 3 | 2 | Model update replaces the selected installation when the catalog variant ID changes; Download manager rejects operations on variants it has never seen |
| method | `ModelDownloadManager.cancel(variantID:)` | 4 | 9 | Model download cancellation emits cancellation and removes its staging artifact; Cancelling an event-stream consumer cancels the model download |
| method | `ModelDownloadManager.isDownloading(variantID:)` | 8 | 5 | Model download cancellation emits cancellation and removes its staging artifact; Cancelling an event-stream consumer cancels the model download |

#### ModelPrepRecipes.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| struct | `ModelPrepRecipe` |  | 2 | Invalid recipes fail validation; Prep recipe validation errors name each structural defect |
| property | `ModelPrepRecipe.sourceFormats` |  | 1 | Recipe matrix covers raw sources to runnable runtimes |
| property | `ModelPrepRecipe.targetRuntime` |  | 1 | Recipe matrix covers raw sources to runnable runtimes |
| property | `ModelPrepRecipe.family` |  | 12 | Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints; Decodes only verified recipes with a published bundle |
| property | `ModelPrepRecipe.steps` |  | 2 | Recipe matrix covers raw sources to runnable runtimes; Known families get tuned recipes; unknown families fail closed |
| property | `ModelPrepRecipe.tooling` |  | 2 | Recipe matrix covers raw sources to runnable runtimes; Known families get tuned recipes; unknown families fail closed |
| property | `ModelPrepRecipe.validatesToManifest` |  | 1 | Recipe matrix covers raw sources to runnable runtimes |
| init | `ModelPrepRecipe.init(sourceFormats:targetRuntime:family:steps:tooling:validatesToManifest:)` | 13 | 2 | Invalid recipes fail validation; Prep recipe validation errors name each structural defect |
| property | `ModelPrepRecipe.isValid` | 17 | 14 | Invalid recipes fail validation; Prep recipe validation errors name each structural defect |
| property | `ModelPrepRecipe.validationErrors` | 22 | 1 | Prep recipe validation errors name each structural defect |
| enum | `ModelPrepRecipeIndex` |  | 4 | Recipe matrix covers raw sources to runnable runtimes; Known families get tuned recipes; unknown families fail closed |
| type.property | `ModelPrepRecipeIndex.knownFamilies` |  | 1 | Prep recipe index publishes exactly the tuned families |
| type.property | `ModelPrepRecipeIndex.neutralRecipes` | 26 | 1 | Recipe matrix covers raw sources to runnable runtimes |
| type.method | `ModelPrepRecipeIndex.recipe(source:target:family:)` | 16 | 3 | Recipe matrix covers raw sources to runnable runtimes; Known families get tuned recipes; unknown families fail closed |

#### ModelTypes.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| enum | `ArchonModelFormat` |  | 3 | Format conversion and direct-runtime matrix; Recipe matrix covers raw sources to runnable runtimes |
| enum.case | `ArchonModelFormat.aimodel` |  | 61 | Format conversion and direct-runtime matrix |
| enum.case | `ArchonModelFormat.coreAIBundle` |  | 1 | Embedded experimental manifests stay blocked after library import |
| enum.case | `ArchonModelFormat.gguf` |  | 17 | Format conversion and direct-runtime matrix; Recipe matrix covers raw sources to runnable runtimes |
| enum.case | `ArchonModelFormat.mlx` |  | 57 | Format conversion and direct-runtime matrix; Recipe matrix covers raw sources to runnable runtimes |
| enum.case | `ArchonModelFormat.safetensors` |  | 15 | Recipe matrix covers raw sources to runnable runtimes |
| enum.case | `ArchonModelFormat.transformers` |  | 3 | Recipe matrix covers raw sources to runnable runtimes |
| enum.case | `ArchonModelFormat.unknown` |  | 16 | Format conversion and direct-runtime matrix |
| property | `ArchonModelFormat.requiresConversion` | 350 | 4 | Format conversion and direct-runtime matrix |
| property | `ArchonModelFormat.directRuntime` | 264 | 1 | Format conversion and direct-runtime matrix |
| enum | `ArchonModelSource` |  | 2 | Official policy normalizes organizations and decides per source; Enum raw values and case lists are the persisted wire contract |
| enum.case | `ArchonModelSource.appleCoreAI` |  | 7 | Official policy normalizes organizations and decides per source |
| enum.case | `ArchonModelSource.huggingFace` |  | 18 | Official policy normalizes organizations and decides per source |
| enum.case | `ArchonModelSource.archonRegistry` |  | 6 | Official policy normalizes organizations and decides per source |
| enum.case | `ArchonModelSource.developerRegistry` |  | 5 | Official policy normalizes organizations and decides per source |
| enum.case | `ArchonModelSource.directURL` |  | 25 | Official policy normalizes organizations and decides per source |
| enum.case | `ArchonModelSource.localImport` |  | 23 | Official policy normalizes organizations and decides per source |
| struct | `ModelLicenseMetadata` |  | 10 | License policy allows defaults and normalizes identifiers; License policy unknown and empty licenses follow unknownBehavior |
| property | `ModelLicenseMetadata.identifier` |  | 8 | Direct URL catalog carries every supplied field onto its single variant; License metadata aliases mirror stored fields and policy normalizes its sets |
| property | `ModelLicenseMetadata.url` |  | 5 | License metadata aliases mirror stored fields and policy normalizes its sets |
| init | `ModelLicenseMetadata.init(identifier:url:)` | 44 | 10 | License policy allows defaults and normalizes identifiers; License policy unknown and empty licenses follow unknownBehavior |
| property | `ModelLicenseMetadata.licenseIdentifier` | 2 | 1 | License metadata aliases mirror stored fields and policy normalizes its sets |
| property | `ModelLicenseMetadata.licenseURL` | 2 | 3 | License metadata aliases mirror stored fields and policy normalizes its sets; Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| struct | `ModelCapabilityRequirements` |  | 4 | Runtime capabilities satisfy matrix; Runtime capability negotiation rejects unsupported tool contracts |
| property | `ModelCapabilityRequirements.task` |  | 2 | Capability requirements default to no optional features and round-trip |
| property | `ModelCapabilityRequirements.requiresStreaming` |  | 1 | Capability requirements default to no optional features and round-trip |
| property | `ModelCapabilityRequirements.requiresToolCalling` |  | 1 | Capability requirements default to no optional features and round-trip |
| property | `ModelCapabilityRequirements.requiresStructuredOutput` |  | 1 | Capability requirements default to no optional features and round-trip |
| init | `ModelCapabilityRequirements.init(task:requiresStreaming:requiresToolCalling:requiresStructuredOutput:)` | 12 | 4 | Runtime capabilities satisfy matrix; Runtime capability negotiation rejects unsupported tool contracts |
| struct | `ModelRuntimeCapabilities` |  | 2 | Runtime capabilities satisfy matrix; Capability requirements default to no optional features and round-trip |
| property | `ModelRuntimeCapabilities.runtime` |  | 17 | Capability requirements default to no optional features and round-trip |
| property | `ModelRuntimeCapabilities.tasks` |  | 3 | Capability requirements default to no optional features and round-trip |
| property | `ModelRuntimeCapabilities.supportsStreaming` |  | 1 | Capability requirements default to no optional features and round-trip |
| property | `ModelRuntimeCapabilities.supportsToolCalling` |  | 1 | Capability requirements default to no optional features and round-trip |
| property | `ModelRuntimeCapabilities.supportsStructuredOutput` |  | 1 | Capability requirements default to no optional features and round-trip |
| init | `ModelRuntimeCapabilities.init(runtime:capabilities:)` | 6 | 2 | Runtime capabilities satisfy matrix; Capability requirements default to no optional features and round-trip |
| method | `ModelRuntimeCapabilities.satisfies(_:)` | 12 | 2 | Runtime capabilities satisfy matrix; Capability requirements default to no optional features and round-trip |
| enum | `ModelLicenseDecision` |  | 1 | Enum raw values and case lists are the persisted wire contract |
| enum.case | `ModelLicenseDecision.allowed` |  | 4 | License policy allows defaults and normalizes identifiers; License policy unknown and empty licenses follow unknownBehavior |
| enum.case | `ModelLicenseDecision.confirmationRequired` |  | 3 | License policy unknown and empty licenses follow unknownBehavior; Model license policy separates allowed, confirmation, and denied licenses |
| enum.case | `ModelLicenseDecision.denied` |  | 6 | License policy unknown and empty licenses follow unknownBehavior; Model license policy separates allowed, confirmation, and denied licenses |
| enum | `UnknownModelLicenseBehavior` |  | 1 | Enum raw values and case lists are the persisted wire contract |
| enum.case | `UnknownModelLicenseBehavior.confirmationRequired` |  | 3 | License policy unknown and empty licenses follow unknownBehavior; Model license policy separates allowed, confirmation, and denied licenses |
| enum.case | `UnknownModelLicenseBehavior.denied` |  | 6 | License policy unknown and empty licenses follow unknownBehavior; Model license policy separates allowed, confirmation, and denied licenses |
| enum.case | `UnknownModelLicenseBehavior.allowed` |  | 4 | License policy allows defaults and normalizes identifiers; License policy unknown and empty licenses follow unknownBehavior |
| struct | `ModelLicensePolicy` |  | 7 | License policy allows defaults and normalizes identifiers; License policy unknown and empty licenses follow unknownBehavior |
| property | `ModelLicensePolicy.allowedIdentifiers` |  | 1 | License metadata aliases mirror stored fields and policy normalizes its sets |
| property | `ModelLicensePolicy.confirmationIdentifiers` |  | 1 | License metadata aliases mirror stored fields and policy normalizes its sets |
| property | `ModelLicensePolicy.unknownBehavior` |  | 1 | License metadata aliases mirror stored fields and policy normalizes its sets |
| init | `ModelLicensePolicy.init(allowedIdentifiers:confirmationIdentifiers:unknownBehavior:)` | 15 | 7 | License policy allows defaults and normalizes identifiers; License policy unknown and empty licenses follow unknownBehavior |
| method | `ModelLicensePolicy.decision(for:)` | 26 | 4 | License policy allows defaults and normalizes identifiers; License policy unknown and empty licenses follow unknownBehavior |
| struct | `ModelResource` |  | 9 | Single-file artifacts cannot silently omit declared resources; MLX directory variants download every declared resource and install atomically |
| property | `ModelResource.id` |  | 64 | Installed model resolves artifact and resource URLs and rejects path escapes; Resource defaults generate unique identifiers and preserve fields |
| property | `ModelResource.name` |  | 10 | Resource defaults generate unique identifiers and preserve fields; Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelResource.url` |  | 5 | Resource defaults generate unique identifiers and preserve fields |
| property | `ModelResource.relativePath` |  | 4 | Resource defaults generate unique identifiers and preserve fields |
| property | `ModelResource.sizeBytes` |  | 4 | Resource defaults generate unique identifiers and preserve fields |
| property | `ModelResource.sha256` |  | 4 | Resource defaults generate unique identifiers and preserve fields; Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| init | `ModelResource.init(id:name:url:relativePath:sizeBytes:sha256:)` | 77 | 9 | Single-file artifacts cannot silently omit declared resources; MLX directory variants download every declared resource and install atomically |
| struct | `ModelVariant` |  | 57 | Runtime capability negotiation rejects unsupported tool contracts; Raw SafeTensors are conversion-required, never directly runnable |
| property | `ModelVariant.id` |  | 64 | Variant recommendation prefers the best fit, then the native runtime; Variant quality and speed metadata influence deterministic recommendations |
| property | `ModelVariant.name` |  | 10 | Direct artifact formats cannot claim a different runtime; Model library atomically replaces an installed model and preserves it on failed updates |
| property | `ModelVariant.modelID` |  | 14 | Official catalog excludes community MLX conversions; Model downloads pause and resume from the staged byte range |
| property | `ModelVariant.source` |  | 9 | Model library atomically replaces an installed model and preserves it on failed updates; Background resume rejects reconstructed metadata for another variant |
| property | `ModelVariant.downloadURL` |  | 7 | Background resume rejects reconstructed metadata for another variant; Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.format` |  | 20 | MLX catalog boundary hides non-MLX model variants; Model library atomically replaces an installed model and preserves it on failed updates |
| property | `ModelVariant.runtime` |  | 17 | MLX catalog boundary hides non-MLX model variants; Model library atomically replaces an installed model and preserves it on failed updates |
| property | `ModelVariant.architecture` |  | 4 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.supportedDeviceArchitectures` |  | 3 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.supportedPlatforms` |  | 2 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.minimumOS` |  | 2 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.parameterCount` |  | 4 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.contextLength` |  | 1 | Direct URL catalog carries every supplied field onto its single variant |
| property | `ModelVariant.precision` |  | 1 | Direct URL catalog carries every supplied field onto its single variant |
| property | `ModelVariant.quantization` |  | 2 | Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints; Direct URL catalog carries every supplied field onto its single variant |
| property | `ModelVariant.kvCacheBytesPerToken` |  | 2 | Direct URL catalog carries every supplied field onto its single variant; Local catalog ignores missing locations, plain files and undecodable manifests |
| property | `ModelVariant.sizeBytes` |  | 4 | Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints; Hugging Face MLX repositories expose a runnable multi-file package |
| property | `ModelVariant.estimatedMemoryBytes` |  | 2 | Artifact inspection runnable flags and manifest synthesis; Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints |
| property | `ModelVariant.estimatedQualityScore` |  | 2 | Variant quality and speed metadata influence deterministic recommendations |
| property | `ModelVariant.estimatedTokensPerSecond` |  | 2 | Variant quality and speed metadata influence deterministic recommendations |
| property | `ModelVariant.sha256` |  | 4 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.resources` |  | 3 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.tokenizerResources` |  | 3 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.capabilities` |  | 2 | Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ModelVariant.requiresAuthentication` |  | 3 | Variant decoding applies documented defaults for absent keys and rejects missing required keys; Analyzer reports each rejection status in documented precedence order |
| property | `ModelVariant.isExperimental` |  | 4 | Experimental Core AI exports remain visibly blocked until validation; Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| init | `ModelVariant.init(id:name:modelID:source:downloadURL:format:runtime:architecture:supportedDeviceArchitectures:supportedPlatforms:minimumOS:parameterCount:contextLength:precision:quantization:kvCacheBytesPerToken:sizeBytes:estimatedMemoryBytes:estimatedQualityScore:estimatedTokensPerSecond:sha256:resources:tokenizerResources:capabilities:requiresAuthentication:isExperimental:)` | 313 | 55 | Runtime capability negotiation rejects unsupported tool contracts; Raw SafeTensors are conversion-required, never directly runnable |
| init | `ModelVariant.init(from:)` | 8 | 55 | Runtime capability negotiation rejects unsupported tool contracts; Raw SafeTensors are conversion-required, never directly runnable |
| struct | `ModelDescriptor` |  | 21 | Experimental Core AI exports remain visibly blocked until validation; Variant recommendation prefers the best fit, then the native runtime |
| property | `ModelDescriptor.id` |  | 64 | Variant recommendation prefers the best fit, then the native runtime; Variant quality and speed metadata influence deterministic recommendations |
| property | `ModelDescriptor.name` |  | 10 | Pagination honors offset and limit with hasMore |
| property | `ModelDescriptor.publisher` |  | 4 | Pagination honors offset and limit with hasMore |
| property | `ModelDescriptor.family` |  | 12 | Pagination honors offset and limit with hasMore; Invalid benchmark records are ignored and ties stay deterministic |
| property | `ModelDescriptor.parameterCount` |  | 4 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.tasks` |  | 3 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.architecture` |  | 4 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.description` |  | 1 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.logoURL` |  | 6 | Hugging Face metadata maps licenses and artifact formats without live networking; Compatible Hugging Face search continues past raw repositories |
| property | `ModelDescriptor.source` |  | 9 | Pagination honors offset and limit with hasMore |
| property | `ModelDescriptor.sourceURL` |  | 5 | Pagination honors offset and limit with hasMore |
| property | `ModelDescriptor.revision` |  | 1 | Local catalog ignores missing locations, plain files and undecodable manifests |
| property | `ModelDescriptor.license` |  | 3 | Hugging Face metadata maps licenses and artifact formats without live networking; Direct URL catalog carries every supplied field onto its single variant |
| property | `ModelDescriptor.gated` |  | 1 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.supportedLanguages` |  | 2 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.variants` |  | 18 | MLX catalog boundary hides non-MLX model variants; Official catalog excludes community MLX conversions |
| property | `ModelDescriptor.benchmarks` |  | 3 | Invalid benchmark records are ignored and ties stay deterministic; Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.createdAt` |  | 2 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.lastModifiedAt` |  | 2 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.downloads` |  | 4 | Pagination honors offset and limit with hasMore; Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.likes` |  | 2 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.releaseDate` | 3 | 1 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelDescriptor.licenseURL` | 3 | 3 | Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| init | `ModelDescriptor.init(id:name:publisher:family:parameterCount:tasks:architecture:description:logoURL:source:sourceURL:revision:license:gated:supportedLanguages:variants:benchmarks:createdAt:lastModifiedAt:downloads:likes:)` | 673 | 21 | Experimental Core AI exports remain visibly blocked until validation; Variant recommendation prefers the best fit, then the native runtime |
| init | `ModelDescriptor.init(from:)` | 6 | 21 | Experimental Core AI exports remain visibly blocked until validation; Variant recommendation prefers the best fit, then the native runtime |
| struct | `ModelDownloadAttempt` |  | 4 | Foreground progress carries attempt info; Exhausted retries fail with the bounded try count |
| property | `ModelDownloadAttempt.attempt` |  | 8 | Foreground progress carries attempt info; Exhausted retries fail with the bounded try count |
| property | `ModelDownloadAttempt.maxAttempts` |  | 6 | Foreground progress carries attempt info; Exhausted retries fail with the bounded try count |
| property | `ModelDownloadAttempt.resumedFromBytes` |  | 6 | Foreground progress carries attempt info; Download attempt clamps counters, drops negative byte counts and bounds the error text |
| property | `ModelDownloadAttempt.deltaReusedBytes` |  | 6 | Foreground progress carries attempt info; Download attempt clamps counters, drops negative byte counts and bounds the error text |
| property | `ModelDownloadAttempt.lastError` |  | 6 | Exhausted retries fail with the bounded try count; Download attempt clamps counters, drops negative byte counts and bounds the error text |
| init | `ModelDownloadAttempt.init(attempt:maxAttempts:resumedFromBytes:deltaReusedBytes:lastError:)` | 36 | 2 | Download state exposes attempt info only for downloading, paused and failed; Download attempt clamps counters, drops negative byte counts and bounds the error text |
| struct | `ModelFamilyBenchmark` |  | 5 | Measured family benchmarks upgrade the quality fallback after fit; Invalid benchmark records are ignored and ties stay deterministic |
| property | `ModelFamilyBenchmark.family` |  | 12 | Invalid benchmark records are ignored and ties stay deterministic; Descriptor release date prefers creation date, decodes ISO-8601 strings and defaults |
| property | `ModelFamilyBenchmark.quality` |  | 1 | Family benchmark validity boundaries |
| property | `ModelFamilyBenchmark.tokensPerSecond` |  | 1 | Family benchmark validity boundaries |
| property | `ModelFamilyBenchmark.measuredOn` |  | 2 | Invalid benchmark records are ignored and ties stay deterministic; Family benchmark validity boundaries |
| init | `ModelFamilyBenchmark.init(family:quality:tokensPerSecond:measuredOn:)` | 23 | 5 | Measured family benchmarks upgrade the quality fallback after fit; Invalid benchmark records are ignored and ties stay deterministic |
| property | `ModelFamilyBenchmark.normalizedFamily` | 9 | 1 | Family benchmark validity boundaries |
| property | `ModelFamilyBenchmark.isValid` | 37 | 14 | Measured family benchmarks upgrade the quality fallback after fit; Invalid benchmark records are ignored and ties stay deterministic |
| struct | `ModelStorageEntry` |  | 2 | Storage breakdown math splits installed, staging, and temp bytes; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| property | `ModelStorageEntry.id` |  | 64 | Storage accounting clamps negatives, sorts entries and saturates on overflow |
| property | `ModelStorageEntry.bytes` |  | 1 | Storage accounting clamps negatives, sorts entries and saturates on overflow |
| init | `ModelStorageEntry.init(id:bytes:)` | 13 | 2 | Storage breakdown math splits installed, staging, and temp bytes; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| struct | `ModelStorageBreakdown` |  | 2 | Library storage accounting, temporary cleanup and MLX-only views; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| property | `ModelStorageBreakdown.perModelBytes` |  | 3 | Library storage accounting, temporary cleanup and MLX-only views; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| property | `ModelStorageBreakdown.stagingBytes` |  | 3 | Library storage accounting, temporary cleanup and MLX-only views; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| property | `ModelStorageBreakdown.tempBytes` |  | 3 | Library storage accounting, temporary cleanup and MLX-only views; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| property | `ModelStorageBreakdown.installedBytes` |  | 3 | Library storage accounting, temporary cleanup and MLX-only views; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| init | `ModelStorageBreakdown.init(perModelBytes:stagingBytes:tempBytes:)` | 8 | 2 | Library storage accounting, temporary cleanup and MLX-only views; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| property | `ModelStorageBreakdown.totalBytes` | 5 | 5 | Library storage accounting, temporary cleanup and MLX-only views; Storage accounting clamps negatives, sorts entries and saturates on overflow |
| struct | `ModelSearchRequest` |  | 34 | Hugging Face metadata maps licenses and artifact formats without live networking; Catalog pages honor offsets and report remaining results |
| property | `ModelSearchRequest.query` |  | 1 | Search request clamps offset and limit and defaults |
| property | `ModelSearchRequest.task` |  | 2 | Search request clamps offset and limit and defaults |
| property | `ModelSearchRequest.runtime` |  | 17 | Hugging Face metadata maps licenses and artifact formats without live networking; MLX catalog boundary hides non-MLX model variants |
| property | `ModelSearchRequest.format` |  | 20 | Hugging Face metadata maps licenses and artifact formats without live networking; MLX catalog boundary hides non-MLX model variants |
| property | `ModelSearchRequest.compatibleOnly` |  | 1 | Search request clamps offset and limit and defaults |
| property | `ModelSearchRequest.device` |  | 1 | Search request clamps offset and limit and defaults |
| property | `ModelSearchRequest.offset` |  | 2 | Static catalog offsets beyond the end and directly mutated negative offsets are safe; Search request clamps offset and limit and defaults |
| property | `ModelSearchRequest.continuationToken` |  | 1 | Search request clamps offset and limit and defaults |
| property | `ModelSearchRequest.limit` |  | 1 | Search request clamps offset and limit and defaults |
| property | `ModelSearchRequest.includeVariants` |  | 1 | Search request clamps offset and limit and defaults |
| init | `ModelSearchRequest.init(query:task:runtime:format:compatibleOnly:device:offset:continuationToken:limit:includeVariants:)` | 144 | 34 | Hugging Face metadata maps licenses and artifact formats without live networking; Catalog pages honor offsets and report remaining results |
| struct | `ModelCatalogPage` |  | 5 | MLX catalog rejects non-MLX runtime/format filters and malformed continuation tokens; Composite catalog deduplicates, supports plain providers, and validates tokens |
| property | `ModelCatalogPage.models` |  | 11 | Static catalog offsets beyond the end and directly mutated negative offsets are safe; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| property | `ModelCatalogPage.hasMore` |  | 11 | Static catalog offsets beyond the end and directly mutated negative offsets are safe; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| property | `ModelCatalogPage.nextContinuationToken` |  | 5 | Search request clamps offset and limit and defaults |
| init | `ModelCatalogPage.init(models:hasMore:nextContinuationToken:)` | 162 | 5 | MLX catalog rejects non-MLX runtime/format filters and malformed continuation tokens; Composite catalog deduplicates, supports plain providers, and validates tokens |
| protocol | `ModelCatalogProvider` |  | 0 | (shared test fixture/helper) |
| property | `ModelCatalogProvider.id` |  | 64 | Load manager loads and fast-paths ready models; Load manager cancellation surfaces cancelled state |
| method | `ModelCatalogProvider.search(_:)` |  | 27 | Hugging Face metadata maps licenses and artifact formats without live networking; MLX catalog boundary hides non-MLX model variants |
| protocol | `PaginatedModelCatalogProvider` |  | 0 | (shared test fixture/helper) |
| method | `PaginatedModelCatalogProvider.searchPage(_:)` |  | 13 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
| struct | `MLXModelCatalog` |  | 6 | MLX catalog boundary hides non-MLX model variants; Update check pages past popular entries to find the installed repository |
| property | `MLXModelCatalog.id` |  | 64 | MLX catalog boundary hides non-MLX model variants; Runtime still rejects raw weights as runnable |
| init | `MLXModelCatalog.init(provider:)` | 13 | 6 | MLX catalog boundary hides non-MLX model variants; Update check pages past popular entries to find the installed repository |
| method | `MLXModelCatalog.search(_:)` | 4 | 27 | MLX catalog boundary hides non-MLX model variants; Runtime still rejects raw weights as runnable |
| method | `MLXModelCatalog.searchPage(_:)` | 24 | 13 | MLX catalog boundary hides non-MLX model variants; MLX catalog rejects non-MLX runtime/format filters and malformed continuation tokens |
| struct | `OfficialModelCatalogPolicy` |  | 3 | Official Hugging Face discovery scopes requests to first-party namespaces; Official catalog pagination returns every official entry exactly once past community entries |
| property | `OfficialModelCatalogPolicy.allowedHuggingFaceOrganizations` |  | 1 | Official policy normalizes organizations and decides per source |
| type.property | `OfficialModelCatalogPolicy.defaultHuggingFaceOrganizations` |  | 2 | Official Hugging Face discovery scopes requests to first-party namespaces; Official policy normalizes organizations and decides per source |
| init | `OfficialModelCatalogPolicy.init(allowedHuggingFaceOrganizations:)` | 14 | 2 | Official catalog pagination returns every official entry exactly once past community entries; Official policy normalizes organizations and decides per source |
| method | `OfficialModelCatalogPolicy.accepts(_:variant:)` | 30 | 1 | Official policy normalizes organizations and decides per source |
| struct | `OfficialModelCatalog` |  | 8 | Official catalog excludes community MLX conversions; Official catalog keeps pagination while skipping non-official pages |
| property | `OfficialModelCatalog.id` |  | 64 | Official catalog excludes community MLX conversions; Official catalog keeps pagination while skipping non-official pages |
| property | `OfficialModelCatalog.policy` |  | 2 | Wrapping an official catalog twice does not duplicate its provider boundary; Official catalog pagination returns every official entry exactly once past community entries |
| init | `OfficialModelCatalog.init(provider:policy:)` | 8 | 7 | Official catalog excludes community MLX conversions; Official catalog keeps pagination while skipping non-official pages |
| method | `OfficialModelCatalog.search(_:)` | 7 | 27 | Official catalog excludes community MLX conversions; Official Hugging Face discovery scopes requests to first-party namespaces |
| method | `OfficialModelCatalog.searchPage(_:)` | 12 | 13 | Official catalog keeps pagination while skipping non-official pages; MLX catalog over a non-paginated provider filters variants and honors includeVariants |
| struct | `StaticModelCatalog` |  | 19 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
| property | `StaticModelCatalog.id` |  | 64 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
| property | `StaticModelCatalog.models` |  | 11 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
| init | `StaticModelCatalog.init(id:models:)` | 31 | 19 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
| method | `StaticModelCatalog.search(_:)` | 9 | 27 | MLX catalog boundary hides non-MLX model variants; Official catalog excludes community MLX conversions |
| method | `StaticModelCatalog.searchPage(_:)` | 50 | 13 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
| struct | `DirectURLModelCatalog` |  | 2 | Direct URL catalog preserves source metadata and conversion status; Direct URL catalog carries every supplied field onto its single variant |
| init | `DirectURLModelCatalog.init(url:modelID:modelName:publisher:format:runtime:architecture:supportedPlatforms:minimumOS:parameterCount:contextLength:precision:quantization:kvCacheBytesPerToken:sizeBytes:sha256:estimatedQualityScore:estimatedTokensPerSecond:license:requiresAuthentication:logoURL:)` | 2 | 2 | Direct URL catalog preserves source metadata and conversion status; Direct URL catalog carries every supplied field onto its single variant |
| property | `DirectURLModelCatalog.id` | 1 | 64 | Direct URL catalog carries every supplied field onto its single variant |
| method | `DirectURLModelCatalog.search(_:)` | 3 | 27 | Direct URL catalog preserves source metadata and conversion status; Direct URL catalog carries every supplied field onto its single variant |
| method | `DirectURLModelCatalog.searchPage(_:)` | 3 | 13 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
| struct | `LocalModelCatalog` |  | 2 | Local catalog discovers explicit ArchonKit model packages; Local catalog ignores missing locations, plain files and undecodable manifests |
| property | `LocalModelCatalog.locations` |  | 1 | Local catalog ignores missing locations, plain files and undecodable manifests |
| init | `LocalModelCatalog.init(locations:)` | 3 | 2 | Local catalog discovers explicit ArchonKit model packages; Local catalog ignores missing locations, plain files and undecodable manifests |
| property | `LocalModelCatalog.id` | 4 | 64 | Local catalog ignores missing locations, plain files and undecodable manifests |
| method | `LocalModelCatalog.search(_:)` | 2 | 27 | Local catalog discovers explicit ArchonKit model packages; Local catalog ignores missing locations, plain files and undecodable manifests |
| method | `LocalModelCatalog.searchPage(_:)` | 3 | 13 | Local catalog ignores missing locations, plain files and undecodable manifests |
| struct | `AppleCoreAIModelCatalog` |  | 2 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| init | `AppleCoreAIModelCatalog.init(models:)` | 2 | 2 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| init | `AppleCoreAIModelCatalog.init(endpoint:session:headers:tokenStore:tokenService:)` | 1 | 2 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| property | `AppleCoreAIModelCatalog.id` | 2 | 64 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| method | `AppleCoreAIModelCatalog.search(_:)` | 2 | 27 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| method | `AppleCoreAIModelCatalog.searchPage(_:)` | 3 | 13 | Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| struct | `ArchonCompatibleModelCatalog` |  | 2 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| init | `ArchonCompatibleModelCatalog.init(models:)` | 2 | 2 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| init | `ArchonCompatibleModelCatalog.init(endpoint:session:headers:tokenStore:tokenService:)` | 1 | 2 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| property | `ArchonCompatibleModelCatalog.id` | 2 | 64 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| method | `ArchonCompatibleModelCatalog.search(_:)` | 2 | 27 | Remote catalogs decode registry responses and preserve catalog roles; Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| method | `ArchonCompatibleModelCatalog.searchPage(_:)` | 3 | 13 | Curated Apple and Archon registry catalogs expose stable identifiers and static entries |
| struct | `CompositeModelCatalog` |  | 5 | Composite catalog pagination keeps each provider's cursor; Official policy normalizes organizations and decides per source |
| property | `CompositeModelCatalog.id` |  | 64 | Composite catalog pagination keeps each provider's cursor; Composite catalog pagination returns every entry exactly once across providers |
| property | `CompositeModelCatalog.providers` |  | 1 | Composite catalog pagination returns every entry exactly once across providers |
| init | `CompositeModelCatalog.init(id:providers:)` | 5 | 4 | Composite catalog pagination keeps each provider's cursor; Composite catalog pagination returns every entry exactly once across providers |
| method | `CompositeModelCatalog.search(_:)` | 1 | 27 | Composite catalog deduplicates, supports plain providers, and validates tokens |
| method | `CompositeModelCatalog.searchPage(_:)` | 12 | 13 | Composite catalog pagination keeps each provider's cursor; Composite catalog deduplicates, supports plain providers, and validates tokens |
| enum | `ModelCompatibilityStatus` |  | 5 | Enum raw values and case lists are the persisted wire contract; Compatibility status and fit display names are exact and unique |
| enum.case | `ModelCompatibilityStatus.ready` |  | 22 | canLoad and canDownload gate on status for every case; Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.compatible` |  | 5 | canLoad and canDownload gate on status for every case; Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.conversionRequired` |  | 4 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.unsupportedFormat` |  | 4 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.unsupportedArchitecture` |  | 1 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.unsupportedOnDevice` |  | 1 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.insufficientMemory` |  | 3 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.memoryEstimateUnavailable` |  | 2 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.macOSOnly` |  | 2 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.iOSCompatible` |  | 1 | Remaining stored configuration and reserved enum cases keep their contract |
| enum.case | `ModelCompatibilityStatus.requiresNewerOS` |  | 1 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.requiresAuthentication` |  | 3 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.thermalConstrained` |  | 4 | canLoad and canDownload gate on status for every case; Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelCompatibilityStatus.experimental` |  | 3 | Analyzer reports each rejection status in documented precedence order |
| property | `ModelCompatibilityStatus.displayName` | 14 | 3 | Compatibility status and fit display names are exact and unique |
| enum | `ModelFitRating` |  | 2 | Enum raw values and case lists are the persisted wire contract; Compatibility status and fit display names are exact and unique |
| enum.case | `ModelFitRating.excellentFit` |  | 3 | canLoad and canDownload gate on status for every case; Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelFitRating.goodFit` |  | 3 | canLoad and canDownload gate on status for every case; Fit rating tracks the ratio of predicted peak memory to the device budget |
| enum.case | `ModelFitRating.mayBeSlow` |  | 1 | Fit rating tracks the ratio of predicted peak memory to the device budget |
| enum.case | `ModelFitRating.memoryConstrained` |  | 1 | Fit rating tracks the ratio of predicted peak memory to the device budget |
| enum.case | `ModelFitRating.notRecommended` |  | 1 | Analyzer reports each rejection status in documented precedence order |
| enum.case | `ModelFitRating.cannotRun` |  | 2 | Analyzer reports each rejection status in documented precedence order; Fit rating tracks the ratio of predicted peak memory to the device budget |
| property | `ModelFitRating.displayName` | 6 | 3 | Compatibility status and fit display names are exact and unique |
| struct | `ModelCompatibility` |  | 3 | canLoad and canDownload gate on status for every case; Fit rating tracks the ratio of predicted peak memory to the device budget |
| property | `ModelCompatibility.status` |  | 20 | canLoad and canDownload gate on status for every case; Fit rating tracks the ratio of predicted peak memory to the device budget |
| property | `ModelCompatibility.fit` |  | 3 | canLoad and canDownload gate on status for every case; Fit rating tracks the ratio of predicted peak memory to the device budget |
| property | `ModelCompatibility.reasons` |  | 2 | canLoad and canDownload gate on status for every case |
| init | `ModelCompatibility.init(status:fit:reasons:)` | 182 | 2 | canLoad and canDownload gate on status for every case; Remaining stored configuration and reserved enum cases keep their contract |
| property | `ModelCompatibility.canLoad` | 185 | 11 | canLoad and canDownload gate on status for every case; Remaining stored configuration and reserved enum cases keep their contract |
| property | `ModelCompatibility.canDownload` | 15 | 2 | canLoad and canDownload gate on status for every case |
| struct | `ModelPeakMemoryEstimate` |  | 1 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| property | `ModelPeakMemoryEstimate.artifactOrWeightsBytes` |  | 2 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| property | `ModelPeakMemoryEstimate.runtimeOverheadBytes` |  | 2 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| property | `ModelPeakMemoryEstimate.kvCacheBytes` |  | 2 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| property | `ModelPeakMemoryEstimate.safetyMarginBytes` |  | 2 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| property | `ModelPeakMemoryEstimate.peakBytes` |  | 2 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| property | `ModelPeakMemoryEstimate.isHeuristic` |  | 2 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| init | `ModelPeakMemoryEstimate.init(artifactOrWeightsBytes:runtimeOverheadBytes:kvCacheBytes:safetyMarginBytes:peakBytes:isHeuristic:)` | 136 | 1 | Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| enum | `ModelCompatibilityAnalyzer` |  | 20 | Runtime capability negotiation rejects unsupported tool contracts; Raw SafeTensors are conversion-required, never directly runnable |
| type.method | `ModelCompatibilityAnalyzer.analyze(variant:device:isInstalled:hasAuthentication:requirements:)` | 166 | 11 | Runtime capability negotiation rejects unsupported tool contracts; Raw SafeTensors are conversion-required, never directly runnable |
| type.method | `ModelCompatibilityAnalyzer.estimatedPeakMemoryBytes(for:)` | 129 | 2 | Prewarm, markIdle and reload walk the resident state machine; Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| type.method | `ModelCompatibilityAnalyzer.estimatedPeakMemory(for:)` | 142 | 2 | Peak model prediction includes runtime, context, and safety reserves; Peak memory estimate components for declared, parameter-derived and artifact-derived bases |
| type.method | `ModelCompatibilityAnalyzer.recommendedVariant(for:device:task:)` | 9 | 6 | Experimental Core AI exports remain visibly blocked until validation; Variant recommendation prefers the best fit, then the native runtime |
| type.method | `ModelCompatibilityAnalyzer.recommendedVariant(for:device:task:benchmarks:)` | 11 | 6 | Experimental Core AI exports remain visibly blocked until validation; Variant recommendation prefers the best fit, then the native runtime |
| type.method | `ModelCompatibilityAnalyzer.measuredBenchmark(forFamily:explicit:carried:)` | 20 | 2 | Invalid benchmark records are ignored and ties stay deterministic; Measured benchmark lookup prefers explicit valid records and normalizes the family |
| type.method | `ModelCompatibilityAnalyzer.quantizationAlternatives(for:device:task:)` | 6 | 2 | Variant recommendation prefers the best fit, then the native runtime; Recommended variant and quantization alternatives filter by task and loadability |
| struct | `ArchonModelManifest` |  | 34 | Direct artifact formats cannot claim a different runtime; Experimental Core AI exports remain visibly blocked until validation |
| type.property | `ArchonModelManifest.filename` |  | 8 | Embedded experimental manifests stay blocked after library import; Local catalog discovers explicit ArchonKit model packages |
| type.property | `ArchonModelManifest.currentSchemaVersion` |  | 1 | Manifest schema and experimental copies change only the targeted field |
| property | `ArchonModelManifest.schemaVersion` |  | 1 | Manifest schema and experimental copies change only the targeted field |
| property | `ArchonModelManifest.modelID` |  | 14 | Importing a selected package root follows its sidecar artifact path; Update check pages past popular entries to find the installed repository |
| property | `ArchonModelManifest.modelName` |  | 3 | Installed model App Entity resolves through the registered library; List, storage and delete-by-ID intents expose only MLX models |
| property | `ArchonModelManifest.family` |  | 12 | Manifests without a family decode with nil; Local catalog ignores missing locations, plain files and undecodable manifests |
| property | `ArchonModelManifest.sourceRepository` |  | 2 | Download state exposes attempt info only for downloading, paused and failed; Download request stores every field and defaults optionals to nil |
| property | `ArchonModelManifest.sourceRevision` |  | 1 | Download request stores every field and defaults optionals to nil |
| property | `ArchonModelManifest.license` |  | 3 | Hugging Face metadata maps licenses and artifact formats without live networking; Direct URL catalog carries every supplied field onto its single variant |
| property | `ArchonModelManifest.logoURL` |  | 6 | Hugging Face metadata maps licenses and artifact formats without live networking; Compatible Hugging Face search continues past raw repositories |
| property | `ArchonModelManifest.runtime` |  | 17 | Hugging Face metadata maps licenses and artifact formats without live networking; MLX catalog boundary hides non-MLX model variants |
| property | `ArchonModelManifest.format` |  | 20 | Artifact inspection runnable flags and manifest synthesis; Hugging Face metadata maps licenses and artifact formats without live networking |
| property | `ArchonModelManifest.architecture` |  | 4 | Artifact inspector detects MLX resources while preserving model architecture separately; Direct URL catalog carries every supplied field onto its single variant |
| property | `ArchonModelManifest.supportedDeviceArchitectures` |  | 3 | Artifact inspector detects a runnable Core AI file and imports it without a manifest; Artifact inspector detects MLX resources while preserving model architecture separately |
| property | `ArchonModelManifest.artifactPath` |  | 1 | Manifest withArtifactPath replaces only the artifact path |
| property | `ArchonModelManifest.modelResources` |  | 3 | Directory model packages validate and preserve declared resource files |
| property | `ArchonModelManifest.tokenizerResources` |  | 3 | Directory model packages validate and preserve declared resource files |
| property | `ArchonModelManifest.checksum` |  | 1 | Artifact inspector detects a runnable Core AI file and imports it without a manifest |
| property | `ArchonModelManifest.modelSizeBytes` |  | 1 | Remaining stored configuration and reserved enum cases keep their contract |
| property | `ArchonModelManifest.parameterCount` |  | 4 | Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints; Direct URL catalog carries every supplied field onto its single variant |
| property | `ArchonModelManifest.platforms` |  | 1 | Remaining stored configuration and reserved enum cases keep their contract |
| property | `ArchonModelManifest.minimumOS` |  | 2 | Direct URL catalog carries every supplied field onto its single variant; Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ArchonModelManifest.contextLength` |  | 1 | Direct URL catalog carries every supplied field onto its single variant |
| property | `ArchonModelManifest.precision` |  | 1 | Direct URL catalog carries every supplied field onto its single variant |
| property | `ArchonModelManifest.quantization` |  | 2 | Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints; Direct URL catalog carries every supplied field onto its single variant |
| property | `ArchonModelManifest.kvCacheBytesPerToken` |  | 2 | Local catalog ignores missing locations, plain files and undecodable manifests |
| property | `ArchonModelManifest.estimatedMemoryBytes` |  | 2 | Artifact inspection runnable flags and manifest synthesis; Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints |
| property | `ArchonModelManifest.estimatedQualityScore` |  | 2 | Variant quality and speed metadata influence deterministic recommendations |
| property | `ArchonModelManifest.estimatedTokensPerSecond` |  | 2 | Variant quality and speed metadata influence deterministic recommendations |
| property | `ArchonModelManifest.capabilities` |  | 2 | Hugging Face MLX search finds current tagged packages instead of only popular raw checkpoints; Variant decoding applies documented defaults for absent keys and rejects missing required keys |
| property | `ArchonModelManifest.isExperimental` |  | 4 | Experimental Core AI exports remain visibly blocked until validation; Embedded experimental manifests stay blocked after library import |
| init | `ArchonModelManifest.init(variant:modelName:family:license:logoURL:sourceRepository:sourceRevision:)` | 26 | 34 | Direct artifact formats cannot claim a different runtime; Experimental Core AI exports remain visibly blocked until validation |
| init | `ArchonModelManifest.init(schemaVersion:modelID:modelName:family:sourceRepository:sourceRevision:license:logoURL:runtime:format:architecture:supportedDeviceArchitectures:artifactPath:modelResources:tokenizerResources:checksum:modelSizeBytes:parameterCount:platforms:minimumOS:contextLength:precision:quantization:kvCacheBytesPerToken:estimatedMemoryBytes:estimatedQualityScore:estimatedTokensPerSecond:capabilities:isExperimental:)` | 257 | 34 | Direct artifact formats cannot claim a different runtime; Experimental Core AI exports remain visibly blocked until validation |
| init | `ArchonModelManifest.init(from:)` | 90 | 34 | Direct artifact formats cannot claim a different runtime; Experimental Core AI exports remain visibly blocked until validation |
| method | `ArchonModelManifest.withArtifactPath(_:)` | 69 | 1 | Manifest withArtifactPath replaces only the artifact path |
| method | `ArchonModelManifest.withCurrentSchemaVersion()` | 1 | 1 | Manifest schema and experimental copies change only the targeted field |
| method | `ArchonModelManifest.withExperimental(_:)` | 3 | 1 | Manifest schema and experimental copies change only the targeted field |
| struct | `InstalledModel` |  | 9 | MLX directory variants download every declared resource and install atomically; Installed model App Entity resolves through the registered library |
| property | `InstalledModel.id` |  | 64 | Installed model App Entity resolves through the registered library; Model load manager switches resident models explicitly |
| property | `InstalledModel.directoryURL` |  | 4 | Installed model resolves artifact and resource URLs and rejects path escapes |
| property | `InstalledModel.manifest` |  | 8 | MLX directory variants download every declared resource and install atomically; Installed model App Entity resolves through the registered library |
| property | `InstalledModel.installedAt` |  | 1 | Installed model resolves artifact and resource URLs and rejects path escapes |
| init | `InstalledModel.init(id:directoryURL:manifest:installedAt:)` | 144 | 7 | Model load manager delegates lifecycle only after compatibility passes; Model load manager switches resident models explicitly |
| property | `InstalledModel.artifactURL` | 95 | 7 | MLX directory variants download every declared resource and install atomically; Installed model resolves artifact and resource URLs and rejects path escapes |
| method | `InstalledModel.resourceURL(_:)` | 7 | 2 | Installed model resolves artifact and resource URLs and rejects path escapes |
| struct | `ModelUpdateCandidate` |  | 3 | Model update replaces the selected installation when the catalog variant ID changes; Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelUpdateCandidate.id` |  | 64 | Model update replaces the selected installation when the catalog variant ID changes; Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelUpdateCandidate.installedModelID` |  | 1 | Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelUpdateCandidate.sourceRepository` |  | 2 | Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelUpdateCandidate.currentRevision` |  | 3 | Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelUpdateCandidate.availableRevision` |  | 3 | Download state exposes attempt info only for downloading, paused and failed |
| property | `ModelUpdateCandidate.variant` |  | 5 | Download state exposes attempt info only for downloading, paused and failed; Download manager rejects operations on variants it has never seen |
| property | `ModelUpdateCandidate.logoURL` |  | 6 | Download state exposes attempt info only for downloading, paused and failed |
| init | `ModelUpdateCandidate.init(id:installedModelID:sourceRepository:currentRevision:availableRevision:variant:logoURL:)` | 6 | 3 | Model update replaces the selected installation when the catalog variant ID changes; Download state exposes attempt info only for downloading, paused and failed |
| struct | `ModelManifestValidationReport` |  | 2 | Manifest schema and experimental copies change only the targeted field; Manifest validator reports each invalid scalar field |
| property | `ModelManifestValidationReport.errors` |  | 9 | Manifest schema and experimental copies change only the targeted field; Manifest validator reports each invalid scalar field |
| property | `ModelManifestValidationReport.warnings` |  | 2 | Manifest schema and experimental copies change only the targeted field |
| init | `ModelManifestValidationReport.init(errors:warnings:)` | 129 | 2 | Manifest schema and experimental copies change only the targeted field; Manifest validator reports each invalid scalar field |
| property | `ModelManifestValidationReport.isValid` | 119 | 14 | Manifest schema and experimental copies change only the targeted field |
| enum | `ModelManifestValidator` |  | 11 | Direct artifact formats cannot claim a different runtime; Experimental Core AI exports remain visibly blocked until validation |
| type.method | `ModelManifestValidator.validate(_:artifactAt:)` | 125 | 11 | Direct artifact formats cannot claim a different runtime; Experimental Core AI exports remain visibly blocked until validation |
| enum | `ArchonModelsError` |  | 37 | Artifact inspector rejects missing paths; Load manager rejects incompatible models |
| enum.case | `ArchonModelsError.invalidModelIdentifier(_:)` |  | 4 | Error descriptions are present for key cases; Hugging Face inspection rejects unsafe repository paths before requesting them |
| enum.case | `ArchonModelsError.invalidResponse` |  | 10 | Error descriptions are present for key cases; Model downloads fail before transfer when the device budget is exceeded |
| enum.case | `ArchonModelsError.invalidManifest(_:)` |  | 3 | Direct imports reject artifacts that fail manifest integrity checks; Model library atomically replaces an installed model and preserves it on failed updates |
| enum.case | `ArchonModelsError.httpFailure(statusCode:)` |  | 4 | Error descriptions are present for key cases; Failed model downloads emit a failed state and preserve the typed error |
| enum.case | `ArchonModelsError.unsupportedArtifact(_:)` |  | 2 | Artifact inspector rejects missing paths; Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.manifestRequired` |  | 1 | Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.authenticationRequired(_:)` |  | 2 | Gated Hugging Face downloads fail closed without a credential; Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.licenseConfirmationRequired(_:)` |  | 1 | Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.licenseDenied(_:)` |  | 3 | Download manager enforces an injected license policy before transfer; Background model manager enforces license policy before scheduling transfer |
| enum.case | `ArchonModelsError.integrityCheckFailed(expected:actual:)` |  | 3 | Error descriptions are present for key cases; Checksum failures prevent a model from becoming ready |
| enum.case | `ArchonModelsError.sizeMismatch(expected:actual:)` |  | 2 | Error descriptions are present for key cases; Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.downloadSizeExceeded(maximum:)` |  | 3 | Error descriptions are present for key cases; Model downloads enforce an absolute byte cap without Content-Length reliance |
| enum.case | `ArchonModelsError.insufficientDiskSpace` |  | 3 | Error descriptions are present for key cases; Disk-space checks fail before a large model transfer starts |
| enum.case | `ArchonModelsError.backgroundTransferFailed(_:)` |  | 3 | Runtime load failure is surfaced, recorded as failed, and retryable; switchTo restores the previous resident model when the replacement fails |
| enum.case | `ArchonModelsError.downloadInProgress(_:)` |  | 1 | Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.modelLoadInProgress(_:)` |  | 1 | Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.updateUnavailable(_:)` |  | 2 | Every ArchonModelsError case has its exact localized description; Download manager rejects operations on variants it has never seen |
| enum.case | `ArchonModelsError.noDownloadURL` |  | 2 | Error descriptions are present for key cases; Every ArchonModelsError case has its exact localized description |
| enum.case | `ArchonModelsError.cancelled` |  | 12 | Load manager cancellation surfaces cancelled state; Error descriptions are present for key cases |
| enum.case | `ArchonModelsError.incompatible(_:)` |  | 6 | Load manager rejects incompatible models; Model downloads fail before transfer when the device budget is exceeded |
| enum.case | `ArchonModelsError.prepRecipeUnavailable(_:)` |  | 2 | Prep recipe errors are typed; Every ArchonModelsError case has its exact localized description |
| property | `ArchonModelsError.errorDescription` | 73 | 5 | Artifact inspector rejects missing paths; Error descriptions are present for key cases |

#### RemoteModelCatalog.swift

| Kind | API | exec | refs | Tests |
|---|---|---|---|---|
| struct | `RemoteModelCatalog` |  | 2 | Remote catalogs decode registry responses and preserve catalog roles; Remaining stored configuration and reserved enum cases keep their contract |
| property | `RemoteModelCatalog.id` |  | 64 | Remote catalogs decode registry responses and preserve catalog roles; Remaining stored configuration and reserved enum cases keep their contract |
| property | `RemoteModelCatalog.endpoint` |  | 1 | Remaining stored configuration and reserved enum cases keep their contract |
| init | `RemoteModelCatalog.init(id:endpoint:session:headers:tokenStore:tokenService:)` | 4 | 2 | Remote catalogs decode registry responses and preserve catalog roles; Remaining stored configuration and reserved enum cases keep their contract |
| method | `RemoteModelCatalog.search(_:)` | 1 | 27 | Remote catalogs decode registry responses and preserve catalog roles |
| method | `RemoteModelCatalog.searchPage(_:)` | 3 | 13 | Catalog pages honor offsets and report remaining results; MLX catalog boundary hides non-MLX model variants |
