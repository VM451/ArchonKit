import Foundation

public protocol AutomationStore: Sendable {
    func loadJobs() async throws -> [AutomationJob]
    func saveJobs(_ jobs: [AutomationJob]) async throws
    func appendRun(_ run: AutomationRun) async throws
    func loadRuns(jobID: String?, limit: Int) async throws -> [AutomationRun]
}

/// JSON-file-backed durable store. Writes are atomic snapshots, so a process
/// exit either preserves the previous complete state or the new complete state.
/// This is appropriate for personal-device automation scale; high-volume hosts
/// can inject a database-backed `AutomationStore`.
public actor FileAutomationStore: AutomationStore {
    private let jobsURL: URL
    private let runsURL: URL
    private let fileManager = FileManager.default
    private let maximumStoredRuns: Int

    public init(directory: URL, maximumStoredRuns: Int = 5_000) throws {
        self.jobsURL = directory.appendingPathComponent("automation-jobs.json")
        self.runsURL = directory.appendingPathComponent("automation-runs.json")
        self.maximumStoredRuns = max(100, maximumStoredRuns)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func loadJobs() async throws -> [AutomationJob] {
        guard fileManager.fileExists(atPath: jobsURL.path) else { return [] }
        return try decoder().decode([AutomationJob].self, from: Data(contentsOf: jobsURL))
    }

    public func saveJobs(_ jobs: [AutomationJob]) async throws {
        let sorted = jobs.sorted { $0.id < $1.id }
        let data = try encoder().encode(sorted)
        try data.write(to: jobsURL, options: .atomic)
    }

    public func appendRun(_ run: AutomationRun) async throws {
        var runs = try loadAllRuns()
        runs.append(run)
        if runs.count > maximumStoredRuns {
            runs.removeFirst(runs.count - maximumStoredRuns)
        }
        let data = try encoder().encode(runs)
        try data.write(to: runsURL, options: .atomic)
    }

    public func loadRuns(jobID: String?, limit: Int) async throws -> [AutomationRun] {
        let filtered = try loadAllRuns()
            .filter { jobID == nil || $0.jobID == jobID }
            .sorted { $0.startedAt > $1.startedAt }
        return Array(filtered.prefix(max(0, limit)))
    }

    private func loadAllRuns() throws -> [AutomationRun] {
        guard fileManager.fileExists(atPath: runsURL.path) else { return [] }
        return try decoder().decode([AutomationRun].self, from: Data(contentsOf: runsURL))
    }

    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .formatted(Self.iso8601Formatter(fractionalSeconds: true))
        return encoder
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = Self.iso8601Formatter(fractionalSeconds: true).date(from: text)
                ?? Self.iso8601Formatter(fractionalSeconds: false).date(from: text) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date '\(text)'.")
        }
        return decoder
    }

    private static func iso8601Formatter(fractionalSeconds: Bool) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = fractionalSeconds ? "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX" : "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        return formatter
    }
}

/// Volatile store useful for previews and deterministic tests.
public actor InMemoryAutomationStore: AutomationStore {
    private var jobs: [AutomationJob] = []
    private var runs: [AutomationRun] = []

    public init() {}

    public func loadJobs() async throws -> [AutomationJob] { jobs }

    public func saveJobs(_ jobs: [AutomationJob]) async throws {
        self.jobs = jobs.sorted { $0.id < $1.id }
    }

    public func appendRun(_ run: AutomationRun) async throws {
        runs.append(run)
    }

    public func loadRuns(jobID: String?, limit: Int) async throws -> [AutomationRun] {
        Array(
            runs.filter { jobID == nil || $0.jobID == jobID }
                .sorted { $0.startedAt > $1.startedAt }
                .prefix(max(0, limit))
        )
    }
}
