import Foundation
import Testing
import ArchonAutomation

actor RunRecorder {
    private(set) var jobIDs: [String] = []

    func record(_ id: String) {
        jobIDs.append(id)
    }
}

@Suite("ArchonAutomation")
struct ArchonAutomationTests {
    @Test("Runs a due one-shot job and persists completion")
    func runsDueOneShotJob() async throws {
        let store = InMemoryAutomationStore()
        let recorder = RunRecorder()
        let scheduler = AutomationScheduler(store: store, handlers: [
            "record": ClosureAutomationHandler { job in
                await recorder.record(job.id)
                return "ok"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(
            name: "test",
            actionKey: "record",
            trigger: .once(at: Date(timeIntervalSince1970: 1))
        ))

        await scheduler.processDueJobs(now: Date())

        #expect(await recorder.jobIDs == [job.id])
        let stored = try await scheduler.job(id: job.id)
        #expect(stored?.status == .completed)
        #expect(stored?.runCount == 1)
        let runs = try await scheduler.runs(jobID: job.id)
        #expect(runs.count == 1)
        #expect(runs.first?.status == .succeeded)
    }

    @Test("Repeating jobs recover missed runs once and schedule the future")
    func advancesRepeatingJob() async throws {
        let store = InMemoryAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [
            "record": ClosureAutomationHandler { _ in "ok" }
        ])
        let start = Date().addingTimeInterval(-120)
        let job = try await scheduler.schedule(AutomationJob(
            name: "repeat",
            actionKey: "record",
            trigger: .repeating(every: 30, startingAt: start),
            nextRunAt: start
        ))
        let now = Date()

        await scheduler.processDueJobs(now: now)

        let stored = try await scheduler.job(id: job.id)
        #expect(stored?.status == .active)
        #expect(stored?.runCount == 1)
        #expect((stored?.nextRunAt ?? .distantPast) > now)
    }

    @Test("File automation store round-trips jobs and runs")
    func fileStoreRoundTrips() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("archon-automation-\(UUID().uuidString)")
        let store = try FileAutomationStore(directory: directory)
        let job = AutomationJob(name: "persisted", actionKey: "record", trigger: .once(at: Date()))
        try await store.saveJobs([job])
        try await store.appendRun(AutomationRun(jobID: job.id, startedAt: Date(), status: .succeeded, reason: "test"))

        let restored = try FileAutomationStore(directory: directory)
        let restoredJob = try await restored.loadJobs().first
        #expect(restoredJob?.id == job.id)
        #expect(abs((restoredJob?.createdAt.timeIntervalSince1970 ?? 0) - job.createdAt.timeIntervalSince1970) < 0.001)
        #expect(try await restored.loadRuns(jobID: job.id, limit: 10).count == 1)
        try? FileManager.default.removeItem(at: directory)
    }

    @Test("File trigger establishes a baseline then fires after modification")
    func fileTrigger() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("archon-file-trigger-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("watched.txt")
        try Data("one".utf8).write(to: file)

        let recorder = RunRecorder()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "record": ClosureAutomationHandler { job in
                await recorder.record(job.id)
                return "ok"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(
            name: "watch",
            actionKey: "record",
            trigger: .fileChanged(path: file.path)
        ))

        await scheduler.processDueJobs()
        #expect(await recorder.jobIDs.isEmpty)

        try? await Task.sleep(nanoseconds: 20_000_000)
        try Data("two".utf8).write(to: file)
        await scheduler.processDueJobs()

        #expect(await recorder.jobIDs == [job.id])
        try? FileManager.default.removeItem(at: directory)
    }

    @Test("File trigger fires when a missing watched file is created")
    func fileCreationTrigger() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("archon-file-create-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("created.txt")
        let recorder = RunRecorder()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "record": ClosureAutomationHandler { job in
                await recorder.record(job.id)
                return "ok"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(
            name: "watch-create",
            actionKey: "record",
            trigger: .fileChanged(path: file.path)
        ))

        await scheduler.processDueJobs()
        #expect(await recorder.jobIDs.isEmpty)
        try Data("created".utf8).write(to: file)
        await scheduler.processDueJobs()

        #expect(await recorder.jobIDs == [job.id])
        try? FileManager.default.removeItem(at: directory)
    }


