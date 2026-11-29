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
