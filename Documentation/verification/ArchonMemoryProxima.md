# ArchonMemoryProxima verification report

- Branch: `devin/verification-archonmemoryproxima-4b24fe25`, based on commit `4b24fe25ff85d85d7c2a944bd361dc5407a48301`
- Scope: target `ArchonMemoryProxima` (`Sources/ArchonMemoryProxima/ProximaVectorIndexAdapter.swift`) and test target `ArchonMemoryProximaTests`
- Toolchain: `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer`; host macOS 26.6.2

## Purpose

`ArchonMemoryProxima` is an optional, local dense-vector index for ArchonMemory. It
wraps the ProximaKit HNSW index (`HNSWIndex`, cosine metric) in an actor,
`ProximaVectorIndexAdapter`, that conforms to `ArchonMemory.VectorIndex`. The product also provides:

- vendor-neutral search, upsert, remove and atomic rebuild;
- JSON snapshot persist and restore, with an optional byte budget;
- migration from a durable `VectorIndexRebuildSource`, which skips unindexable rows and enforces record and byte ceilings before any write;
- `restoreOrRebuild` recovery from durable truth.

It never replaces durable ArchonMemory records. It has no network, permission,
entitlement or hardware-gated APIs. It is pure computation plus file I/O, which
ProximaKit runs on Accelerate.

## Inventory method

1. **Symbol graph.** `swift-symbolgraph-extract -module-name ArchonMemoryProxima -minimum-access-level public` ran against the Xcode 27 RC build products. The GRDB `CSQLite` module map was passed explicitly with `-Xcc -fmodule-map-file=.build/checkouts/GRDB.swift/Sources/CSQLite/module.modulemap`; without it, extraction fails with `missing required module 'CSQLite'`. The output has **65 public symbols**.
2. **Source scan.** Every `public` declaration in `ProximaVectorIndexAdapter.swift` was cross-checked against the symbol graph. They match: 45 source-declared symbols. The other 20 are compiler-synthesized or inherited members:
   - `!=` ×6
   - `init(from:)` ×4
   - `LocalizedError` defaults: `localizedDescription`, `failureReason`, `recoverySuggestion`, `helpAnchor`
   - ArchonCore's `Error.isCancellation`
   - actor runtime helpers: `assertIsolated`, `assumeIsolated`, `preconditionIsolated`, `withSerialExecutor` ×2
3. **Existing tests.** Every existing test was read to confirm what it asserts (see the "Existing" column below).

There are no public protocols in this target. The adapter conforms to `ArchonMemory.VectorIndex`, which ArchonMemory owns.

## API coverage matrix

The "New" column lists tests in `ProximaVerificationTests.swift` by their function names. The "Existing" column cites existing tests by file and display-name prefix. Every cited test makes concrete `#expect` assertions on returned values, thrown errors, counts or bytes.