    @Test("Completion is persisted before its run record")
    func completionPersistsBeforeRunRecord() async throws {
        let store = RecordingAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [
            "record": ClosureAutomationHandler { _ in "ok" }
        ])
        let job = try await scheduler.schedule(AutomationJob(
            name: "ordering",
            actionKey: "record",
            trigger: .once(at: Date(timeIntervalSince1970: 1))
        ))

        await scheduler.processDueJobs(now: Date())

        let operations = await store.operations
        #expect(Array(operations.suffix(2)) == ["saveJobs", "appendRun"])
        #expect(try await scheduler.job(id: job.id)?.status == .completed)
    }

    @Test("Failed schedule persistence does not activate the in-memory job")
    func failedScheduleDoesNotActivateJob() async throws {
        let scheduler = AutomationScheduler(store: FailingSaveAutomationStore(), handlers: [
            "record": ClosureAutomationHandler { _ in "ok" }
        ])

        do {
            _ = try await scheduler.schedule(AutomationJob(
                name: "not-persisted",
                actionKey: "record",
                trigger: .once(at: Date(timeIntervalSince1970: 1))
            ))
            Issue.record("Schedule unexpectedly succeeded")
        } catch {}

        #expect(try await scheduler.allJobs().isEmpty)
    }

    @Test("Replacing a running job is not overwritten by the old execution")
    func replacementSurvivesRunningExecution() async throws {
        let control = ExecutionControl()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "first": ClosureAutomationHandler { _ in
                await control.markStarted()
                await control.waitForRelease()
                return "first"
            },
            "replacement": ClosureAutomationHandler { _ in "replacement" }
        ])
        let original = try await scheduler.schedule(AutomationJob(
            name: "original",
            actionKey: "first",
            trigger: .once(at: Date(timeIntervalSince1970: 1))
        ))
        let execution = Task { await scheduler.processDueJobs(now: Date()) }
        await control.waitForStarted()

        var replacement = original
        replacement.actionKey = "replacement"
        replacement.nextRunAt = Date().addingTimeInterval(3_600)
        _ = try await scheduler.schedule(replacement)
        await control.release()
        await execution.value

        let stored = try await scheduler.job(id: original.id)
        #expect(stored?.actionKey == "replacement")
        #expect(stored?.status == .active)
        #expect((stored?.nextRunAt ?? .distantPast) > Date())
        #expect(stored?.runCount == 0)
    }

    @Test("Pausing a running job is not overwritten by completion")
    func pauseSurvivesRunningExecution() async throws {
        let control = ExecutionControl()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "record": ClosureAutomationHandler { _ in
                await control.markStarted()
                await control.waitForRelease()
                return "ok"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(
            name: "pausable",
            actionKey: "record",
            trigger: .once(at: Date(timeIntervalSince1970: 1))
        ))
        let execution = Task { await scheduler.processDueJobs(now: Date()) }
        await control.waitForStarted()

        try await scheduler.pauseJob(id: job.id)
        await control.release()
        await execution.value

        #expect(try await scheduler.job(id: job.id)?.status == .paused)
    }

    @Test("Stopping the scheduler leaves interrupted durable jobs recoverable")
    func stoppedSchedulerLeavesJobRecoverable() async throws {
        let control = ExecutionControl()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "record": ClosureAutomationHandler { _ in
                await control.markStarted()
                try await Task.sleep(nanoseconds: 10_000_000_000)
                return "unreachable"
            }
        ], pollInterval: 0.05)
        let job = try await scheduler.schedule(AutomationJob(
            name: "recoverable",
            actionKey: "record",
            trigger: .once(at: Date(timeIntervalSince1970: 1))
        ))

        await scheduler.start()
        await control.waitForStarted()
        await scheduler.stop()

        var recorded = false
        for _ in 0..<100 {
            if try await scheduler.runs(jobID: job.id).count == 1 {
                recorded = true
                break
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        #expect(recorded)
        let stored = try await scheduler.job(id: job.id)
        #expect(stored?.status == .active)
        #expect(stored?.nextRunAt != nil)
        #expect(try await scheduler.runs(jobID: job.id).first?.status == .cancelled)
    }



    @Test("Concurrent schedules preserve every job")
    func concurrentSchedulesPreserveEveryJob() async throws {
        let store = SlowSaveAutomationStore()
        let scheduler = AutomationScheduler(store: store, handlers: [:])
        let firstJob = AutomationJob(
            name: "first",
            actionKey: "none",
            trigger: .once(at: Date().addingTimeInterval(60))
        )
        let secondJob = AutomationJob(
            name: "second",
            actionKey: "none",
            trigger: .once(at: Date().addingTimeInterval(60))
        )

        async let first = scheduler.schedule(firstJob)
        async let second = scheduler.schedule(secondJob)
        _ = try await (first, second)

        let storedIDs = await store.savedJobIDs()
        #expect(storedIDs.sorted() == [firstJob.id, secondJob.id].sorted())
        let memoryIDs = try await scheduler.allJobs().map(\.id)
        #expect(memoryIDs.sorted() == [firstJob.id, secondJob.id].sorted())
    }

    @Test("Concurrent external events do not duplicate an in-flight job")
    func concurrentExternalEventsAreSingleFlight() async throws {
        let control = ExecutionControl()
        let recorder = RunRecorder()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "record": ClosureAutomationHandler { job in
                await control.markStarted()
                await recorder.record(job.id)
                await control.waitForRelease()
                return "ok"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(
            name: "single-flight",
            actionKey: "record",
            trigger: .externalEvent(named: "event")
        ))

        let first = Task { await scheduler.emitEvent(named: "event") }
        await control.waitForStarted()
        let second = Task { await scheduler.emitEvent(named: "event") }
        await second.value
        await control.release()
        await first.value

        #expect(await recorder.jobIDs == [job.id])
    }

    @Test("External events activate matching jobs")
    func externalEvent() async throws {
        let recorder = RunRecorder()
        let scheduler = AutomationScheduler(store: InMemoryAutomationStore(), handlers: [
            "record": ClosureAutomationHandler { job in
                await recorder.record(job.id)
                return "ok"
            }
        ])
        let job = try await scheduler.schedule(AutomationJob(
            name: "event",
            actionKey: "record",
            trigger: .externalEvent(named: "calendarEventStarted")
        ))

        await scheduler.emitEvent(named: "calendarEventStarted")

        #expect(await recorder.jobIDs == [job.id])
    }
}


