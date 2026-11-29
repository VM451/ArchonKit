# ArchonAutomation verification

Branch `devin/verification-archonautomation-4b24fe25`, based on `4b24fe25ff85d85d7c2a944bd361dc5407a48301`.
Host: macOS 26.6.2 VM, Xcode 27.0 RC (Apple Swift 6.4). All evidence below came from this session.

## Purpose

`ArchonAutomation` is a durable, host-driven job scheduler. Hosts register named `AutomationActionHandler`s and schedule
`AutomationJob`s whose `AutomationTrigger` is one of: one-shot date, repeating interval, file modification, or a host-emitted
external event. `AutomationScheduler` evaluates triggers (`processDueJobs`, `emitEvent`, or its own polling loop), runs handlers,
persists job state through an `AutomationStore` (`FileAutomationStore` atomic JSON snapshots or `InMemoryAutomationStore`), and
records `AutomationRun` audit entries. It has no OS background-execution integration: hosts restart the scheduler and missed
durable jobs recover.

The target depends on `ArchonCore` in `Package.swift` but imports only `Foundation`; no ArchonCore API is used.

## Inventory method

1. `swift build --target ArchonAutomation`, then
   `xcrun swift-symbolgraph-extract -module-name ArchonAutomation -I .build/out/Products/Debug -target arm64-apple-macosx27.0 -sdk $(xcrun --show-sdk-path) -minimum-access-level public`
   (the module's minimum deployment target is macOS 27, so `-target ...macosx26.0` fails to load it).
2. Cross-checked by reading every `public` declaration in `Sources/ArchonAutomation/*.swift` (3 files).

Result: **138 public symbols** = 94 declared in source + 29 synthesized conformance members / protocol defaults
(`Equatable.!=`, `Hashable`, `Codable`, `RawRepresentable`, `LocalizedError` defaults) + 15 inherited `Actor` runtime helpers
(`assertIsolated`, `assumeIsolated`, `preconditionIsolated`, `withSerialExecutor` x2 on each of the 3 actors).

**Covered: 123 / 138.** The 15 `Actor` helpers are Swift runtime API, not product behavior, and are excluded. Every declared
and synthesized product symbol is mapped to at least one test that asserts observable behavior.

Configuration options: `AutomationJob.maximumPayloadBytes` (256 KiB, inclusive), `FileAutomationStore(maximumStoredRuns:)`
(default 5000, floor 100), `AutomationScheduler(pollInterval:)` (default 5 s, floor 0.05 s), handler output cap (64 KiB, private),
file names `automation-jobs.json` / `automation-runs.json`.

## Commands and results

```
export DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer
swift build --target ArchonAutomation          # Build complete!
swift build --target ArchonAutomationTests     # Build complete!
xcrun xctest .build/out/Products/Debug/ArchonAutomationTests.xctest
swift Tools/verify-product-scope.swift          # exit 0
git diff --check                                # clean
```

| Run | Result |
|---|---|
| Baseline at `4b24fe2` (existing tests only) | 13 / 13 passed |
| New tests against unfixed source | `invalidTriggersThrow` failed (1 issue), `jobValidationPayloadShape` failed (7 issues), `tinyIntervalDoesNotHang` never returned; run killed by a 120 s alarm (exit 142) |
| Final, after fixes, 3 consecutive runs | `Test run with 65 tests in 4 suites passed` (4.27 s, 3.22 s, 3.37 s) |

The whole `ArchonAutomationTests` bundle runs directly via `xcrun xctest`; it needs no macOS-27-only framework, so no test was
skipped. Full `swift test` and the iOS-simulator run were not used (see Limitations).

## Bugs fixed

1. **Repeating job hangs the scheduler actor** (`AutomationScheduler.nextRepeatingDate`).
   Reproduction: `AutomationSchedulerVerificationTests.tinyIntervalDoesNotHang`: `repeating(every: 1e-9, startingAt: now - 3600)`
   plus `repeating(every: 1, startingAt: 1970)`, then `processDueJobs(now:)`.
   Expected: one run each and a `nextRunAt` after `now`. Actual: the loop added `interval` one step at a time; `1e-9` is below
   `Date`'s resolution so `next` never changed (infinite loop), and a 1970 start with a 1 s interval needs about 1.8e9 iterations.
   The test never finished. Fix: compute the next slot arithmetically (`floor(elapsed / interval) + 1`), keeping the original
   cadence, and fall back to `now.nextUp` when the interval cannot advance past `now`.
2. **Infinite repeating interval accepted** (`AutomationTrigger.validated`).
   Reproduction: `AutomationModelVerificationTests.invalidTriggersThrow` (`repeating(every: .infinity)`); also
   `AutomationSchedulerVerificationTests.infiniteIntervalRejectedBeforePersistence`.
   Expected: `invalidJob("repeating trigger requires a positive interval")`. Actual: validation returned the trigger
   (`interval: Optional(inf)`). Fix: require `interval.isFinite`.
3. **Malformed payload throws `NSError` instead of `AutomationError`** (`AutomationJob.validated`).
   Reproduction: `AutomationModelVerificationTests.jobValidationPayloadShape` with `"null"`, `"1"`, `"\"text\""`, `"{"`, `""`,
   `"not json"`, `{"a":}`.
   Expected: `AutomationError.invalidJob("payloadJSON must be a valid JSON object")`, as already thrown for `[]`. Actual:
   `NSCocoaErrorDomain Code=3840` leaked out, so callers matching on `AutomationError` missed it. Fix: `try?` around
   `JSONSerialization.jsonObject` so every parse failure maps to the documented error.

Also changed `guard var current` to `guard let current` in `processFileTriggers` to remove the only compiler warning in the target.

## Edge cases proven

- Validation: empty/whitespace `name` and `actionKey`; zero, negative, NaN, infinite intervals; empty path/event name; decoded
  triggers missing `date`; unknown trigger kind / status raw values fail decoding; payload exactly 262,144 bytes accepted, one more rejected.
- Scheduling: `nextRunAt` derived from `trigger.date` for once/repeating, `nil` for file/event, explicit values preserved; invalid
  jobs never persisted; a failing store or a corrupt durable file makes `schedule` throw and leaves the file untouched.
- Execution: due jobs run in `nextRunAt` order; future and paused jobs do not run; missing handler and thrown errors mark one-shot jobs
  `failed` with `lastError`, while repeating jobs stay active; repeating cadence skips missed slots (T0+120 gives T0+150, then 180, 210);
  `CancellationError` records a `cancelled` run and keeps the job due; output over 64 KiB is truncated with `\n[output truncated]`,
  exactly 64 KiB is kept.
- Lifecycle: pause/resume/cancel/delete; cancel clears `nextRunAt`; resuming a cancelled one-shot reschedules it from `trigger.date`;
  mutating unknown ids is a silent no-op; delete, cancel, pause, or replace during a running handler is not overwritten by completion.
- Concurrency: concurrent schedules and mixed pause/cancel/delete over 40 jobs keep memory and store consistent; re-entrant
  `processDueJobs` and concurrent `emitEvent` do not duplicate an in-flight job; 50 concurrent `FileAutomationStore.appendRun` calls are all kept.
- Polling loop: `start` is idempotent, `stop` halts processing, restart resumes, `pollInterval: 0` is clamped and still processes.
- Events: only active jobs with an exact, case-sensitive name match run, in `createdAt` order, with reason `event:<name>`.
- File triggers: the first tick records a baseline without firing; a persisted baseline that matches does not fire, a stale one fires;
  creation, modification, and deletion (`"missing"`) fire once each; paused file jobs neither fire nor capture a baseline.
- Durability: a job scheduled through `FileAutomationStore` is recovered and run by a new scheduler, and a third scheduler sees
  `completed`, `runCount == 1`, and the run output; if completion persistence fails the job stays due with no run recorded and runs
  again once the store recovers (at-least-once semantics).
- Stores: run queries filter by job, sort newest first, return empty for `limit <= 0`; file retention keeps the newest runs with a
  floor of 100 (`maximumStoredRuns: 1` keeps 100); second-precision and non-UTC ISO-8601 timestamps decode; corrupt JSON or
  dates throw `DecodingError`; init throws when the directory path is a regular file.

## Behavior observations (documented by tests, not changed)

- A run started before its job was deleted, cancelled, or paused is still appended to the run log after the side effect completes
  (`deleteSurvivesRunningExecution`), but the job state is not modified.
- `emitEvent(named:at:)`'s `at` only feeds repeating-date math, which external-event jobs never use; run and job timestamps are
  wall-clock (`emitEventAtDoesNotBackdate`).
- `processDueJobs(now:)` uses `now` for due evaluation and cadence, but `AutomationRun.startedAt` and `lastRunAt` use wall-clock `Date()`.
- `cancelJob` does not interrupt a handler that is already running; only `stop()` cancels the polling loop task.
- If the scheduler is released without `stop()`, the polling task holds it weakly and keeps sleeping/looping as a no-op until
  cancelled. This is not observable through the public API, so it was not changed.

## Limitations

- No platform, permission, or hardware-bound API exists in this target. File triggers use real temp-directory files; there is no
  FSEvents integration, so detection depends on modification timestamps at tick time.
- OS background launch (BGTaskScheduler and similar) is out of scope by design: the module only exposes `processDueJobs` for hosts to call.
- Test doubles: `ToggleFailingAutomationStore`, `FailingSaveAutomationStore`, `SlowSaveAutomationStore`, and `RecordingAutomationStore`
  replace only the persistence boundary to inject I/O failures/latency. The scheduler, handlers, and both shipped stores are exercised for real.
- No cross-product integration test: `ArchonAutomationTests` depends only on `ArchonAutomation`, the module uses no other
  product's API, and `Package.swift` was out of scope.
- The `pollInterval` floor value (0.05 s) is private timing; tests prove the loop still works at 0, not the exact sleep.
- Full `swift test` was not run (host is macOS 26, other bundles need macOS 27). The iOS-simulator run from the blueprint needs a
  scratch package copy and was not run; nothing in this target is platform-conditional.

## Tests

65 tests in 4 suites (13 existing + 52 added).

**ArchonAutomationTests.swift** (13 tests)

- `runsDueOneShotJob` — Runs a due one-shot job and persists completion
- `advancesRepeatingJob` — Repeating jobs recover missed runs once and schedule the future
- `fileStoreRoundTrips` — File automation store round-trips jobs and runs
- `fileTrigger` — File trigger establishes a baseline then fires after modification
- `fileCreationTrigger` — File trigger fires when a missing watched file is created
- `completionPersistsBeforeRunRecord` — Completion is persisted before its run record
- `failedScheduleDoesNotActivateJob` — Failed schedule persistence does not activate the in-memory job
- `replacementSurvivesRunningExecution` — Replacing a running job is not overwritten by the old execution
- `pauseSurvivesRunningExecution` — Pausing a running job is not overwritten by completion
- `stoppedSchedulerLeavesJobRecoverable` — Stopping the scheduler leaves interrupted durable jobs recoverable
- `concurrentSchedulesPreserveEveryJob` — Concurrent schedules preserve every job
- `concurrentExternalEventsAreSingleFlight` — Concurrent external events do not duplicate an in-flight job
- `externalEvent` — External events activate matching jobs

**AutomationModelVerificationTests.swift** (13 tests)

- `errorDescriptionsAndEquality` — AutomationError cases expose exact descriptions and equality
- `enumRawValues` — Enum raw values are stable persisted identifiers
- `triggerFactories` — Trigger factories populate only their own fields
- `validTriggersValidate` — Valid triggers validate to themselves
- `invalidTriggersThrow` — Invalid triggers throw invalidJob with specific reasons
- `triggerCodableRoundTrip` — Trigger Codable round-trips every kind
- `jobDefaults` — AutomationJob init applies documented defaults
- `jobExplicitFieldsCodable` — AutomationJob init stores every explicit field and round-trips through Codable
- `jobValidationIdentity` — AutomationJob.validated accepts valid jobs and rejects empty identity fields
- `jobValidationPayloadShape` — AutomationJob.validated rejects every non-object payload with invalidJob
- `jobValidationPayloadLimit` — AutomationJob payload limit is inclusive at 256 KiB
- `runFieldsAndCodable` — AutomationRun init stores fields, defaults, and round-trips through Codable
- `closureHandler` — ClosureAutomationHandler forwards the job and propagates results and errors

**AutomationSchedulerVerificationTests.swift** (29 tests)

- `scheduleRejectsInvalidJob` — schedule rejects invalid jobs without persisting anything
- `scheduleDerivesNextRun` — schedule derives nextRunAt per trigger kind and preserves explicit values
- `queries` — job(id:) returns nil for unknown ids and allJobs sorts by createdAt
- `unknownJobMutationsAreNoOps` — Mutating unknown job ids is a silent no-op
- `futureAndPausedJobs` — Future and paused jobs do not run; resume makes a due paused job run
- `dueJobsRunInOrder` — Due jobs execute in nextRunAt order and record schedule runs with output
- `missingHandlerFailsJob` — Missing handlers fail one-shot jobs with a recorded error
- `handlerErrors` — Handler errors fail one-shot jobs but keep repeating jobs active and advanced
- `repeatingCadence` — Repeating jobs advance on the original cadence, skipping missed slots
- `tinyIntervalDoesNotHang` — Repeating jobs with sub-resolution intervals and old start dates do not hang
- `outputTruncation` — Handler output above 64 KiB is truncated with a marker; 64 KiB exactly is kept
- `handlerCancellation` — A handler throwing CancellationError records a cancelled run and keeps the job due
- `cancelAndResume` — cancelJob clears nextRunAt and prevents execution; resume reschedules from the trigger
- `deleteRemovesJob` — deleteJob removes the job from memory and the durable store
- `deleteSurvivesRunningExecution` — Deleting a running job is not undone by its completion; the run is still audited
- `cancelSurvivesRunningExecution` — Cancelling a running job is not overwritten by its completion
- `reentrantProcessingIsSingleFlight` — Re-entrant processDueJobs returns immediately without duplicating work
- `startStopRestart` — start is idempotent, stop halts polling, and restart resumes processing
- `runQueries` — runs(jobID:limit:) defaults to 100, filters by job, and honours explicit limits
- `emitEventMatching` — emitEvent runs only active jobs whose event name matches, in createdAt order
- `emitEventAtDoesNotBackdate` — emitEvent's at: date does not backdate run or job timestamps
- `zeroPollIntervalIsClamped` — A zero poll interval is clamped so the polling loop still processes jobs
- `fileTriggerBaselineAndDeletion` — File trigger honours a persisted baseline and fires on deletion
- `pausedFileTrigger` — Paused file triggers neither fire nor capture a baseline
- `durableRecoveryAcrossSchedulers` — Jobs scheduled through a FileAutomationStore recover and run in a new scheduler
- `corruptStoreBlocksScheduling` — A corrupt durable store blocks scheduling instead of overwriting it
- `completionPersistenceFailureKeepsJobDue` — Completion persistence failure keeps the job due and records no run
- `infiniteIntervalRejectedBeforePersistence` — Infinite repeating intervals are rejected before reaching the durable store
- `concurrentMixedMutations` — Concurrent mixed mutations keep memory and durable store consistent

**AutomationStoreVerificationTests.swift** (10 tests)

- `inMemoryJobs` — InMemoryAutomationStore starts empty, sorts jobs by id, and replaces snapshots
- `inMemoryRuns` — InMemoryAutomationStore filters, orders newest first, and bounds run queries
- `fileStoreEmpty` — FileAutomationStore creates nested directories and starts empty
- `fileStoreInitFailsOnFilePath` — FileAutomationStore init throws when the directory path is a regular file
- `fileStorePersistsAllJobFields` — FileAutomationStore persists every job field, sorted by id, in automation-jobs.json
- `fileStoreRunQueries` — FileAutomationStore run queries filter, order newest first, and bound the limit
- `fileStoreRetention` — FileAutomationStore retention keeps the newest runs and clamps the floor to 100
- `fileStoreConcurrentAppends` — FileAutomationStore serializes concurrent run appends without losing records
- `fileStoreDecodingEdges` — FileAutomationStore decodes second-precision timestamps and rejects corrupt files
- `storeExistential` — FileAutomationStore is usable through the AutomationStore existential

## API coverage matrix

| Symbol | Kind | Origin | Tests |
|---|---|---|---|
| `AutomationActionHandler` | protocol | source | `AutomationModelVerificationTests.closureHandler` |
| `AutomationActionHandler.perform(job:)` | method | source | `AutomationModelVerificationTests.closureHandler` |
| `AutomationError` | enum | source | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.!=(_:_:)` | func.op | synthesized / protocol default | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.errorDescription` | property | source | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.failureReason` | property | synthesized / protocol default | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.helpAnchor` | property | synthesized / protocol default | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.invalidJob(_:)` | enum.case | source | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.localizedDescription` | property | synthesized / protocol default | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.missingHandler(_:)` | enum.case | source | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.recoverySuggestion` | property | synthesized / protocol default | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationError.storeUnavailable(_:)` | enum.case | source | `AutomationModelVerificationTests.errorDescriptionsAndEquality`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationJob` | struct | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.!=(_:_:)` | func.op | synthesized / protocol default | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.actionKey` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.createdAt` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.id` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.init(from:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.init(id:name:actionKey:payloadJSON:trigger:status:nextRunAt:createdAt:updatedAt:lastRunAt:runCount:lastError:triggerState:)` | init | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.lastError` | property | source | `AutomationSchedulerVerificationTests.missingHandlerFailsJob`, `AutomationSchedulerVerificationTests.handlerErrors`, `AutomationSchedulerVerificationTests.handlerCancellation` |
| `AutomationJob.lastRunAt` | property | source | `AutomationSchedulerVerificationTests.missingHandlerFailsJob`, `AutomationSchedulerVerificationTests.emitEventAtDoesNotBackdate` |
| `AutomationJob.maximumPayloadBytes` | type.property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobValidationPayloadLimit` |
| `AutomationJob.name` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.nextRunAt` | property | source | `AutomationSchedulerVerificationTests.scheduleDerivesNextRun`, `AutomationSchedulerVerificationTests.repeatingCadence`, `AutomationSchedulerVerificationTests.tinyIntervalDoesNotHang` |
| `AutomationJob.payloadJSON` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.runCount` | property | source | `AutomationSchedulerVerificationTests.repeatingCadence`, `AutomationSchedulerVerificationTests.runQueries`, `AutomationSchedulerVerificationTests.completionPersistenceFailureKeepsJobDue` |
| `AutomationJob.status` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.trigger` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.triggerState` | property | source | `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationSchedulerVerificationTests.fileTriggerBaselineAndDeletion`, `AutomationSchedulerVerificationTests.pausedFileTrigger` |
| `AutomationJob.updatedAt` | property | source | `AutomationModelVerificationTests.jobDefaults`, `AutomationModelVerificationTests.jobExplicitFieldsCodable`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields` |
| `AutomationJob.validated()` | method | source | `AutomationModelVerificationTests.jobValidationIdentity`, `AutomationModelVerificationTests.jobValidationPayloadShape`, `AutomationModelVerificationTests.jobValidationPayloadLimit`, `AutomationSchedulerVerificationTests.scheduleRejectsInvalidJob` |
| `AutomationJobStatus` | enum | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.!=(_:_:)` | func.op | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.active` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.cancelled` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.completed` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.encode(to:)` | method | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.failed` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.hash(into:)` | method | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.hashValue` | property | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.init(from:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.init(rawValue:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationJobStatus.paused` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.futureAndPausedJobs` |
| `AutomationRun` | struct | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.!=(_:_:)` | func.op | synthesized / protocol default | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.error` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.finishedAt` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.id` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.init(from:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.init(id:jobID:startedAt:finishedAt:status:reason:output:error:)` | init | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.jobID` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.output` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.reason` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.startedAt` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRun.status` | property | source | `AutomationModelVerificationTests.runFieldsAndCodable`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.outputTruncation` |
| `AutomationRunStatus` | enum | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.!=(_:_:)` | func.op | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.cancelled` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.encode(to:)` | method | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.failed` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.hash(into:)` | method | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.hashValue` | property | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.init(from:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.init(rawValue:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationRunStatus.succeeded` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationSchedulerVerificationTests.handlerCancellation`, `AutomationSchedulerVerificationTests.missingHandlerFailsJob` |
| `AutomationScheduler` | class | source | `AutomationSchedulerVerificationTests.*`, `ArchonAutomationTests.*` |
| `AutomationScheduler.allJobs()` | method | source | `AutomationSchedulerVerificationTests.queries`, `AutomationSchedulerVerificationTests.concurrentMixedMutations` |
| `AutomationScheduler.assertIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `AutomationScheduler.assumeIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `AutomationScheduler.cancelJob(id:)` | method | source | `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.cancelSurvivesRunningExecution`, `AutomationSchedulerVerificationTests.unknownJobMutationsAreNoOps` |
| `AutomationScheduler.deleteJob(id:)` | method | source | `AutomationSchedulerVerificationTests.deleteRemovesJob`, `AutomationSchedulerVerificationTests.deleteSurvivesRunningExecution`, `AutomationSchedulerVerificationTests.unknownJobMutationsAreNoOps` |
| `AutomationScheduler.emitEvent(named:at:)` | method | source | `AutomationSchedulerVerificationTests.emitEventMatching`, `AutomationSchedulerVerificationTests.emitEventAtDoesNotBackdate`, `ArchonAutomationTests.concurrentExternalEventsAreSingleFlight` |
| `AutomationScheduler.init(store:handlers:pollInterval:)` | init | source | `AutomationSchedulerVerificationTests.zeroPollIntervalIsClamped`, `AutomationSchedulerVerificationTests.startStopRestart` |
| `AutomationScheduler.job(id:)` | method | source | `AutomationSchedulerVerificationTests.queries`, `AutomationSchedulerVerificationTests.scheduleDerivesNextRun` |
| `AutomationScheduler.pauseJob(id:)` | method | source | `AutomationSchedulerVerificationTests.futureAndPausedJobs`, `AutomationSchedulerVerificationTests.unknownJobMutationsAreNoOps`, `ArchonAutomationTests.pauseSurvivesRunningExecution` |
| `AutomationScheduler.preconditionIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `AutomationScheduler.processDueJobs(now:)` | method | source | `AutomationSchedulerVerificationTests.dueJobsRunInOrder`, `AutomationSchedulerVerificationTests.repeatingCadence`, `AutomationSchedulerVerificationTests.tinyIntervalDoesNotHang`, `AutomationSchedulerVerificationTests.reentrantProcessingIsSingleFlight`, `AutomationSchedulerVerificationTests.fileTriggerBaselineAndDeletion`, `ArchonAutomationTests.fileTrigger` |
| `AutomationScheduler.resumeJob(id:)` | method | source | `AutomationSchedulerVerificationTests.futureAndPausedJobs`, `AutomationSchedulerVerificationTests.cancelAndResume`, `AutomationSchedulerVerificationTests.unknownJobMutationsAreNoOps` |
| `AutomationScheduler.runs(jobID:limit:)` | method | source | `AutomationSchedulerVerificationTests.runQueries` |
| `AutomationScheduler.schedule(_:)` | method | source | `AutomationSchedulerVerificationTests.scheduleRejectsInvalidJob`, `AutomationSchedulerVerificationTests.scheduleDerivesNextRun`, `AutomationSchedulerVerificationTests.corruptStoreBlocksScheduling`, `ArchonAutomationTests.concurrentSchedulesPreserveEveryJob`, `ArchonAutomationTests.replacementSurvivesRunningExecution` |
| `AutomationScheduler.start()` | method | source | `AutomationSchedulerVerificationTests.startStopRestart`, `AutomationSchedulerVerificationTests.zeroPollIntervalIsClamped`, `ArchonAutomationTests.stoppedSchedulerLeavesJobRecoverable` |
| `AutomationScheduler.stop()` | method | source | `AutomationSchedulerVerificationTests.startStopRestart`, `ArchonAutomationTests.stoppedSchedulerLeavesJobRecoverable` |
| `AutomationScheduler.withSerialExecutor(_:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `AutomationScheduler.withSerialExecutor(_:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `AutomationStore` | protocol | source | `AutomationStoreVerificationTests.storeExistential`, `AutomationSchedulerVerificationTests.completionPersistenceFailureKeepsJobDue` |
| `AutomationStore.appendRun(_:)` | method | source | `AutomationStoreVerificationTests.storeExistential`, `AutomationSchedulerVerificationTests.completionPersistenceFailureKeepsJobDue` |
| `AutomationStore.loadJobs()` | method | source | `AutomationStoreVerificationTests.storeExistential`, `AutomationSchedulerVerificationTests.completionPersistenceFailureKeepsJobDue` |
| `AutomationStore.loadRuns(jobID:limit:)` | method | source | `AutomationStoreVerificationTests.storeExistential`, `AutomationSchedulerVerificationTests.completionPersistenceFailureKeepsJobDue` |
| `AutomationStore.saveJobs(_:)` | method | source | `AutomationStoreVerificationTests.storeExistential`, `AutomationSchedulerVerificationTests.completionPersistenceFailureKeepsJobDue` |
| `AutomationTrigger` | struct | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.!=(_:_:)` | func.op | synthesized / protocol default | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.date` | property | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.eventName` | property | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.externalEvent(named:)` | type.method | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.fileChanged(path:)` | type.method | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.init(from:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.interval` | property | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.kind` | property | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.once(at:)` | type.method | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.path` | property | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.repeating(every:startingAt:)` | type.method | source | `AutomationModelVerificationTests.triggerFactories`, `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationModelVerificationTests.triggerCodableRoundTrip` |
| `AutomationTrigger.validated()` | method | source | `AutomationModelVerificationTests.validTriggersValidate`, `AutomationModelVerificationTests.invalidTriggersThrow`, `AutomationSchedulerVerificationTests.infiniteIntervalRejectedBeforePersistence` |
| `AutomationTriggerKind` | enum | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.!=(_:_:)` | func.op | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.encode(to:)` | method | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.externalEvent` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.fileChanged` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.hash(into:)` | method | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.hashValue` | property | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.init(from:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.init(rawValue:)` | init | synthesized / protocol default | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.once` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `AutomationTriggerKind.repeating` | enum.case | source | `AutomationModelVerificationTests.enumRawValues`, `AutomationModelVerificationTests.triggerFactories` |
| `ClosureAutomationHandler` | struct | source | `AutomationModelVerificationTests.closureHandler`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder` |
| `ClosureAutomationHandler.init(_:)` | init | source | `AutomationModelVerificationTests.closureHandler`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder` |
| `ClosureAutomationHandler.perform(job:)` | method | source | `AutomationModelVerificationTests.closureHandler`, `AutomationSchedulerVerificationTests.dueJobsRunInOrder` |
| `FileAutomationStore` | class | source | `AutomationStoreVerificationTests.fileStoreEmpty`, `AutomationStoreVerificationTests.fileStoreInitFailsOnFilePath`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields`, `AutomationStoreVerificationTests.fileStoreRunQueries`, `AutomationStoreVerificationTests.fileStoreRetention`, `AutomationStoreVerificationTests.fileStoreConcurrentAppends`, `AutomationStoreVerificationTests.fileStoreDecodingEdges`, `AutomationSchedulerVerificationTests.durableRecoveryAcrossSchedulers`, `AutomationSchedulerVerificationTests.corruptStoreBlocksScheduling` |
| `FileAutomationStore.appendRun(_:)` | method | source | `AutomationStoreVerificationTests.fileStoreEmpty`, `AutomationStoreVerificationTests.fileStoreInitFailsOnFilePath`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields`, `AutomationStoreVerificationTests.fileStoreRunQueries`, `AutomationStoreVerificationTests.fileStoreRetention`, `AutomationStoreVerificationTests.fileStoreConcurrentAppends`, `AutomationStoreVerificationTests.fileStoreDecodingEdges`, `AutomationSchedulerVerificationTests.durableRecoveryAcrossSchedulers`, `AutomationSchedulerVerificationTests.corruptStoreBlocksScheduling` |
| `FileAutomationStore.assertIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `FileAutomationStore.assumeIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `FileAutomationStore.init(directory:maximumStoredRuns:)` | init | source | `AutomationStoreVerificationTests.fileStoreEmpty`, `AutomationStoreVerificationTests.fileStoreInitFailsOnFilePath`, `AutomationStoreVerificationTests.fileStoreRetention` |
| `FileAutomationStore.loadJobs()` | method | source | `AutomationStoreVerificationTests.fileStoreEmpty`, `AutomationStoreVerificationTests.fileStoreInitFailsOnFilePath`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields`, `AutomationStoreVerificationTests.fileStoreRunQueries`, `AutomationStoreVerificationTests.fileStoreRetention`, `AutomationStoreVerificationTests.fileStoreConcurrentAppends`, `AutomationStoreVerificationTests.fileStoreDecodingEdges`, `AutomationSchedulerVerificationTests.durableRecoveryAcrossSchedulers`, `AutomationSchedulerVerificationTests.corruptStoreBlocksScheduling` |
| `FileAutomationStore.loadRuns(jobID:limit:)` | method | source | `AutomationStoreVerificationTests.fileStoreEmpty`, `AutomationStoreVerificationTests.fileStoreInitFailsOnFilePath`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields`, `AutomationStoreVerificationTests.fileStoreRunQueries`, `AutomationStoreVerificationTests.fileStoreRetention`, `AutomationStoreVerificationTests.fileStoreConcurrentAppends`, `AutomationStoreVerificationTests.fileStoreDecodingEdges`, `AutomationSchedulerVerificationTests.durableRecoveryAcrossSchedulers`, `AutomationSchedulerVerificationTests.corruptStoreBlocksScheduling` |
| `FileAutomationStore.preconditionIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `FileAutomationStore.saveJobs(_:)` | method | source | `AutomationStoreVerificationTests.fileStoreEmpty`, `AutomationStoreVerificationTests.fileStoreInitFailsOnFilePath`, `AutomationStoreVerificationTests.fileStorePersistsAllJobFields`, `AutomationStoreVerificationTests.fileStoreRunQueries`, `AutomationStoreVerificationTests.fileStoreRetention`, `AutomationStoreVerificationTests.fileStoreConcurrentAppends`, `AutomationStoreVerificationTests.fileStoreDecodingEdges`, `AutomationSchedulerVerificationTests.durableRecoveryAcrossSchedulers`, `AutomationSchedulerVerificationTests.corruptStoreBlocksScheduling` |
| `FileAutomationStore.withSerialExecutor(_:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `FileAutomationStore.withSerialExecutor(_:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `InMemoryAutomationStore` | class | source | `AutomationStoreVerificationTests.inMemoryJobs`, `AutomationStoreVerificationTests.inMemoryRuns`, `AutomationStoreVerificationTests.storeExistential` |
| `InMemoryAutomationStore.appendRun(_:)` | method | source | `AutomationStoreVerificationTests.inMemoryJobs`, `AutomationStoreVerificationTests.inMemoryRuns`, `AutomationStoreVerificationTests.storeExistential` |
| `InMemoryAutomationStore.assertIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `InMemoryAutomationStore.assumeIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `InMemoryAutomationStore.init()` | init | source | `AutomationStoreVerificationTests.inMemoryJobs`, `AutomationStoreVerificationTests.inMemoryRuns`, `AutomationStoreVerificationTests.storeExistential` |
| `InMemoryAutomationStore.loadJobs()` | method | source | `AutomationStoreVerificationTests.inMemoryJobs`, `AutomationStoreVerificationTests.inMemoryRuns`, `AutomationStoreVerificationTests.storeExistential` |
| `InMemoryAutomationStore.loadRuns(jobID:limit:)` | method | source | `AutomationStoreVerificationTests.inMemoryJobs`, `AutomationStoreVerificationTests.inMemoryRuns`, `AutomationStoreVerificationTests.storeExistential` |
| `InMemoryAutomationStore.preconditionIsolated(_:file:line:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `InMemoryAutomationStore.saveJobs(_:)` | method | source | `AutomationStoreVerificationTests.inMemoryJobs`, `AutomationStoreVerificationTests.inMemoryRuns`, `AutomationStoreVerificationTests.storeExistential` |
| `InMemoryAutomationStore.withSerialExecutor(_:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
| `InMemoryAutomationStore.withSerialExecutor(_:)` | method | stdlib Actor (inherited) | Excluded: Swift runtime API, not ArchonAutomation behavior |
