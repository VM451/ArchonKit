import Foundation
import Testing
import ArchonAutomation

actor ReasonRecorder {
    private(set) var entries: [String] = []
    func record(_ entry: String) { entries.append(entry) }
}

/// Store double for injected persistence failures (external I/O); the
/// scheduler under test is real.
actor ToggleFailingAutomationStore: AutomationStore {
    private var jobs: [AutomationJob] = []
    private var runs: [AutomationRun] = []
    private var failSaves = false

    func setFailSaves(_ value: Bool) { failSaves = value }
    func loadJobs() async throws -> [AutomationJob] { jobs }
    func saveJobs(_ jobs: [AutomationJob]) async throws {
        if failSaves { throw AutomationError.storeUnavailable("injected save failure") }
        self.jobs = jobs
    }
    func appendRun(_ run: AutomationRun) async throws { runs.append(run) }
    func loadRuns(jobID: String?, limit: Int) async throws -> [AutomationRun] {
        Array(runs.filter { jobID == nil || $0.jobID == jobID }.prefix(max(0, limit)))
    }
    func persistedJobs() -> [AutomationJob] { jobs }
}

private func eventually(timeout: TimeInterval = 5, _ condition: () async throws -> Bool) async rethrows -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try await condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return try await condition()
}

private func recordingScheduler(
    store: any AutomationStore = InMemoryAutomationStore(),
    recorder: ReasonRecorder,
    pollInterval: TimeInterval = 5
) -> AutomationScheduler {
    AutomationScheduler(store: store, handlers: [
        "record": ClosureAutomationHandler { job in
            await recorder.record(job.name)
            return "ok:\(job.name)"
        }
    ], pollInterval: pollInterval)
}

@Suite("ArchonAutomation scheduler verification")
struct AutomationSchedulerVerificationTests {
    // MARK: Scheduling and queries

