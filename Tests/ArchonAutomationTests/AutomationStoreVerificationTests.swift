import Foundation
import Testing
import ArchonAutomation

func makeAutomationTempDirectory(_ label: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("archon-automation-verify-\(label)-\(UUID().uuidString)")
}

private func run(_ jobID: String, at seconds: TimeInterval, id: String = UUID().uuidString) -> AutomationRun {
    AutomationRun(
        id: id,
        jobID: jobID,
        startedAt: Date(timeIntervalSince1970: seconds),
        finishedAt: Date(timeIntervalSince1970: seconds + 1),
        status: .succeeded,
        reason: "test"
    )
}

@Suite("ArchonAutomation store verification")
struct AutomationStoreVerificationTests {
    @Test("InMemoryAutomationStore starts empty, sorts jobs by id, and replaces snapshots")
    func inMemoryJobs() async throws {
        let store = InMemoryAutomationStore()
        #expect(try await store.loadJobs().isEmpty)
        #expect(try await store.loadRuns(jobID: nil, limit: 10).isEmpty)

        let b = AutomationJob(id: "b", name: "b", actionKey: "k", trigger: .externalEvent(named: "e"))
        let a = AutomationJob(id: "a", name: "a", actionKey: "k", trigger: .externalEvent(named: "e"))
        try await store.saveJobs([b, a])
        #expect(try await store.loadJobs().map(\.id) == ["a", "b"])

        try await store.saveJobs([b])
        #expect(try await store.loadJobs().map(\.id) == ["b"])
        try await store.saveJobs([])
        #expect(try await store.loadJobs().isEmpty)
    }

    @Test("InMemoryAutomationStore filters, orders newest first, and bounds run queries")
    func inMemoryRuns() async throws {
        let store = InMemoryAutomationStore()
        try await store.appendRun(run("a", at: 10, id: "a10"))
        try await store.appendRun(run("b", at: 20, id: "b20"))
        try await store.appendRun(run("a", at: 30, id: "a30"))
        try await store.appendRun(run("a", at: 5, id: "a5"))

        #expect(try await store.loadRuns(jobID: nil, limit: 10).map(\.id) == ["a30", "b20", "a10", "a5"])
        #expect(try await store.loadRuns(jobID: "a", limit: 10).map(\.id) == ["a30", "a10", "a5"])
        #expect(try await store.loadRuns(jobID: "a", limit: 2).map(\.id) == ["a30", "a10"])
        #expect(try await store.loadRuns(jobID: "missing", limit: 10).isEmpty)
        #expect(try await store.loadRuns(jobID: nil, limit: 0).isEmpty)
        #expect(try await store.loadRuns(jobID: nil, limit: -5).isEmpty)
    }

    @Test("FileAutomationStore creates nested directories and starts empty")
    func fileStoreEmpty() async throws {
        let root = makeAutomationTempDirectory("empty")
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("a/b/c")
        let store = try FileAutomationStore(directory: nested)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: nested.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        #expect(try await store.loadJobs().isEmpty)
        #expect(try await store.loadRuns(jobID: nil, limit: 10).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: nested.appendingPathComponent("automation-jobs.json").path))
    }

