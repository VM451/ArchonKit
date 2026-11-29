import Foundation
import Testing
import ArchonAutomation

@Suite("ArchonAutomation model verification")
struct AutomationModelVerificationTests {
    @Test("AutomationError cases expose exact descriptions and equality")
    func errorDescriptionsAndEquality() {
        let invalid = AutomationError.invalidJob("bad")
        let missing = AutomationError.missingHandler("key")
        let store = AutomationError.storeUnavailable("disk")

        #expect(invalid.errorDescription == "Invalid automation job: bad")
        #expect(missing.errorDescription == "No automation action handler is registered for 'key'.")
        #expect(store.errorDescription == "Automation store unavailable: disk")
        #expect(invalid.localizedDescription == "Invalid automation job: bad")
        #expect((missing as Error).localizedDescription == missing.errorDescription)
        #expect(invalid.failureReason == nil)
        #expect(invalid.recoverySuggestion == nil)
        #expect(invalid.helpAnchor == nil)
        #expect(invalid == .invalidJob("bad"))
        #expect(invalid != .invalidJob("other"))
        #expect(invalid != .storeUnavailable("bad"))
        #expect(missing != .invalidJob("key"))
    }

    @Test("Enum raw values are stable persisted identifiers")
    func enumRawValues() throws {
        #expect(AutomationTriggerKind.once.rawValue == "once")
        #expect(AutomationTriggerKind.repeating.rawValue == "repeating")
        #expect(AutomationTriggerKind.fileChanged.rawValue == "fileChanged")
        #expect(AutomationTriggerKind.externalEvent.rawValue == "externalEvent")
        #expect(AutomationTriggerKind(rawValue: "cron") == nil)

        #expect(AutomationJobStatus.active.rawValue == "active")
        #expect(AutomationJobStatus.paused.rawValue == "paused")
        #expect(AutomationJobStatus.completed.rawValue == "completed")
        #expect(AutomationJobStatus.failed.rawValue == "failed")
        #expect(AutomationJobStatus.cancelled.rawValue == "cancelled")
        #expect(AutomationJobStatus(rawValue: "running") == nil)

        #expect(AutomationRunStatus.succeeded.rawValue == "succeeded")
        #expect(AutomationRunStatus.failed.rawValue == "failed")
        #expect(AutomationRunStatus.cancelled.rawValue == "cancelled")
        #expect(AutomationRunStatus(rawValue: "skipped") == nil)

        #expect(Set([AutomationJobStatus.active, .active, .paused]).count == 2)
        #expect(Set([AutomationRunStatus.failed, .failed, .succeeded]).count == 2)
        #expect(Set([AutomationTriggerKind.once, .once, .repeating]).count == 2)
        #expect(AutomationJobStatus.active.hashValue == AutomationJobStatus(rawValue: "active")!.hashValue)
        #expect(AutomationRunStatus.failed.hashValue == AutomationRunStatus(rawValue: "failed")!.hashValue)
        #expect(AutomationTriggerKind.once.hashValue == AutomationTriggerKind(rawValue: "once")!.hashValue)
        #expect(AutomationJobStatus.active != .paused)
        #expect(AutomationRunStatus.succeeded != .cancelled)
        #expect(AutomationTriggerKind.fileChanged != .externalEvent)

        let encoded = try JSONEncoder().encode([AutomationJobStatus.paused])
        #expect(String(decoding: encoded, as: UTF8.self) == "[\"paused\"]")
        let runStatus = try JSONEncoder().encode([AutomationRunStatus.cancelled])
        #expect(String(decoding: runStatus, as: UTF8.self) == "[\"cancelled\"]")
        let kind = try JSONEncoder().encode([AutomationTriggerKind.fileChanged])
        #expect(String(decoding: kind, as: UTF8.self) == "[\"fileChanged\"]")
        #expect(try JSONDecoder().decode([AutomationRunStatus].self, from: Data("[\"succeeded\"]".utf8)) == [.succeeded])
        #expect(try JSONDecoder().decode([AutomationTriggerKind].self, from: Data("[\"externalEvent\"]".utf8)) == [.externalEvent])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([AutomationJobStatus].self, from: Data("[\"running\"]".utf8))
        }
    }

    @Test("Trigger factories populate only their own fields")
    func triggerFactories() {
        let date = Date(timeIntervalSince1970: 1_000)
        let once = AutomationTrigger.once(at: date)
        #expect(once.kind == .once)
        #expect(once.date == date)
        #expect(once.interval == nil && once.path == nil && once.eventName == nil)

        let repeating = AutomationTrigger.repeating(every: 60, startingAt: date)
        #expect(repeating.kind == .repeating)
        #expect(repeating.date == date)
        #expect(repeating.interval == 60)
        #expect(repeating.path == nil && repeating.eventName == nil)

        let before = Date()
        let defaultStart = AutomationTrigger.repeating(every: 5)
        let after = Date()
        #expect(defaultStart.date.map { $0 >= before && $0 <= after } == true)

        let file = AutomationTrigger.fileChanged(path: "/tmp/watched")
        #expect(file.kind == .fileChanged)
        #expect(file.path == "/tmp/watched")
        #expect(file.date == nil && file.interval == nil && file.eventName == nil)

        let event = AutomationTrigger.externalEvent(named: "calendar")
        #expect(event.kind == .externalEvent)
        #expect(event.eventName == "calendar")
        #expect(event.date == nil && event.interval == nil && event.path == nil)

        #expect(once == .once(at: date))
        #expect(once != .once(at: date.addingTimeInterval(1)))
        #expect(file != .fileChanged(path: "/tmp/other"))
    }

    @Test("Valid triggers validate to themselves")
    func validTriggersValidate() throws {
        let triggers: [AutomationTrigger] = [
            .once(at: Date(timeIntervalSince1970: 0)),
            .repeating(every: 0.001, startingAt: Date()),
            .fileChanged(path: "relative/path"),
            .externalEvent(named: "e")
        ]
        for trigger in triggers {
            #expect(try trigger.validated() == trigger)
        }
    }

    @Test("Invalid triggers throw invalidJob with specific reasons")
    func invalidTriggersThrow() throws {
        #expect(throws: AutomationError.invalidJob("repeating trigger requires a positive interval")) {
            try AutomationTrigger.repeating(every: 0).validated()
        }
        #expect(throws: AutomationError.invalidJob("repeating trigger requires a positive interval")) {
            try AutomationTrigger.repeating(every: -1).validated()
        }
        #expect(throws: AutomationError.invalidJob("repeating trigger requires a positive interval")) {
            try AutomationTrigger.repeating(every: .nan).validated()
        }
        #expect(throws: AutomationError.invalidJob("repeating trigger requires a positive interval")) {
            try AutomationTrigger.repeating(every: .infinity).validated()
        }
        #expect(throws: AutomationError.invalidJob("fileChanged trigger requires a path")) {
            try AutomationTrigger.fileChanged(path: "").validated()
        }
        #expect(throws: AutomationError.invalidJob("externalEvent trigger requires an event name")) {
            try AutomationTrigger.externalEvent(named: "").validated()
        }

        let decoder = JSONDecoder()
        let onceWithoutDate = try decoder.decode(AutomationTrigger.self, from: Data(#"{"kind":"once"}"#.utf8))
        #expect(throws: AutomationError.invalidJob("once trigger requires a date")) {
            try onceWithoutDate.validated()
        }
        let repeatingWithoutDate = try decoder.decode(AutomationTrigger.self, from: Data(#"{"kind":"repeating","interval":5}"#.utf8))
        #expect(throws: AutomationError.invalidJob("repeating trigger requires a start date")) {
            try repeatingWithoutDate.validated()
        }
        let fileWithoutPath = try decoder.decode(AutomationTrigger.self, from: Data(#"{"kind":"fileChanged"}"#.utf8))
        #expect(throws: AutomationError.invalidJob("fileChanged trigger requires a path")) {
            try fileWithoutPath.validated()
        }
        let eventWithoutName = try decoder.decode(AutomationTrigger.self, from: Data(#"{"kind":"externalEvent"}"#.utf8))
        #expect(throws: AutomationError.invalidJob("externalEvent trigger requires an event name")) {
            try eventWithoutName.validated()
        }
        #expect(throws: DecodingError.self) {
            try decoder.decode(AutomationTrigger.self, from: Data(#"{"kind":"cron"}"#.utf8))
        }
    }

    @Test("Trigger Codable round-trips every kind")
    func triggerCodableRoundTrip() throws {
        let triggers: [AutomationTrigger] = [
            .once(at: Date(timeIntervalSince1970: 12)),
            .repeating(every: 30, startingAt: Date(timeIntervalSince1970: 99)),
            .fileChanged(path: "/a/b"),
            .externalEvent(named: "x")
        ]
        let data = try JSONEncoder().encode(triggers)
        #expect(try JSONDecoder().decode([AutomationTrigger].self, from: data) == triggers)
    }

    @Test("AutomationJob init applies documented defaults")
    func jobDefaults() {
        let before = Date()
        let job = AutomationJob(name: "n", actionKey: "k", trigger: .externalEvent(named: "e"))
        let after = Date()
        #expect(UUID(uuidString: job.id) != nil)
        #expect(job.id != AutomationJob(name: "n", actionKey: "k", trigger: .externalEvent(named: "e")).id)
        #expect(job.name == "n")
        #expect(job.actionKey == "k")
        #expect(job.payloadJSON == "{}")
        #expect(job.trigger == .externalEvent(named: "e"))
        #expect(job.status == .active)
        #expect(job.nextRunAt == nil)
        #expect(job.createdAt >= before && job.createdAt <= after)
        #expect(job.updatedAt >= before && job.updatedAt <= after)
        #expect(job.lastRunAt == nil)
        #expect(job.runCount == 0)
        #expect(job.lastError == nil)
        #expect(job.triggerState.isEmpty)
        #expect(AutomationJob.maximumPayloadBytes == 262_144)
    }

    @Test("AutomationJob init stores every explicit field and round-trips through Codable")
    func jobExplicitFieldsCodable() throws {
        let job = AutomationJob(
            id: "fixed",
            name: "name",
            actionKey: "action",
            payloadJSON: #"{"a":1}"#,
            trigger: .repeating(every: 10, startingAt: Date(timeIntervalSince1970: 5)),
            status: .paused,
            nextRunAt: Date(timeIntervalSince1970: 15),
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 2),
            lastRunAt: Date(timeIntervalSince1970: 3),
            runCount: 7,
            lastError: "boom",
            triggerState: ["k": "v"]
        )
        #expect(job.id == "fixed")
        #expect(job.payloadJSON == #"{"a":1}"#)
        #expect(job.status == .paused)
        #expect(job.nextRunAt == Date(timeIntervalSince1970: 15))
        #expect(job.lastRunAt == Date(timeIntervalSince1970: 3))
        #expect(job.runCount == 7)
        #expect(job.lastError == "boom")
        #expect(job.triggerState == ["k": "v"])

        let decoded = try JSONDecoder().decode(AutomationJob.self, from: JSONEncoder().encode(job))
        #expect(decoded == job)
        var mutated = decoded
        mutated.runCount += 1
        #expect(mutated != job)
    }

    @Test("AutomationJob.validated accepts valid jobs and rejects empty identity fields")
    func jobValidationIdentity() throws {
        let valid = AutomationJob(name: "n", actionKey: "k", payloadJSON: #"{"nested":{"x":[1,2]}}"#, trigger: .externalEvent(named: "e"))
        #expect(try valid.validated() == valid)

        #expect(throws: AutomationError.invalidJob("name must not be empty")) {
            try AutomationJob(name: "", actionKey: "k", trigger: .externalEvent(named: "e")).validated()
        }
        #expect(throws: AutomationError.invalidJob("name must not be empty")) {
            try AutomationJob(name: " \n\t", actionKey: "k", trigger: .externalEvent(named: "e")).validated()
        }
        #expect(throws: AutomationError.invalidJob("actionKey must not be empty")) {
            try AutomationJob(name: "n", actionKey: "  ", trigger: .externalEvent(named: "e")).validated()
        }
        #expect(throws: AutomationError.invalidJob("fileChanged trigger requires a path")) {
            try AutomationJob(name: "n", actionKey: "k", trigger: .fileChanged(path: "")).validated()
        }
    }

    @Test("AutomationJob.validated rejects every non-object payload with invalidJob")
    func jobValidationPayloadShape() {
        for payload in ["[]", "null", "1", "\"text\"", "{", "", "not json", "{\"a\":}"] {
            #expect(throws: AutomationError.invalidJob("payloadJSON must be a valid JSON object"), "payload: \(payload)") {
                try AutomationJob(name: "n", actionKey: "k", payloadJSON: payload, trigger: .externalEvent(named: "e")).validated()
            }
        }
    }

    @Test("AutomationJob payload limit is inclusive at 256 KiB")
    func jobValidationPayloadLimit() throws {
        let overhead = #"{"k":""}"#.utf8.count
        let exact = #"{"k":""# + String(repeating: "x", count: AutomationJob.maximumPayloadBytes - overhead) + #""}"#
        #expect(exact.utf8.count == AutomationJob.maximumPayloadBytes)
        let job = AutomationJob(name: "n", actionKey: "k", payloadJSON: exact, trigger: .externalEvent(named: "e"))
        #expect(try job.validated().payloadJSON.utf8.count == AutomationJob.maximumPayloadBytes)

        let tooLarge = #"{"k":""# + String(repeating: "x", count: AutomationJob.maximumPayloadBytes - overhead + 1) + #""}"#
        #expect(throws: AutomationError.invalidJob("payloadJSON exceeds 256 KiB")) {
            try AutomationJob(name: "n", actionKey: "k", payloadJSON: tooLarge, trigger: .externalEvent(named: "e")).validated()
        }
    }

    @Test("AutomationRun init stores fields, defaults, and round-trips through Codable")
    func runFieldsAndCodable() throws {
        let before = Date()
        let run = AutomationRun(jobID: "job", startedAt: Date(timeIntervalSince1970: 1), status: .failed, reason: "schedule")
        let after = Date()
        #expect(UUID(uuidString: run.id) != nil)
        #expect(run.jobID == "job")
        #expect(run.startedAt == Date(timeIntervalSince1970: 1))
        #expect(run.finishedAt >= before && run.finishedAt <= after)
        #expect(run.status == .failed)
        #expect(run.reason == "schedule")
        #expect(run.output == nil)
        #expect(run.error == nil)

        let explicit = AutomationRun(
            id: "r", jobID: "j", startedAt: Date(timeIntervalSince1970: 1), finishedAt: Date(timeIntervalSince1970: 2),
            status: .succeeded, reason: "event:x", output: "out", error: "err"
        )
        #expect(explicit.id == "r" && explicit.output == "out" && explicit.error == "err")
        #expect(explicit.finishedAt == Date(timeIntervalSince1970: 2))
        let decoded = try JSONDecoder().decode(AutomationRun.self, from: JSONEncoder().encode(explicit))
        #expect(decoded == explicit)
        #expect(decoded != run)
    }

    @Test("ClosureAutomationHandler forwards the job and propagates results and errors")
    func closureHandler() async throws {
        let job = AutomationJob(id: "j1", name: "n", actionKey: "k", payloadJSON: #"{"v":2}"#, trigger: .externalEvent(named: "e"))
        let handler = ClosureAutomationHandler { job in "\(job.id):\(job.payloadJSON)" }
        #expect(try await handler.perform(job: job) == #"j1:{"v":2}"#)

        let failing = ClosureAutomationHandler { _ in throw AutomationError.storeUnavailable("x") }
        await #expect(throws: AutomationError.storeUnavailable("x")) {
            try await failing.perform(job: job)
        }
        let existential: any AutomationActionHandler = handler
        #expect(try await existential.perform(job: job).hasPrefix("j1:"))
    }
}