| # | Public API (symbol graph path) | Kind | Existing coverage | New coverage (ProximaVerificationTests) |
|---|---|---|---|---|
| 1 | `ProximaVectorIndexConfiguration` | struct | Coverage: "Configuration and snapshot round-trip" | `configurationDefaults`, `configurationCodableKeys` |
| 2 | `.maximumConnections` | property / config option | Coverage: "Init rejects bad dimension and config boundaries" | `configurationDefaults` (16), `configurationMessages` (<2 is rejected) |
| 3 | `.constructionSearchWidth` | property / config option | Coverage: init boundaries | `configurationDefaults` (200), `configurationMessages` (< maximumConnections is rejected) |
| 4 | `.querySearchWidth` | property / config option | Coverage: init boundaries | `configurationDefaults` (100), `configurationMessages` (0 is rejected) |
| 5 | `.levelSeed` | property / config option | — | `configurationDefaults` (42), `configurationCodableKeys` (nil round-trip), `seededDeterminism` |
| 6 | `.init(maximumConnections:constructionSearchWidth:querySearchWidth:levelSeed:)` | init | Adapter: "rejects invalid dimensions and configuration" | `configurationDefaults` |
| 7 | `.standard` | static property | — | `configurationDefaults` |
| 8 | `ProximaVectorIndexConfiguration.!=` | synthesized Equatable | — | `configurationDefaults` |
| 9 | `ProximaVectorIndexConfiguration.init(from:)` | synthesized Decodable | Coverage: Codable round-trip | `configurationCodableKeys` (decodes from literal JSON keys) |
| 10 | `ProximaVectorIndexError` | enum / error type | Coverage: "Error descriptions are present" | `errorDescriptions` |
| 11 | `.invalidDimension(_:)` | case | Adapter: invalid dimensions | `errorDescriptions`, `exposesConfiguration`/`configurationMessages`, `restoreOrRebuildFallbacks` |
| 12 | `.invalidConfiguration(_:)` | case | Adapter: invalid configuration | `configurationMessages` (exact message per field) |
| 13 | `.busy` | case | — | `errorDescriptions`, `concurrentRebuilds`, `upsertRacingRebuild`, `removeRacingRebuild` |
| 14 | `.candidateFailure(_:)` | case | — | `errorDescriptions` (exact text). Not provoked at runtime; see limitations |
| 15 | `.persistenceFailure(_:)` | case | Coverage: "Persist requires a file URL"; Scale: typed restore failures | `persistFailures`, `restoreInvalidSnapshotsAtomic` |
| 16 | `.recordLimitExceeded(maximum:actual:)` | case | Migration: "Ceiling breaches fail closed" | `rebuildCeilingBoundary`, `migrateCeilingBoundaries`, `restoreOrRebuildStandardCeiling` |
| 17 | `.snapshotBudgetExceeded(maximumBytes:actualBytes:)` | case | Migration: ceiling breaches | `persistCeilingBoundary`, `migrateCeilingBoundaries` |
| 18 | `.errorDescription` | property | Coverage: descriptions present | `errorDescriptions` (exact string for all 7 cases) |
| 19 | `.localizedDescription` / `.failureReason` / `.recoverySuggestion` / `.helpAnchor` | synthesized LocalizedError | — | `errorDescriptions` |
| 20 | `.isCancellation` (inherited from ArchonCore) | property | — | `errorDescriptions` (false for every case) |
| 21 | `ProximaVectorIndexError.!=` | synthesized Equatable | — | `errorDescriptions` (associated-value inequality) |
| 22 | `ProximaResourceCeiling` | struct | Migration tests | `resourceCeiling` |
| 23 | `.maxRecords` | property / config option | Migration: ceiling breaches | `resourceCeiling` (clamping to ≥0, mutation), `rebuildCeilingBoundary`, `migrateCeilingBoundaries` |
| 24 | `.maxSnapshotBytes` | property / config option | Migration: ceiling breaches | `resourceCeiling`, `persistCeilingBoundary`, `migrateCeilingBoundaries` |
| 25 | `.init(maxRecords:maxSnapshotBytes:)` | init | Migration tests | `resourceCeiling` (negative values clamp to 0) |
| 26 | `.standard` | static property | Scale: snapshot ceiling | `resourceCeiling` (20,000 / 16,777,216), `restoreOrRebuildStandardCeiling` |
| 27 | `ProximaResourceCeiling.!=`, `.init(from:)` | synthesized | — | `resourceCeiling` |
| 28 | `ProximaMigrationReport` | struct | Migration: report tests | `migrationReport` |
| 29 | `.indexed` / `.skipped` / `.bytes` | properties | Migration: "skips unindexable", "report bytes match" | `migrationReport`, `skippedRecordsExcludedFromCeiling`, `migrateEmptySource`, `migrateFromDurableStoreRespectsDeletion` |
| 30 | `.init(indexed:skipped:bytes:)` | init | — | `migrationReport` |
| 31 | `ProximaMigrationReport.!=`, `.init(from:)` | synthesized | — | `migrationReport` |
| 32 | `ProximaVectorIndexSnapshot` | struct | Coverage: Codable round-trip | `snapshotValue`, `persistedFormat` |
| 33 | `.dimension` / `.configuration` / `.records` | properties | Coverage: Codable round-trip | `snapshotValue`, `persistedFormat` |
| 34 | `.init(dimension:configuration:records:)` | init | Coverage: Codable round-trip | `snapshotValue`, `restoreInvalidSnapshotsAtomic` |
| 35 | `ProximaVectorIndexSnapshot.!=`, `.init(from:)` | synthesized | — | `snapshotValue`, `persistDeterministicBytes` |
| 36 | `ProximaVectorIndexAdapter` | actor (conforms to `VectorIndex`) | Adapter: "maps local HNSW results" | `existentialConformance` (driven only via `any VectorIndex`) |
| 37 | `.init(dimension:configuration:)` | init | Adapter: invalid dimension/config | `exposesConfiguration`, `configurationMessages`, `freshAdapterIsEmpty` |
| 38 | `.dimension` | nonisolated property | — | `exposesConfiguration` |
| 39 | `.configuration` | nonisolated property | — | `exposesConfiguration`, `restoreKeepsConfiguration` |
| 40 | `.count` | property | Coverage: upsert overwrite | `freshAdapterIsEmpty`, `removeHidesFromSearch`, every concurrency test |
| 41 | `.search(_:)` | method | Coverage: ordering, zero limit, empty allow-list, limit boundaries, clamp; Scale: filtered at scale; Migration: filtered recall | `similarityScale`, `tieBreak`, `zeroVector`, `limitBounds`, `allowListUnknownIDs`, `queryValidationOrder`, `searchDuringMutation` |
| 42 | `.upsert(id:vector:)` | method | Coverage: overwrite; Adapter: upsert and remove | `upsertReplacesVector`, `rejectedUpsertIsNoop`, `concurrentUpserts`, `upsertRacingRebuild` |
| 43 | `.remove(id:)` | method | Coverage: "Removing a missing ID returns false"; Scale: bulk churn | `removeHidesFromSearch`, `removeRacingRebuild` |
| 44 | `.rebuild(_:)` | method | Adapter: "preserves the previous index"; Coverage: empty, duplicate, cancellation | `rebuildReplaces`, `rebuildInvalidVectorsAtomic`, `concurrentRebuilds` |
| 45 | `.rebuild(_:ceiling:)` | method | Migration: ceiling breaches | `rebuildCeilingBoundary` (exact max accepted, max+1 rejected, index unchanged) |
| 46 | `.persist(to:)` | method | Adapter: persists and restores; Scale: crash recovery | `persistedFormat`, `persistDeterministicBytes`, `persistCreatesDirectoriesAndOverwrites`, `persistFailures` |
| 47 | `.persist(to:ceiling:)` | method | Migration: report bytes match | `persistCeilingBoundary` (exact size writes; one byte less refuses and keeps the existing file) |
| 48 | `.restore(from:)` | method | Scale: crash recovery, typed failures; Coverage: restore checks dimension | `restoreReplaces`, `restoreKeepsConfiguration`, `restoreInvalidSnapshotsAtomic` |
| 49 | `.migrate(from:ceiling:)` | method | Migration: 500-record recall, skip, ceilings, cancellation | `migrateCeilingBoundaries`, `skippedRecordsExcludedFromCeiling`, `migrateEmptySource`, `migrateFailuresKeepOldIndex`, `migrateFromDurableStoreRespectsDeletion`, `migratePreCancelled` |
| 50 | `.restoreOrRebuild(snapshot:fallback:)` | method | Migration: healthy and corrupt snapshot recovery | `restoreOrRebuildFallbacks`, `restoreOrRebuildStandardCeiling`, `restoreOrRebuildPropagates` |
| 51 | `assertIsolated` / `assumeIsolated` / `preconditionIsolated` / `withSerialExecutor` ×2 | synthesized actor runtime | — | **Not covered.** These come from the Swift actor runtime, not this product |