    @Test("schedule rejects invalid jobs without persisting anything")
    func scheduleRejectsInvalidJob() async throws {
        let store = InMemoryAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [:])
        await #expect(throws: AutomationError.invalidJob("name must not be empty")) {
            try await scheduler.schedule(AutomationJob(name: " ", actionKey: "k", trigger: .externalEvent(named: "e")))
        }
        await #expect(throws: AutomationError.invalidJob("repeating trigger requires a positive interval")) {
            try await scheduler.schedule(AutomationJob(name: "n", actionKey: "k", trigger: .repeating(every: 0)))
        }
        #expect(try await scheduler.allJobs().isEmpty)
        #expect(try await store.loadJobs().isEmpty)
    }

    @Test("schedule derives nextRunAt per trigger kind and preserves explicit values")
    func scheduleDerivesNextRun() async throws {
        let store = InMemoryAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [:])
        let date = Date(timeIntervalSince1970: 5_000_000_000)
        let explicit = Date(timeIntervalSince1970: 6_000_000_000)
        let oldUpdate = Date(timeIntervalSince1970: 1)

        let once = try await scheduler.schedule(AutomationJob(name: "once", actionKey: "k", trigger: .once(at: date), updatedAt: oldUpdate))
        let repeating = try await scheduler.schedule(AutomationJob(name: "rep", actionKey: "k", trigger: .repeating(every: 9, startingAt: date)))
        let explicitJob = try await scheduler.schedule(AutomationJob(name: "explicit", actionKey: "k", trigger: .once(at: date), nextRunAt: explicit))
        let file = try await scheduler.schedule(AutomationJob(name: "file", actionKey: "k", trigger: .fileChanged(path: "/nonexistent")))
        let event = try await scheduler.schedule(AutomationJob(name: "event", actionKey: "k", trigger: .externalEvent(named: "e")))

        #expect(once.nextRunAt == date)
        #expect(once.updatedAt > oldUpdate)
        #expect(repeating.nextRunAt == date)
        #expect(explicitJob.nextRunAt == explicit)
        #expect(file.nextRunAt == nil)
        #expect(event.nextRunAt == nil)
        #expect(try await scheduler.job(id: once.id) == once)
        #expect(Set(try await store.loadJobs().map(\.id)) == Set([once, repeating, explicitJob, file, event].map(\.id)))
    }

    @Test("job(id:) returns nil for unknown ids and allJobs sorts by createdAt")
    func queries() async throws {
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [:])
        #expect(try await scheduler.job(id: "missing") == nil)
        #expect(try await scheduler.allJobs().isEmpty)
        for (name, created) in [("c", 30.0), ("a", 10.0), ("b", 20.0)] {
            try await scheduler.schedule(AutomationJob(
                id: "id-\(name)", name: name, actionKey: "k", trigger: .externalEvent(named: "e"),
                createdAt: Date(timeIntervalSince1970: created)
            ))
        }
        #expect(try await scheduler.allJobs().map(\.name) == ["a", "b", "c"])
    }

    @Test("Mutating unknown job ids is a silent no-op")
    func unknownJobMutationsAreNoOps() async throws {
        let store = InMemoryAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [:])
        try await scheduler.pauseJob(id: "missing")
        try await scheduler.resumeJob(id: "missing")
        try await scheduler.cancelJob(id: "missing")
        try await scheduler.deleteJob(id: "missing")
        #expect(try await scheduler.allJobs().isEmpty)
        #expect(try await store.loadJobs().isEmpty)
    }

    // MARK: Time-based execution

    @Test("Future and paused jobs do not run; resume makes a due paused job run")
    func futureAndPausedJobs() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        let now = Date()
        let future = try await scheduler.schedule(AutomationJob(name: "future", actionKey: "record", trigger: .once(at: now.addingTimeInterval(60))))
        let paused = try await scheduler.schedule(AutomationJob(name: "paused", actionKey: "record", trigger: .once(at: now.addingTimeInterval(-60))))
        try await scheduler.pauseJob(id: paused.id)

        await scheduler.processDueJobs(now: now)
        #expect(await recorder.entries.isEmpty)
        #expect(try await scheduler.job(id: paused.id)?.status == .paused)
        #expect(try await scheduler.job(id: paused.id)?.nextRunAt == now.addingTimeInterval(-60))

        try await scheduler.resumeJob(id: paused.id)
        #expect(try await scheduler.job(id: paused.id)?.status == .active)
        await scheduler.processDueJobs(now: now)
        #expect(await recorder.entries == ["paused"])

        await scheduler.processDueJobs(now: now.addingTimeInterval(61))
        #expect(await recorder.entries == ["paused", "future"])
        #expect(try await scheduler.job(id: future.id)?.status == .completed)
        #expect(try await scheduler.job(id: future.id)?.nextRunAt == nil)
    }

    @Test("Due jobs execute in nextRunAt order and record schedule runs with output")
    func dueJobsRunInOrder() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        let base = Date().addingTimeInterval(-1_000)
        for (name, offset) in [("third", 30.0), ("first", 10.0), ("second", 20.0)] {
            try await scheduler.schedule(AutomationJob(name: name, actionKey: "record", trigger: .once(at: base.addingTimeInterval(offset))))
        }
        await scheduler.processDueJobs(now: Date())
        #expect(await recorder.entries == ["first", "second", "third"])
        let runs = try await scheduler.runs()
        #expect(runs.count == 3)
        #expect(runs.allSatisfy { $0.reason == "schedule" && $0.status == .succeeded && $0.error == nil })
        #expect(Set(runs.compactMap(\.output)) == ["ok:first", "ok:second", "ok:third"])
        #expect(runs.allSatisfy { $0.finishedAt >= $0.startedAt })
    }

    @Test("Missing handlers fail one-shot jobs with a recorded error")
    func missingHandlerFailsJob() async throws {
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [:])
        let job = try await scheduler.schedule(AutomationJob(name: "orphan", actionKey: "absent", trigger: .once(at: Date(timeIntervalSince1970: 1))))
        await scheduler.processDueJobs(now: Date())

        let stored = try #require(try await scheduler.job(id: job.id))
        let expected = AutomationError.missingHandler("absent").errorDescription
        #expect(stored.status == .failed)
        #expect(stored.runCount == 1)
        #expect(stored.lastError == expected)
        #expect(stored.lastRunAt != nil)
        #expect(stored.nextRunAt == nil)
        let run = try #require(try await scheduler.runs(jobID: job.id).first)
        #expect(run.status == .failed)
        #expect(run.error == expected)
        #expect(run.output == nil)
    }

    @Test("Handler errors fail one-shot jobs but keep repeating jobs active and advanced")
    func handlerErrors() async throws {
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "fail": ClosureAutomationHandler { _ in throw AutomationError.storeUnavailable("remote") }
        ])
        let start = Date(timeIntervalSince1970: 1_000)
        let once = try await scheduler.schedule(AutomationJob(name: "once", actionKey: "fail", trigger: .once(at: start)))
        let repeating = try await scheduler.schedule(AutomationJob(name: "rep", actionKey: "fail", trigger: .repeating(every: 100, startingAt: start)))
        let now = Date(timeIntervalSince1970: 1_250)
        await scheduler.processDueJobs(now: now)

        #expect(try await scheduler.job(id: once.id)?.status == .failed)
        let rep = try #require(try await scheduler.job(id: repeating.id))
        #expect(rep.status == .active)
        #expect(rep.nextRunAt == Date(timeIntervalSince1970: 1_300))
        #expect(rep.lastError == "Automation store unavailable: remote")
        #expect(try await scheduler.runs(jobID: repeating.id).first?.status == .failed)
    }

    @Test("Repeating jobs advance on the original cadence, skipping missed slots")
    func repeatingCadence() async throws {
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "ok": ClosureAutomationHandler { _ in "ok" }
        ])
        let t0 = Date(timeIntervalSince1970: 10_000)
        let job = try await scheduler.schedule(AutomationJob(name: "rep", actionKey: "ok", trigger: .repeating(every: 30, startingAt: t0)))

        await scheduler.processDueJobs(now: t0.addingTimeInterval(120))
        #expect(try await scheduler.job(id: job.id)?.nextRunAt == t0.addingTimeInterval(150))
        #expect(try await scheduler.job(id: job.id)?.runCount == 1)

        await scheduler.processDueJobs(now: t0.addingTimeInterval(149))
        #expect(try await scheduler.job(id: job.id)?.runCount == 1)

        await scheduler.processDueJobs(now: t0.addingTimeInterval(155))
        #expect(try await scheduler.job(id: job.id)?.nextRunAt == t0.addingTimeInterval(180))
        #expect(try await scheduler.job(id: job.id)?.runCount == 2)

        await scheduler.processDueJobs(now: t0.addingTimeInterval(180))
        #expect(try await scheduler.job(id: job.id)?.nextRunAt == t0.addingTimeInterval(210))
        #expect(try await scheduler.job(id: job.id)?.runCount == 3)
    }

    @Test("Repeating jobs with sub-resolution intervals and old start dates do not hang")
    func tinyIntervalDoesNotHang() async throws {
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "ok": ClosureAutomationHandler { _ in "ok" }
        ])
        let now = Date()
        let tiny = try await scheduler.schedule(AutomationJob(
            name: "tiny", actionKey: "ok", trigger: .repeating(every: 1e-9, startingAt: now.addingTimeInterval(-3_600))
        ))
        let ancient = try await scheduler.schedule(AutomationJob(
            name: "ancient", actionKey: "ok", trigger: .repeating(every: 1, startingAt: Date(timeIntervalSince1970: 0))
        ))

        await scheduler.processDueJobs(now: now)

        let tinyStored = try #require(try await scheduler.job(id: tiny.id))
        #expect(tinyStored.runCount == 1)
        #expect((tinyStored.nextRunAt ?? .distantPast) > now)
        let ancientStored = try #require(try await scheduler.job(id: ancient.id))
        #expect(ancientStored.runCount == 1)
        let next = try #require(ancientStored.nextRunAt)
        #expect(next > now)
        #expect(next.timeIntervalSince(now) <= 1)
        #expect(next.timeIntervalSince1970.rounded() == next.timeIntervalSince1970)
    }

    @Test("Handler output above 64 KiB is truncated with a marker; 64 KiB exactly is kept")
    func outputTruncation() async throws {
        let limit = 64 * 1024
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "exact": ClosureAutomationHandler { _ in String(repeating: "a", count: limit) },
            "large": ClosureAutomationHandler { _ in String(repeating: "b", count: limit + 1) }
        ])
        let exact = try await scheduler.schedule(AutomationJob(name: "exact", actionKey: "exact", trigger: .externalEvent(named: "go")))
        let large = try await scheduler.schedule(AutomationJob(name: "large", actionKey: "large", trigger: .externalEvent(named: "go")))
        await scheduler.emitEvent(named: "go")

        let exactOutput = try #require(try await scheduler.runs(jobID: exact.id).first?.output)
        #expect(exactOutput.utf8.count == limit)
        let largeOutput = try #require(try await scheduler.runs(jobID: large.id).first?.output)
        #expect(largeOutput == String(repeating: "b", count: limit) + "\n[output truncated]")
    }

    @Test("A handler throwing CancellationError records a cancelled run and keeps the job due")
    func handlerCancellation() async throws {
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "cancel": ClosureAutomationHandler { _ in throw CancellationError() }
        ])
        let due = Date(timeIntervalSince1970: 1)
        let job = try await scheduler.schedule(AutomationJob(name: "c", actionKey: "cancel", trigger: .once(at: due)))
        await scheduler.processDueJobs(now: Date())
        let stored = try #require(try await scheduler.job(id: job.id))
        #expect(stored.status == .active)
        #expect(stored.nextRunAt == due)
        #expect(stored.runCount == 1)
        #expect(stored.lastError == "cancelled")
        let run = try #require(try await scheduler.runs(jobID: job.id).first)
        #expect(run.status == .cancelled)
        #expect(run.error == "cancelled")
    }

    // MARK: Lifecycle

    @Test("cancelJob clears nextRunAt and prevents execution; resume reschedules from the trigger")
    func cancelAndResume() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        let due = Date(timeIntervalSince1970: 1)
        let job = try await scheduler.schedule(AutomationJob(name: "cancel-me", actionKey: "record", trigger: .once(at: due)))
        try await scheduler.cancelJob(id: job.id)
        let cancelled = try #require(try await scheduler.job(id: job.id))
        #expect(cancelled.status == .cancelled)
        #expect(cancelled.nextRunAt == nil)

        await scheduler.processDueJobs(now: Date())
        await scheduler.emitEvent(named: "irrelevant")
        #expect(await recorder.entries.isEmpty)

        try await scheduler.resumeJob(id: job.id)
        let resumed = try #require(try await scheduler.job(id: job.id))
        #expect(resumed.status == .active)
        #expect(resumed.nextRunAt == due)
        await scheduler.processDueJobs(now: Date())
        #expect(await recorder.entries == ["cancel-me"])
    }

    @Test("deleteJob removes the job from memory and the durable store")
    func deleteRemovesJob() async throws {
        let store = InMemoryAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [:])
        let keep = try await scheduler.schedule(AutomationJob(name: "keep", actionKey: "k", trigger: .externalEvent(named: "e")))
        let drop = try await scheduler.schedule(AutomationJob(name: "drop", actionKey: "k", trigger: .externalEvent(named: "e")))
        try await scheduler.deleteJob(id: drop.id)
        #expect(try await scheduler.job(id: drop.id) == nil)
        #expect(try await scheduler.allJobs().map(\.id) == [keep.id])
        #expect(try await store.loadJobs().map(\.id) == [keep.id])
    }

    @Test("Deleting a running job is not undone by its completion; the run is still audited")
    func deleteSurvivesRunningExecution() async throws {
        let control = ExecutionControl()
        let store = InMemoryAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [
            "slow": ClosureAutomationHandler { _ in
                await control.markStarted()
                await control.waitForRelease()
                return "done"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(name: "slow", actionKey: "slow", trigger: .once(at: Date(timeIntervalSince1970: 1))))
        let execution = Task { await scheduler.processDueJobs(now: Date()) }
        await control.waitForStarted()
        try await scheduler.deleteJob(id: job.id)
        await control.release()
        await execution.value

        #expect(try await scheduler.job(id: job.id) == nil)
        #expect(try await store.loadJobs().isEmpty)
        // The side effect already happened, so the audit record is still kept.
        let runs = try await scheduler.runs(jobID: job.id)
        #expect(runs.map(\.status) == [.succeeded])
        #expect(runs.first?.output == "done")
    }

    @Test("Cancelling a running job is not overwritten by its completion")
    func cancelSurvivesRunningExecution() async throws {
        let control = ExecutionControl()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "slow": ClosureAutomationHandler { _ in
                await control.markStarted()
                await control.waitForRelease()
                return "done"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(name: "slow", actionKey: "slow", trigger: .repeating(every: 10, startingAt: Date(timeIntervalSince1970: 1))))
        let execution = Task { await scheduler.processDueJobs(now: Date()) }
        await control.waitForStarted()
        try await scheduler.cancelJob(id: job.id)
        await control.release()
        await execution.value

        let stored = try #require(try await scheduler.job(id: job.id))
        #expect(stored.status == .cancelled)
        #expect(stored.nextRunAt == nil)
        #expect(stored.runCount == 0)
    }

    @Test("Re-entrant processDueJobs returns immediately without duplicating work")
    func reentrantProcessingIsSingleFlight() async throws {
        let control = ExecutionControl()
        let recorder = ReasonRecorder()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "slow": ClosureAutomationHandler { job in
                await recorder.record(job.name)
                await control.markStarted()
                await control.waitForRelease()
                return "done"
            }
        ])
        try await scheduler.schedule(AutomationJob(name: "slow", actionKey: "slow", trigger: .once(at: Date(timeIntervalSince1970: 1))))
        let first = Task { await scheduler.processDueJobs(now: Date()) }
        await control.waitForStarted()
        await scheduler.processDueJobs(now: Date())
        #expect(await recorder.entries == ["slow"])
        await control.release()
        await first.value
        await scheduler.processDueJobs(now: Date())
        #expect(await recorder.entries == ["slow"])
    }

    @Test("start is idempotent, stop halts polling, and restart resumes processing")
    func startStopRestart() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder, pollInterval: 0.05)
        await scheduler.stop()
        await scheduler.start()
        await scheduler.start()
        try await scheduler.schedule(AutomationJob(name: "first", actionKey: "record", trigger: .once(at: Date(timeIntervalSince1970: 1))))
        #expect(await eventually { await recorder.entries == ["first"] })
        await scheduler.stop()

        try await scheduler.schedule(AutomationJob(name: "second", actionKey: "record", trigger: .once(at: Date(timeIntervalSince1970: 1))))
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(await recorder.entries == ["first"])

        await scheduler.start()
        #expect(await eventually { await recorder.entries == ["first", "second"] })
        await scheduler.stop()
        try? await Task.sleep(nanoseconds: 150_000_000)
        #expect(await recorder.entries == ["first", "second"])
    }

    @Test("runs(jobID:limit:) defaults to 100, filters by job, and honours explicit limits")
    func runQueries() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        let a = try await scheduler.schedule(AutomationJob(name: "a", actionKey: "record", trigger: .externalEvent(named: "a")))
        let b = try await scheduler.schedule(AutomationJob(name: "b", actionKey: "record", trigger: .externalEvent(named: "b")))
        for _ in 0..<101 { await scheduler.emitEvent(named: "a") }
        await scheduler.emitEvent(named: "b")

        #expect(try await scheduler.runs().count == 100)
        #expect(try await scheduler.runs(limit: 500).count == 102)
        #expect(try await scheduler.runs(jobID: b.id).map(\.jobID) == [b.id])
        #expect(try await scheduler.runs(jobID: a.id, limit: 3).count == 3)
        #expect(try await scheduler.runs(jobID: a.id, limit: 0).isEmpty)
        #expect(try await scheduler.job(id: a.id)?.runCount == 101)
        #expect(try await scheduler.job(id: a.id)?.status == .active)
    }

    // MARK: External events

    @Test("emitEvent runs only active jobs whose event name matches, in createdAt order")
    func emitEventMatching() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        try await scheduler.schedule(AutomationJob(name: "late", actionKey: "record", trigger: .externalEvent(named: "go"), createdAt: Date(timeIntervalSince1970: 20)))
        try await scheduler.schedule(AutomationJob(name: "early", actionKey: "record", trigger: .externalEvent(named: "go"), createdAt: Date(timeIntervalSince1970: 10)))
        try await scheduler.schedule(AutomationJob(name: "other", actionKey: "record", trigger: .externalEvent(named: "stop")))
        let paused = try await scheduler.schedule(AutomationJob(name: "paused", actionKey: "record", trigger: .externalEvent(named: "go")))
        try await scheduler.pauseJob(id: paused.id)
        try await scheduler.schedule(AutomationJob(name: "timed", actionKey: "record", trigger: .once(at: Date(timeIntervalSince1970: 1))))

        await scheduler.emitEvent(named: "go")
        #expect(await recorder.entries == ["early", "late"])
        await scheduler.emitEvent(named: "GO")
        await scheduler.emitEvent(named: "")
        #expect(await recorder.entries == ["early", "late"])
        let runs = try await scheduler.runs()
        #expect(runs.count == 2)
        #expect(runs.allSatisfy { $0.reason == "event:go" })
    }

    @Test("emitEvent's at: date does not backdate run or job timestamps")
    func emitEventAtDoesNotBackdate() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        let job = try await scheduler.schedule(AutomationJob(name: "e", actionKey: "record", trigger: .externalEvent(named: "tick")))
        let before = Date()
        await scheduler.emitEvent(named: "tick", at: Date(timeIntervalSince1970: 0))
        #expect(await recorder.entries == ["e"])
        let run = try #require(try await scheduler.runs(jobID: job.id).first)
        #expect(run.startedAt >= before)
        #expect((try await scheduler.job(id: job.id)?.lastRunAt ?? .distantPast) >= before)
    }

    @Test("A zero poll interval is clamped so the polling loop still processes jobs")
    func zeroPollIntervalIsClamped() async throws {
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder, pollInterval: 0)
        await scheduler.start()
        try await scheduler.schedule(AutomationJob(name: "z", actionKey: "record", trigger: .once(at: Date(timeIntervalSince1970: 1))))
        #expect(await eventually { await recorder.entries == ["z"] })
        await scheduler.stop()
        #expect(await recorder.entries == ["z"])
    }

    // MARK: File triggers

    @Test("File trigger honours a persisted baseline and fires on deletion")
    func fileTriggerBaselineAndDeletion() async throws {
        let directory = makeAutomationTempDirectory("file-baseline")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("watched.txt")
        try Data("x".utf8).write(to: file)
        let stamp = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)

        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        let unchanged = try await scheduler.schedule(AutomationJob(
            name: "unchanged", actionKey: "record", trigger: .fileChanged(path: file.path),
            triggerState: ["modificationDate": String(stamp.timeIntervalSince1970)]
        ))
        let stale = try await scheduler.schedule(AutomationJob(
            name: "stale", actionKey: "record", trigger: .fileChanged(path: file.path),
            triggerState: ["modificationDate": "0.0"]
        ))

        await scheduler.processDueJobs()
        #expect(await recorder.entries == ["stale"])
        #expect(try await scheduler.job(id: stale.id)?.triggerState["modificationDate"] == String(stamp.timeIntervalSince1970))
        #expect(try await scheduler.runs(jobID: stale.id).first?.reason == "fileChanged:\(file.path)")

        try FileManager.default.removeItem(at: file)
        await scheduler.processDueJobs()
        #expect(await recorder.entries.sorted() == ["stale", "stale", "unchanged"].sorted())
        #expect(try await scheduler.job(id: unchanged.id)?.triggerState["modificationDate"] == "missing")

        await scheduler.processDueJobs()
        #expect(await recorder.entries.count == 3)
    }

    @Test("Paused file triggers neither fire nor capture a baseline")
    func pausedFileTrigger() async throws {
        let directory = makeAutomationTempDirectory("file-paused")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("w.txt")
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(recorder: recorder)
        let job = try await scheduler.schedule(AutomationJob(name: "w", actionKey: "record", trigger: .fileChanged(path: file.path)))
        try await scheduler.pauseJob(id: job.id)
        await scheduler.processDueJobs()
        try Data("x".utf8).write(to: file)
        await scheduler.processDueJobs()
        #expect(await recorder.entries.isEmpty)
        #expect(try await scheduler.job(id: job.id)?.triggerState.isEmpty == true)
    }

    // MARK: Durability and failure

    @Test("Jobs scheduled through a FileAutomationStore recover and run in a new scheduler")
    func durableRecoveryAcrossSchedulers() async throws {
        let directory = makeAutomationTempDirectory("recovery")
        defer { try? FileManager.default.removeItem(at: directory) }
        let job: AutomationJob
        do {
            let first = AutomationScheduler(store: try FileAutomationStore(directory: directory), handlers: [:])
            job = try await first.schedule(AutomationJob(name: "durable", actionKey: "record", trigger: .once(at: Date(timeIntervalSince1970: 1))))
        }

        let recorder = ReasonRecorder()
        let second = recordingScheduler(store: try FileAutomationStore(directory: directory), recorder: recorder)
        #expect(try await second.job(id: job.id)?.name == "durable")
        await second.processDueJobs(now: Date())
        #expect(await recorder.entries == ["durable"])

        let third = AutomationScheduler(store: try FileAutomationStore(directory: directory), handlers: [:])
        #expect(try await third.job(id: job.id)?.status == .completed)
        #expect(try await third.job(id: job.id)?.runCount == 1)
        #expect(try await third.runs(jobID: job.id).first?.output == "ok:durable")
    }

    @Test("A corrupt durable store blocks scheduling instead of overwriting it")
    func corruptStoreBlocksScheduling() async throws {
        let directory = makeAutomationTempDirectory("corrupt")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileAutomationStore(directory: directory)
        let jobsURL = directory.appendingPathComponent("automation-jobs.json")
        try Data("corrupt".utf8).write(to: jobsURL)
        let scheduler = AutomationScheduler(store: store, handlers: [:])
        await scheduler.start()
        await scheduler.stop()
        await #expect(throws: DecodingError.self) {
            try await scheduler.schedule(AutomationJob(name: "n", actionKey: "k", trigger: .externalEvent(named: "e")))
        }
        await #expect(throws: DecodingError.self) { try await scheduler.allJobs() }
        #expect(try String(contentsOf: jobsURL, encoding: .utf8) == "corrupt")
    }

    @Test("Completion persistence failure keeps the job due and records no run")
    func completionPersistenceFailureKeepsJobDue() async throws {
        let store = ToggleFailingAutomationStore()
        let recorder = ReasonRecorder()
        let scheduler = recordingScheduler(store: store, recorder: recorder)
        let job = try await scheduler.schedule(AutomationJob(name: "retry", actionKey: "record", trigger: .once(at: Date(timeIntervalSince1970: 1))))

        await store.setFailSaves(true)
        await scheduler.processDueJobs(now: Date())
        #expect(await recorder.entries == ["retry"])
        let pending = try #require(try await scheduler.job(id: job.id))
        #expect(pending.status == .active)
        #expect(pending.runCount == 0)
        #expect(try await scheduler.runs(jobID: job.id).isEmpty)
        await #expect(throws: AutomationError.storeUnavailable("injected save failure")) {
            try await scheduler.pauseJob(id: job.id)
        }
        #expect(try await scheduler.job(id: job.id)?.status == .active)

        await store.setFailSaves(false)
        await scheduler.processDueJobs(now: Date())
        #expect(await recorder.entries == ["retry", "retry"])
        #expect(try await scheduler.job(id: job.id)?.status == .completed)
        #expect(await store.persistedJobs().first?.status == .completed)
        #expect(try await scheduler.runs(jobID: job.id).count == 1)
    }

    @Test("Infinite repeating intervals are rejected before reaching the durable store")
    func infiniteIntervalRejectedBeforePersistence() async throws {
        let directory = makeAutomationTempDirectory("infinite")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileAutomationStore(directory: directory)
        let scheduler = AutomationScheduler(store: store, handlers: ["ok": ClosureAutomationHandler { _ in "ok" }])
        await #expect(throws: AutomationError.invalidJob("repeating trigger requires a positive interval")) {
            try await scheduler.schedule(AutomationJob(name: "inf", actionKey: "ok", trigger: .repeating(every: .infinity, startingAt: Date(timeIntervalSince1970: 1))))
        }
        #expect(try await store.loadJobs().isEmpty)
    }

    @Test("Concurrent mixed mutations keep memory and durable store consistent")
    func concurrentMixedMutations() async throws {
        let store = InMemoryAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [:])
        let jobs = (0..<40).map { AutomationJob(id: String(format: "job-%02d", $0), name: "j\($0)", actionKey: "k", trigger: .externalEvent(named: "e")) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for job in jobs { group.addTask { try await scheduler.schedule(job) } }
            try await group.waitForAll()
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, job) in jobs.enumerated() {
                group.addTask {
                    switch index % 4 {
                    case 0: try await scheduler.pauseJob(id: job.id)
                    case 1: try await scheduler.cancelJob(id: job.id)
                    case 2: try await scheduler.deleteJob(id: job.id)
                    default: break
                    }
                }
            }
            try await group.waitForAll()
        }
        let memory = try await scheduler.allJobs()
        let durable = try await store.loadJobs()
        #expect(memory.count == 30)
        #expect(Set(memory.map(\.id)) == Set(durable.map(\.id)))
        #expect(memory.filter { $0.status == .paused }.count == 10)
        #expect(memory.filter { $0.status == .cancelled }.count == 10)
        #expect(durable.filter { $0.status == .cancelled }.count == 10)
    }
}
