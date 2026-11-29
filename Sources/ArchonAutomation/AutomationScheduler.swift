import Foundation

public protocol AutomationActionHandler: Sendable {
    func perform(job: AutomationJob) async throws -> String
}

public struct ClosureAutomationHandler: AutomationActionHandler {
    private let closure: @Sendable (AutomationJob) async throws -> String

    public init(_ closure: @escaping @Sendable (AutomationJob) async throws -> String) {
        self.closure = closure
    }

    public func perform(job: AutomationJob) async throws -> String {
        try await closure(job)
    }
}

/// Durable automation scheduler. It owns trigger evaluation, persistence,
/// recovery, cancellation of its own loop, and run records. It does not claim
/// to keep code executing after process termination: hosts restart it during
/// app launch or an OS background refresh, then missed durable jobs recover.
public actor AutomationScheduler {
    private let store: any AutomationStore
    private let handlers: [String: any AutomationActionHandler]
    private let pollInterval: TimeInterval

    private var jobs: [String: AutomationJob] = [:]
    private var jobEpochs: [String: Int] = [:]
    private var nextJobEpoch = 0
    private var loaded = false
    private var loopTask: Task<Void, Never>?
    private var isProcessing = false
    private var runningJobIDs: Set<String> = []
    private var jobMutationInUse = false
    private var jobMutationWaiters: [CheckedContinuation<Void, Never>] = []
    private var jobLoadInUse = false
    private var jobLoadWaiters: [CheckedContinuation<Void, Never>] = []

    public init(
        store: any AutomationStore,
        handlers: [String: any AutomationActionHandler],
        pollInterval: TimeInterval = 5
    ) {
        self.store = store
        self.handlers = handlers
        self.pollInterval = max(0.05, pollInterval)
    }

    public func start() async {
        guard loopTask == nil else { return }
        try? await ensureLoaded()
        let interval = pollInterval
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.processDueJobs()
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, interval) * 1_000_000_000))
            }
        }
    }

    public func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    @discardableResult
    public func schedule(_ job: AutomationJob) async throws -> AutomationJob {
        var valid = try job.validated()
        if valid.nextRunAt == nil {
            valid.nextRunAt = initialNextRun(for: valid.trigger)
        }
        valid.updatedAt = Date()
        try await ensureLoaded()
        return try await withJobMutationLock {
            var prospective = jobs
            prospective[valid.id] = valid
            try await persistJobs(prospective)
            _ = newEpoch(for: valid.id)
            return valid
        }
    }

    public func job(id: String) async throws -> AutomationJob? {
        try await ensureLoaded()
        return jobs[id]
    }

    public func allJobs() async throws -> [AutomationJob] {
        try await ensureLoaded()
        return jobs.values.sorted { $0.createdAt < $1.createdAt }
    }

    public func pauseJob(id: String) async throws {
        try await setStatus(.paused, jobID: id)
    }

    public func resumeJob(id: String) async throws {
        try await ensureLoaded()
        try await withJobMutationLock {
            guard var job = jobs[id] else { return }
            job.status = .active
            if job.nextRunAt == nil {
                job.nextRunAt = initialNextRun(for: job.trigger)
            }
            job.updatedAt = Date()
            var prospective = jobs
            prospective[id] = job
            try await persistJobs(prospective)
            _ = newEpoch(for: id)
        }
    }

    public func cancelJob(id: String) async throws {
        try await setStatus(.cancelled, jobID: id)
    }

    public func deleteJob(id: String) async throws {
        try await ensureLoaded()
        try await withJobMutationLock {
            var prospective = jobs
            prospective.removeValue(forKey: id)
            try await persistJobs(prospective)
            _ = newEpoch(for: id)
        }
    }

    public func runs(jobID: String? = nil, limit: Int = 100) async throws -> [AutomationRun] {
        try await store.loadRuns(jobID: jobID, limit: limit)
    }

    /// Host-facing event ingress for triggers the package cannot own, such as
    /// "calendarEventStarted" or a custom app intent firing.
    public func emitEvent(named name: String, at date: Date = Date()) async {
        try? await ensureLoaded()
        let matching = jobs.values.filter {
            $0.status == .active && $0.trigger.kind == .externalEvent && $0.trigger.eventName == name
        }.sorted { $0.createdAt < $1.createdAt }
        for job in matching {
            await execute(job, reason: "event:\(name)", now: date)
        }
    }

    /// Deterministic scheduler tick. Public so tests, previews, and background
    /// refresh handlers can process work without relying on wall-clock sleeps.
    public func processDueJobs(now: Date = Date()) async {
        try? await ensureLoaded()
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }

        await processFileTriggers(now: now)

        let due = jobs.values.filter { job in
            guard job.status == .active else { return false }
            switch job.trigger.kind {
            case .once, .repeating:
                return (job.nextRunAt ?? .distantFuture) <= now
            case .fileChanged, .externalEvent:
                return false
            }
        }.sorted { ($0.nextRunAt ?? .distantFuture) < ($1.nextRunAt ?? .distantFuture) }

        for job in due {
            await execute(job, reason: "schedule", now: now)
        }
    }

    private func processFileTriggers(now: Date) async {
        let fileJobs = jobs.values.filter {
            $0.status == .active && $0.trigger.kind == .fileChanged
        }.sorted { $0.createdAt < $1.createdAt }

        for job in fileJobs {
            guard let path = job.trigger.path else { continue }
            let key = "modificationDate"
            let timestamp = modificationDate(path: path)
                .map { String($0.timeIntervalSince1970) } ?? "missing"
            guard let current = jobs[job.id] else { continue }

            if current.triggerState[key] == nil {
                try? await withJobMutationLock {
                    guard var latest = jobs[job.id],
                          latest.status == .active,
                          latest.trigger == job.trigger,
                          latest.triggerState[key] == nil else { return }
                    latest.triggerState[key] = timestamp
                    latest.updatedAt = now
                    var prospective = jobs
                    prospective[latest.id] = latest
                    try await persistJobs(prospective)
                }
                continue
            }

            if current.triggerState[key] != timestamp {
                await execute(
                    current,
                    reason: "fileChanged:\(path)",
                    now: now,
                    triggerStateUpdate: [key: timestamp]
                )
            }
        }
    }

    private func execute(
        _ job: AutomationJob,
        reason: String,
        now: Date,
        triggerStateUpdate: [String: String] = [:]
    ) async {
        guard var actionJob = jobs[job.id], actionJob.status == .active else { return }
        guard !runningJobIDs.contains(actionJob.id) else { return }
        runningJobIDs.insert(actionJob.id)
        defer { runningJobIDs.remove(actionJob.id) }
        let epoch = jobEpochs[job.id]
        if reason == "schedule" {
            switch actionJob.trigger.kind {
            case .once, .repeating:
                guard let nextRunAt = actionJob.nextRunAt, nextRunAt <= now else { return }
            case .fileChanged, .externalEvent:
                return
            }
        }
        actionJob.triggerState.merge(triggerStateUpdate) { _, new in new }

        let startedAt = Date()
        var status: AutomationRunStatus = .succeeded
        var output: String?
        var errorText: String?

        do {
            guard let handler = handlers[actionJob.actionKey] else {
                throw AutomationError.missingHandler(actionJob.actionKey)
            }
            output = Self.boundedOutput(try await handler.perform(job: actionJob))
        } catch is CancellationError {
            status = .cancelled
            errorText = "cancelled"
        } catch {
            status = .failed
            errorText = error.localizedDescription
        }

        let finishedAt = Date()
        let run = AutomationRun(
            jobID: actionJob.id,
            startedAt: startedAt,
            finishedAt: finishedAt,
            status: status,
            reason: reason,
            output: output,
            error: errorText
        )

        do {
            try await withJobMutationLock {
                guard var completed = jobs[actionJob.id], jobEpochs[actionJob.id] == epoch else {
                    return
                }

                completed.lastRunAt = startedAt
                completed.runCount += 1
                completed.lastError = errorText
                completed.updatedAt = finishedAt

                if status == .cancelled {
                    completed.status = .active
                } else {
                    completed.triggerState.merge(triggerStateUpdate) { _, new in new }
                    switch completed.trigger.kind {
                    case .once:
                        completed.nextRunAt = nil
                        completed.status = status == .succeeded ? .completed : .failed
                    case .repeating:
                        completed.status = .active
                        completed.nextRunAt = nextRepeatingDate(
                            after: now,
                            current: actionJob.nextRunAt,
                            interval: completed.trigger.interval ?? 0
                        )
                    case .fileChanged, .externalEvent:
                        completed.status = .active
                    }
                }

                var prospective = jobs
                prospective[completed.id] = completed
                try await persistJobs(prospective)
            }
            try? await store.appendRun(run)
        } catch {
            // Keep the durable job due when its completion state cannot be
            // persisted. Appending only a run record would make recovery less
            // visible without making the side effect exactly-once.
        }
    }

    private func nextRepeatingDate(after now: Date, current: Date?, interval: TimeInterval) -> Date? {
        guard interval.isFinite, interval > 0 else { return nil }
        let base = current ?? now
        var next = base.addingTimeInterval(interval)
        if next <= now {
            let elapsedSlots = (now.timeIntervalSince(base) / interval).rounded(.down)
            next = base.addingTimeInterval((elapsedSlots + 1) * interval)
            if next <= now { next = next.addingTimeInterval(interval) }
            // Intervals below Date's resolution cannot advance past `now`.
            if next <= now { next = Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.nextUp) }
        }
        return next
    }

    private func initialNextRun(for trigger: AutomationTrigger) -> Date? {
        switch trigger.kind {
        case .once, .repeating:
            return trigger.date
        case .fileChanged, .externalEvent:
            return nil
        }
    }

    private func setStatus(_ status: AutomationJobStatus, jobID: String) async throws {
        try await ensureLoaded()
        try await withJobMutationLock {
            guard var job = jobs[jobID] else { return }
            job.status = status
            job.updatedAt = Date()
            if status == .cancelled { job.nextRunAt = nil }
            var prospective = jobs
            prospective[jobID] = job
            try await persistJobs(prospective)
            _ = newEpoch(for: jobID)
        }
    }

    private func ensureLoaded() async throws {
        guard !loaded else { return }
        await acquireJobLoadTurn()
        defer { releaseJobLoadTurn() }
        guard !loaded else { return }
        for job in try await store.loadJobs() {
            jobs[job.id] = job
            ensureEpoch(for: job.id)
        }
        loaded = true
    }

    private func acquireJobLoadTurn() async {
        if !jobLoadInUse {
            jobLoadInUse = true
            return
        }
        await withCheckedContinuation { continuation in
            jobLoadWaiters.append(continuation)
        }
    }

    private func releaseJobLoadTurn() {
        if jobLoadWaiters.isEmpty {
            jobLoadInUse = false
        } else {
            jobLoadWaiters.removeFirst().resume()
        }
    }

    private func withJobMutationLock<T>(_ operation: () async throws -> T) async throws -> T {
        await acquireJobMutationTurn()
        defer { releaseJobMutationTurn() }
        return try await operation()
    }

    private func acquireJobMutationTurn() async {
        if !jobMutationInUse {
            jobMutationInUse = true
            return
        }
        await withCheckedContinuation { continuation in
            jobMutationWaiters.append(continuation)
        }
    }

    private func releaseJobMutationTurn() {
        if jobMutationWaiters.isEmpty {
            jobMutationInUse = false
        } else {
            jobMutationWaiters.removeFirst().resume()
        }
    }

    private func persistJobs(_ prospective: [String: AutomationJob]) async throws {
        try await store.saveJobs(Array(prospective.values))
        jobs = prospective
    }

    private func ensureEpoch(for id: String) {
        if jobEpochs[id] == nil {
            _ = newEpoch(for: id)
        }
    }

    private func newEpoch(for id: String) -> Int {
        nextJobEpoch += 1
        jobEpochs[id] = nextJobEpoch
        return nextJobEpoch
    }

    private func modificationDate(path: String) -> Date? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }

    private static func boundedOutput(_ output: String) -> String {
        let maximum = 64 * 1024
        guard output.utf8.count > maximum else { return output }
        return String(decoding: output.utf8.prefix(maximum), as: UTF8.self) + "\n[output truncated]"
    }
}