    @Test("FileAutomationStore init throws when the directory path is a regular file")
    func fileStoreInitFailsOnFilePath() throws {
        let root = makeAutomationTempDirectory("file-path")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let blocker = root.appendingPathComponent("not-a-directory")
        try Data("x".utf8).write(to: blocker)
        #expect(throws: (any Error).self) {
            _ = try FileAutomationStore(directory: blocker)
        }
    }

    @Test("FileAutomationStore persists every job field, sorted by id, in automation-jobs.json")
    func fileStorePersistsAllJobFields() async throws {
        let directory = makeAutomationTempDirectory("fields")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileAutomationStore(directory: directory)
        let job = AutomationJob(
            id: "z",
            name: "full",
            actionKey: "action",
            payloadJSON: #"{"a":"b"}"#,
            trigger: .repeating(every: 42, startingAt: Date(timeIntervalSince1970: 1_700_000_000.25)),
            status: .failed,
            nextRunAt: Date(timeIntervalSince1970: 1_700_000_042.5),
            createdAt: Date(timeIntervalSince1970: 1_600_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_600_000_001),
            lastRunAt: Date(timeIntervalSince1970: 1_600_000_002),
            runCount: 3,
            lastError: "err",
            triggerState: ["modificationDate": "1.5"]
        )
        let other = AutomationJob(id: "a", name: "other", actionKey: "k", trigger: .fileChanged(path: "/p"))
        try await store.saveJobs([job, other])
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("automation-jobs.json").path))

        let restored = try await FileAutomationStore(directory: directory).loadJobs()
        #expect(restored.map(\.id) == ["a", "z"])
        let loaded = try #require(restored.last)
        #expect(loaded.name == "full")
        #expect(loaded.actionKey == "action")
        #expect(loaded.payloadJSON == #"{"a":"b"}"#)
        #expect(loaded.trigger.kind == .repeating)
        #expect(loaded.trigger.interval == 42)
        #expect(abs(loaded.trigger.date!.timeIntervalSince1970 - 1_700_000_000.25) < 0.001)
        #expect(loaded.status == .failed)
        #expect(abs(loaded.nextRunAt!.timeIntervalSince1970 - 1_700_000_042.5) < 0.001)
        #expect(loaded.createdAt == Date(timeIntervalSince1970: 1_600_000_000))
        #expect(loaded.updatedAt == Date(timeIntervalSince1970: 1_600_000_001))
        #expect(loaded.lastRunAt == Date(timeIntervalSince1970: 1_600_000_002))
        #expect(loaded.runCount == 3)
        #expect(loaded.lastError == "err")
        #expect(loaded.triggerState == ["modificationDate": "1.5"])
        #expect(restored.first?.trigger == .fileChanged(path: "/p"))

        try await store.saveJobs([other])
        #expect(try await store.loadJobs().map(\.id) == ["a"])
    }

    @Test("FileAutomationStore run queries filter, order newest first, and bound the limit")
    func fileStoreRunQueries() async throws {
        let directory = makeAutomationTempDirectory("runs")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileAutomationStore(directory: directory)
        try await store.appendRun(run("a", at: 10, id: "a10"))
        try await store.appendRun(run("b", at: 20, id: "b20"))
        try await store.appendRun(run("a", at: 30, id: "a30"))

        let restored = try FileAutomationStore(directory: directory)
        #expect(try await restored.loadRuns(jobID: nil, limit: 10).map(\.id) == ["a30", "b20", "a10"])
        #expect(try await restored.loadRuns(jobID: "a", limit: 1).map(\.id) == ["a30"])
        #expect(try await restored.loadRuns(jobID: "a", limit: 0).isEmpty)
        #expect(try await restored.loadRuns(jobID: "a", limit: -1).isEmpty)
        let first = try #require(try await restored.loadRuns(jobID: "b", limit: 1).first)
        #expect(first.status == .succeeded && first.reason == "test")
        #expect(first.finishedAt == Date(timeIntervalSince1970: 21))
    }

    @Test("FileAutomationStore retention keeps the newest runs and clamps the floor to 100")
    func fileStoreRetention() async throws {
        let directory = makeAutomationTempDirectory("retention")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileAutomationStore(directory: directory, maximumStoredRuns: 1)
        for index in 0..<105 {
            try await store.appendRun(run("job", at: TimeInterval(index), id: "r\(index)"))
        }
        let runs = try await store.loadRuns(jobID: nil, limit: 1_000)
        #expect(runs.count == 100)
        #expect(runs.first?.id == "r104")
        #expect(runs.last?.id == "r5")

        let largerDirectory = makeAutomationTempDirectory("retention-larger")
        defer { try? FileManager.default.removeItem(at: largerDirectory) }
        let larger = try FileAutomationStore(directory: largerDirectory, maximumStoredRuns: 120)
        for index in 0..<125 {
            try await larger.appendRun(run("job", at: TimeInterval(index), id: "r\(index)"))
        }
        let largerRuns = try await larger.loadRuns(jobID: nil, limit: 1_000)
        #expect(largerRuns.count == 120)
        #expect(largerRuns.last?.id == "r5")
    }

    @Test("FileAutomationStore serializes concurrent run appends without losing records")
    func fileStoreConcurrentAppends() async throws {
        let directory = makeAutomationTempDirectory("concurrent")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileAutomationStore(directory: directory)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<50 {
                group.addTask { try await store.appendRun(run("job", at: TimeInterval(index), id: "r\(index)")) }
            }
            try await group.waitForAll()
        }
        let ids = Set(try await store.loadRuns(jobID: "job", limit: 100).map(\.id))
        #expect(ids == Set((0..<50).map { "r\($0)" }))
    }

    @Test("FileAutomationStore decodes second-precision timestamps and rejects corrupt files")
    func fileStoreDecodingEdges() async throws {
        let directory = makeAutomationTempDirectory("decode")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FileAutomationStore(directory: directory)
        let runsJSON = """
        [{"finishedAt":"2024-01-01T00:00:05Z","id":"r","jobID":"j","reason":"manual","startedAt":"2024-01-01T00:00:00+07:00","status":"succeeded"}]
        """
        try Data(runsJSON.utf8).write(to: directory.appendingPathComponent("automation-runs.json"))
        let loaded = try #require(try await store.loadRuns(jobID: "j", limit: 1).first)
        #expect(loaded.startedAt == Date(timeIntervalSince1970: 1_704_042_000))
        #expect(loaded.finishedAt == Date(timeIntervalSince1970: 1_704_067_205))

        try Data(#"[{"finishedAt":"yesterday","id":"r","jobID":"j","reason":"x","startedAt":"now","status":"succeeded"}]"#.utf8)
            .write(to: directory.appendingPathComponent("automation-runs.json"))
        await #expect(throws: DecodingError.self) {
            _ = try await store.loadRuns(jobID: nil, limit: 1)
        }
        await #expect(throws: DecodingError.self) {
            try await store.appendRun(run("j", at: 1))
        }

        try Data("not json".utf8).write(to: directory.appendingPathComponent("automation-jobs.json"))
        await #expect(throws: DecodingError.self) {
            _ = try await store.loadJobs()
        }
    }

    @Test("FileAutomationStore is usable through the AutomationStore existential")
    func storeExistential() async throws {
        let directory = makeAutomationTempDirectory("existential")
        defer { try? FileManager.default.removeItem(at: directory) }
        let stores: [any AutomationStore] = [InMemoryAutomationStore(), try FileAutomationStore(directory: directory)]
        for store in stores {
            let job = AutomationJob(id: "x", name: "x", actionKey: "k", trigger: .externalEvent(named: "e"))
            try await store.saveJobs([job])
            try await store.appendRun(run("x", at: 1, id: "rx"))
            #expect(try await store.loadJobs().map(\.id) == ["x"])
            #expect(try await store.loadRuns(jobID: "x", limit: 5).map(\.id) == ["rx"])
        }
    }
}