**Counts:**

- 65 symbols inventoried in the symbol graph.
- 60 covered by behavior-asserting tests: all 45 source-declared symbols and 15 of the 20 synthesized or inherited symbols.
- 5 not covered: the actor-runtime helpers.

## Tests added

There are 45 new `@Test` functions in `Tests/ArchonMemoryProximaTests/ProximaVerificationTests.swift`, organized into 7 suites:

| Suite | Tests |
|---|---|
| `Proxima Verification: value types` | `configurationDefaults`, `configurationCodableKeys`, `resourceCeiling`, `migrationReport`, `snapshotValue`, `errorDescriptions` |
| `Proxima Verification: initialization` | `exposesConfiguration`, `configurationMessages`, `freshAdapterIsEmpty`, `existentialConformance` |
| `Proxima Verification: search semantics` | `similarityScale`, `tieBreak`, `zeroVector`, `limitBounds`, `allowListUnknownIDs`, `queryValidationOrder` |
| `Proxima Verification: mutation and rebuild` | `upsertReplacesVector`, `rejectedUpsertIsNoop`, `removeHidesFromSearch`, `rebuildReplaces`, `rebuildInvalidVectorsAtomic`, `rebuildCeilingBoundary`, `seededDeterminism` |
| `Proxima Verification: persistence` | `persistedFormat`, `persistDeterministicBytes`, `persistCreatesDirectoriesAndOverwrites`, `persistCeilingBoundary`, `persistFailures`, `restoreReplaces`, `restoreKeepsConfiguration`, `restoreInvalidSnapshotsAtomic` |
| `Proxima Verification: migration and recovery` | `migrateCeilingBoundaries`, `skippedRecordsExcludedFromCeiling`, `migrateEmptySource`, `migrateFailuresKeepOldIndex`, `migrateFromDurableStoreRespectsDeletion`, `restoreOrRebuildFallbacks`, `restoreOrRebuildStandardCeiling`, `restoreOrRebuildPropagates`, `migratePreCancelled` |
| `Proxima Verification: concurrency` | `concurrentUpserts`, `concurrentRebuilds`, `upsertRacingRebuild`, `removeRacingRebuild`, `searchDuringMutation` |

