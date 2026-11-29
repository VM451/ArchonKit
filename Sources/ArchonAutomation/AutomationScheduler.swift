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
    private var loaded = false
    private var loopTask: Task<Void, Never>?
    private var isProcessing = false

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
        jobs[valid.id] = valid
        try await persistJobs()
        return valid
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
        guard var job = jobs[id] else { return }
        job.status = .active
        if job.nextRunAt == nil {
            job.nextRunAt = initialNextRun(for: job.trigger)
        }
        job.updatedAt = Date()
        jobs[id] = job
        try await persistJobs()
    }

    public func cancelJob(id: String) async throws {
        try await setStatus(.cancelled, jobID: id)
    }

    public func deleteJob(id: String) async throws {
        try await ensureLoaded()
        jobs.removeValue(forKey: id)
        try await persistJobs()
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
            guard var current = jobs[job.id] else { continue }

            if current.triggerState[key] == nil {
                current.triggerState[key] = timestamp
                current.updatedAt = now
                jobs[current.id] = current
                try? await persistJobs()
                continue
            }

            if current.triggerState[key] != timestamp {
                current.triggerState[key] = timestamp
                current.updatedAt = now
                jobs[current.id] = current
                try? await persistJobs()
                await execute(current, reason: "fileChanged:\(path)", now: now)
            }
        }
    }

    private func execute(_ job: AutomationJob, reason: String, now: Date) async {
        guard var current = jobs[job.id], current.status == .active else { return }
        let startedAt = Date()
        var status: AutomationRunStatus = .succeeded
        var output: String?
        var errorText: String?

        do {
            guard let handler = handlers[current.actionKey] else {
                throw AutomationError.missingHandler(current.actionKey)
            }
            output = Self.boundedOutput(try await handler.perform(job: current))
        } catch is CancellationError {
            status = .cancelled
            errorText = "cancelled"
        } catch {
            status = .failed
            errorText = error.localizedDescription
        }

        let finishedAt = Date()
        current.lastRunAt = startedAt
        current.runCount += 1
        current.lastError = errorText
        current.updatedAt = finishedAt

        switch current.trigger.kind {
        case .once:
            current.nextRunAt = nil
            current.status = status == .succeeded ? .completed : (status == .cancelled ? .cancelled : .failed)
        case .repeating:
            if status != .cancelled {
                current.status = .active
                current.nextRunAt = nextRepeatingDate(after: now, current: current.nextRunAt, interval: current.trigger.interval ?? 0)
            } else {
                current.status = .cancelled
                current.nextRunAt = nil
            }
        case .fileChanged, .externalEvent:
            if status != .cancelled {
                current.status = .active
            } else {
                current.status = .cancelled
            }
        }

        jobs[current.id] = current
        let run = AutomationRun(
            jobID: current.id,
            startedAt: startedAt,
            finishedAt: finishedAt,
            status: status,
            reason: reason,
            output: output,
            error: errorText
        )
        try? await store.appendRun(run)
        try? await persistJobs()
    }

    private func nextRepeatingDate(after now: Date, current: Date?, interval: TimeInterval) -> Date? {
        guard interval > 0 else { return nil }
        var next = current ?? now
        repeat {
            next.addTimeInterval(interval)
        } while next <= now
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
        guard var job = jobs[jobID] else { return }
        job.status = status
        job.updatedAt = Date()
        if status == .cancelled { job.nextRunAt = nil }
        jobs[jobID] = job
        try await persistJobs()
    }

    private func ensureLoaded() async throws {
        guard !loaded else { return }
        for job in try await store.loadJobs() {
            jobs[job.id] = job
        }
        loaded = true
    }

    private func persistJobs() async throws {
        try await store.saveJobs(Array(jobs.values))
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
