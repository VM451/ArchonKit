import Foundation

public enum AutomationError: Error, LocalizedError, Equatable, Sendable {
    case invalidJob(String)
    case missingHandler(String)
    case storeUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJob(let reason): "Invalid automation job: \(reason)"
        case .missingHandler(let key): "No automation action handler is registered for '\(key)'."
        case .storeUnavailable(let reason): "Automation store unavailable: \(reason)"
        }
    }
}

public enum AutomationTriggerKind: String, Codable, Sendable, Equatable {
    case once
    case repeating
    case fileChanged
    case externalEvent
}

/// Declarative trigger for durable automation. OS background launch remains a
/// host responsibility; persisted jobs are recovered when the host restarts
/// the scheduler.
public struct AutomationTrigger: Codable, Sendable, Equatable {
    public let kind: AutomationTriggerKind
    public let date: Date?
    public let interval: TimeInterval?
    public let path: String?
    public let eventName: String?

    private init(kind: AutomationTriggerKind, date: Date? = nil, interval: TimeInterval? = nil, path: String? = nil, eventName: String? = nil) {
        self.kind = kind
        self.date = date
        self.interval = interval
        self.path = path
        self.eventName = eventName
    }

    public static func once(at date: Date) -> AutomationTrigger {
        AutomationTrigger(kind: .once, date: date)
    }

    public static func repeating(every interval: TimeInterval, startingAt date: Date = Date()) -> AutomationTrigger {
        AutomationTrigger(kind: .repeating, date: date, interval: interval)
    }

    public static func fileChanged(path: String) -> AutomationTrigger {
        AutomationTrigger(kind: .fileChanged, path: path)
    }

    public static func externalEvent(named name: String) -> AutomationTrigger {
        AutomationTrigger(kind: .externalEvent, eventName: name)
    }

    public func validated() throws -> AutomationTrigger {
        switch kind {
        case .once:
            guard date != nil else { throw AutomationError.invalidJob("once trigger requires a date") }
        case .repeating:
            guard let interval, interval.isFinite, interval > 0 else { throw AutomationError.invalidJob("repeating trigger requires a positive interval") }
            guard date != nil else { throw AutomationError.invalidJob("repeating trigger requires a start date") }
        case .fileChanged:
            guard let path, !path.isEmpty else { throw AutomationError.invalidJob("fileChanged trigger requires a path") }
        case .externalEvent:
            guard let eventName, !eventName.isEmpty else { throw AutomationError.invalidJob("externalEvent trigger requires an event name") }
        }
        return self
    }
}

public enum AutomationJobStatus: String, Codable, Sendable, Equatable {
    case active
    case paused
    case completed
    case failed
    case cancelled
}

/// Durable unit of automation. `actionKey` names a host-registered handler;
/// the payload is bounded JSON text owned by that handler.
public struct AutomationJob: Codable, Sendable, Equatable, Identifiable {
    public static let maximumPayloadBytes = 256 * 1024

    public let id: String
    public var name: String
    public var actionKey: String
    public var payloadJSON: String
    public var trigger: AutomationTrigger
    public var status: AutomationJobStatus
    public var nextRunAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var lastRunAt: Date?
    public var runCount: Int
    public var lastError: String?
    /// Trigger-local durable state, such as a file modification timestamp.
    public var triggerState: [String: String]

    public init(
        id: String = UUID().uuidString,
        name: String,
        actionKey: String,
        payloadJSON: String = "{}",
        trigger: AutomationTrigger,
        status: AutomationJobStatus = .active,
        nextRunAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastRunAt: Date? = nil,
        runCount: Int = 0,
        lastError: String? = nil,
        triggerState: [String: String] = [:]
    ) {
        self.id = id
        self.name = name
        self.actionKey = actionKey
        self.payloadJSON = payloadJSON
        self.trigger = trigger
        self.status = status
        self.nextRunAt = nextRunAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastRunAt = lastRunAt
        self.runCount = runCount
        self.lastError = lastError
        self.triggerState = triggerState
    }

    public func validated() throws -> AutomationJob {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AutomationError.invalidJob("name must not be empty")
        }
        guard !actionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AutomationError.invalidJob("actionKey must not be empty")
        }
        guard payloadJSON.utf8.count <= Self.maximumPayloadBytes else {
            throw AutomationError.invalidJob("payloadJSON exceeds 256 KiB")
        }
        guard JSONSerialization.isValidJSONObject(try decodedPayloadObject()) else {
            throw AutomationError.invalidJob("payloadJSON must be a valid JSON object")
        }
        _ = try trigger.validated()
        return self
    }

    private func decodedPayloadObject() throws -> Any {
        guard let data = payloadJSON.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AutomationError.invalidJob("payloadJSON must be a valid JSON object")
        }
        return object
    }
}

public enum AutomationRunStatus: String, Codable, Sendable, Equatable {
    case succeeded
    case failed
    case cancelled
}

public struct AutomationRun: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let jobID: String
    public let startedAt: Date
    public let finishedAt: Date
    public let status: AutomationRunStatus
    public let reason: String
    public let output: String?
    public let error: String?

    public init(
        id: String = UUID().uuidString,
        jobID: String,
        startedAt: Date,
        finishedAt: Date = Date(),
        status: AutomationRunStatus,
        reason: String,
        output: String? = nil,
        error: String? = nil
    ) {
        self.id = id
        self.jobID = jobID
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.status = status
        self.reason = reason
        self.output = output
        self.error = error
    }
}