actor ExecutionControl {
    private var started = false
    private var released = false

    func markStarted() {
        started = true
    }

    func release() {
        released = true
    }

    func waitForStarted() async {
        while !started {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    func waitForRelease() async {
        while !released {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}

actor RecordingAutomationStore: AutomationStore {
    private(set) var operations: [String] = []
    private var jobs: [AutomationJob] = []
    private var runs: [AutomationRun] = []

    func loadJobs() async throws -> [AutomationJob] { jobs }

    func saveJobs(_ jobs: [AutomationJob]) async throws {
        operations.append("saveJobs")
        self.jobs = jobs
    }

    func appendRun(_ run: AutomationRun) async throws {
        operations.append("appendRun")
        runs.append(run)
    }

    func loadRuns(jobID: String?, limit: Int) async throws -> [AutomationRun] {
        Array(runs.filter { jobID == nil || $0.jobID == jobID }.prefix(limit))
    }
}

actor SlowSaveAutomationStore: AutomationStore {
    private var jobs: [AutomationJob] = []

    func loadJobs() async throws -> [AutomationJob] { jobs }

    func saveJobs(_ jobs: [AutomationJob]) async throws {
        try? await Task.sleep(nanoseconds: 50_000_000)
        self.jobs = jobs
    }

    func appendRun(_ run: AutomationRun) async throws {}

    func loadRuns(jobID: String?, limit: Int) async throws -> [AutomationRun] { [] }

    func savedJobIDs() -> [String] { jobs.map(\.id) }
}

actor FailingSaveAutomationStore: AutomationStore {
    func loadJobs() async throws -> [AutomationJob] { [] }

    func saveJobs(_ jobs: [AutomationJob]) async throws {
        throw AutomationError.storeUnavailable("save failed")
    }

    func appendRun(_ run: AutomationRun) async throws {}

    func loadRuns(jobID: String?, limit: Int) async throws -> [AutomationRun] { [] }
}