**Test doubles.** There are only two, `VerificationSource` and `FailingSource`. Both stand in for the external durable store behind the `VectorIndexRebuildSource` protocol. The adapter always runs against the real ProximaKit `HNSWIndex`. File I/O uses real temporary files.

**Cross-product integration.** `migrateFromDurableStoreRespectsDeletion` runs against a real ArchonMemory `LocalVectorStore`, an in-memory GRDB database. It checks that soft-deleted rows, rows without an embedding, and rows with the wrong dimension never reach the index.

## Edge cases proven

**Similarity and ordering**

- Identical vectors score 1, orthogonal vectors 0 and opposite vectors −1.
- Zero-magnitude vectors are accepted and score 0.
- Equal similarities are ordered by ascending UUID string.

**Query validation and limits**

- Query validation order holds: an empty vector, a dimension mismatch or a non-finite value is rejected even when the limit is 0 or invalid.
- Limits of 0 and 500 are accepted. Limits of 501, −1 and `Int.max` are rejected.
- A limit larger than the corpus returns every record.
- An allow-list of unknown IDs never broadens the results.

**Ceilings and budgets**

- The record ceiling accepts exactly `maxRecords` and rejects `maxRecords + 1` in both `rebuild(_:ceiling:)` and `migrate`.
- Skipped records do not count against the record ceiling.
- The snapshot byte budget accepts the exact encoded size and rejects one byte less. A refused write leaves the existing file byte-for-byte unchanged.
- `restoreOrRebuild` enforces `ProximaResourceCeiling.standard` (20,001 records are rejected).

**Atomicity**

- A rejected upsert, rebuild, migrate or restore leaves count and search results unchanged. The previous index keeps serving.

**Persistence**

- Persisted JSON decodes as a `ProximaVectorIndexSnapshot` with records sorted by UUID string.
- Snapshot content and byte size do not depend on insertion order.
- `persist` creates intermediate directories and overwrites existing snapshots.
- A non-file URL and an unwritable path both throw typed `persistenceFailure`.
- `restore` keeps the adapter's own configuration, not the snapshot's. It wraps malformed, duplicate or wrong-dimension snapshots in `persistenceFailure`.

**Determinism and cancellation**

- With `levelSeed` set, two instances return identical rankings.
- Pre-cancelled `migrate` and `restoreOrRebuild` throw `CancellationError` without mutating the index.

**Concurrency**

- 200 concurrent upserts all land and are all searchable.
- Of two concurrent rebuilds, at least one succeeds, any loser fails with `.busy`, and the index serves exactly one corpus.
- Searches running concurrently with mutations always return valid, sorted results.
- `count` stays equal to the number of searchable IDs after an upsert or remove races a rebuild (20 trials each).

## Bug fixed

### Mutation racing a rebuild desynchronized `count` from search

- **Where:** `Sources/ArchonMemoryProxima/ProximaVectorIndexAdapter.swift`, in `upsert(id:vector:)` and `remove(id:)`.
- **Reproducing tests:** `ProximaConcurrencyVerificationTests.upsertRacingRebuild` and `.removeRacingRebuild`.
  - Rebuild a 50-record index.
  - Start an `upsert` (or `remove`) in a task, then `Task.yield()`.
  - Rebuild again, to `[]` for the upsert case or `[target]` for the remove case.
  - Assert that `count` equals the number of IDs reachable through `search` with an allow-list.
- **Expected:** a mutation either lands in the serving index or fails with a typed error. `count` always equals the number of searchable records.
- **Actual, before the fix:**
  - **Temporary probe:** 20 of 20 trials ended with `count == 1` and 0 search hits.
  - **Permanent tests on unfixed source:** both tests failed with `Expectation failed: await index.count == reachable`, at `ProximaVerificationTests.swift:900` (upsert) and `:926` (remove). The run summary was `✘ Test run with 81 tests in 12 suites failed after 5.824 seconds with 2 issues.`
- **Root cause:**
  1. Inside the actor, `upsert` and `remove` await `HNSWIndex.add` or `HNSWIndex.remove`. ProximaKit's index is a separate actor, so this is a suspension point.
  2. While the mutation is suspended, `rebuild` can swap in a replacement `index` and reset `records`.
  3. When the mutation resumes, it updates `records` for a write that landed in the retired index.
  4. The result is ghost IDs that `count` reports but `search` cannot find (upsert). Or IDs that search still serves but `count` and snapshots omit (remove).
- **Fix (minimal):**
  - Add a private `generation` counter, incremented when `rebuild` swaps the index.
  - `upsert` and `remove` record the generation before awaiting. If it changed, they throw `ProximaVectorIndexError.busy` and do not touch `records`.
  - `upsert` now also updates `records` only after `index.add` succeeds, outside the `do`/`catch` that maps ProximaKit errors.
  - Public API and error surface are unchanged. `.busy` already meant "a rebuild is in progress".

## Commands and evidence

All commands ran in this session from `/Users/devin/repos/ArchonKit` with `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer`.

| Command | Result |
|---|---|
| `swift build --target ArchonMemoryProxima` | `Build complete!` (exit 0) |
| `swift build --target ArchonMemoryProximaTests` | `Build complete!` (exit 0). The only warning is the pre-existing package-level "unhandled file" warning for `archonkit` |
| `xcrun xctest .build/out/Products/Debug/ArchonMemoryProximaTests.xctest` | **Cannot run on this host** (exit 83): `Symbol not found: _$s10AppIntents0A6IntentP23allowedExecutionTargetsAA0ceF0VvgZTq … (built for macOS 27.0 which is newer than running OS)` |
| iOS 27 simulator run (see below), fixed source | `✔ Test run with 81 tests in 12 suites passed after 5.714 seconds.` / `** TEST SUCCEEDED **`: 80 passed, 1 skipped by its gate (see limitations) |
| Same simulator run with the source fix reverted | `✘ Test run with 81 tests in 12 suites failed after 5.824 seconds with 2 issues.` The only failures were `upsertRacingRebuild` and `removeRacingRebuild` |

### Simulator harness

The host is macOS 26.6.2 and cannot load macOS-27 test bundles. The most complete runnable option was therefore the iOS 27.0 simulator (iPhone 17, `E0224A22-F874-4B8C-83FB-EB084492C493`).

- **Setup:** an uncommitted scratch package declares only this product's dependency closure (`ArchonCore`, `ArchonContext`, `ArchonMemory`, `ArchonMemoryProxima`, GRDB, ProximaKit at `9074a52e28baa4fb3abbb971bbc4b43ad8a24a65`).
- **Same code:** it symlinks the repository's `Sources/*` and `Tests/ArchonMemoryProximaTests` directories, so the compiled sources and tests are identical to this branch.
- **Why the scratch package:** the root package's iOS closure pulls in unrelated products.

```
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer \
  xcodebuild test -skipMacroValidation -scheme ProximaScratch \
  -destination 'platform=iOS Simulator,id=E0224A22-F874-4B8C-83FB-EB084492C493' \
  -derivedDataPath <scratch>/dd -only-testing:ArchonMemoryProximaTests
```

## Unavoidable limitations

- **No macOS run.** The macOS 27-built `.xctest` cannot load on the macOS 26.6.2 host because AppIntents is missing a symbol. All runtime evidence comes from the iOS 27 simulator. The product contains no platform-conditional code, so the same contract applies on macOS and visionOS. That claim is inferred from source, not observed at runtime.
- **Benchmark not run.** `ProximaLatencyTests.testVectorSearchLatencyBudget` (10k × 384, 20 ms budget) is gated by `ARCHON_ENABLE_BENCHMARKS=1` and was skipped. A simulator is not meaningful evidence for an on-device latency budget, which remains a device gate.
- **`candidateFailure` not provoked.** `.candidateFailure` is raised only when ProximaKit's `HNSWIndex.add` or `HNSWIndex(...)` throws after the adapter's own validation. Validation already rejects dimension and finiteness problems, so no input reachable through the public API makes ProximaKit throw. Only its exact description and equality are verified. Forcing it would require mocking the system under test.
- **Actor runtime helpers not tested.** The 5 synthesized actor-runtime helpers belong to the Swift runtime and were not tested.
- **Byte-identical snapshots are not guaranteed.** `JSONEncoder` does not use `.sortedKeys`, so object key order can differ between two `persist` calls. This was observed on the simulator. Records are always sorted and the byte size is identical, so ceilings behave deterministically. No documented contract promises byte-identical files, so this is recorded rather than "fixed". `persistDeterministicBytes` asserts decoded equality and equal size.
- **No permission, entitlement or hardware APIs exist in this target.** No platform-bound skips were needed.
