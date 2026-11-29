import Testing
import Foundation
@testable import ArchonAgent

/// Exercises each service through its protocol existential so the protocol
/// requirement (not only the concrete actor method) is what the test calls.
private func expectUnavailable(
    _ service: String,
    _ capability: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ body: () async throws -> String
) async {
    do {
        let value = try await body()
        Issue.record("expected unavailable error, got \(value)", sourceLocation: sourceLocation)
    } catch let error as ApplePlatformServiceError {
        #expect(error == .unavailable(service: service, capability: capability), sourceLocation: sourceLocation)
    } catch {
        Issue.record("unexpected error \(error)", sourceLocation: sourceLocation)
    }
}

private func expectInvalid(
    _ service: String,
    _ reason: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ body: () async throws -> String
) async {
    do {
        let value = try await body()
        Issue.record("expected invalidRequest error, got \(value)", sourceLocation: sourceLocation)
    } catch let error as ApplePlatformServiceError {
        #expect(error == .invalidRequest(service: service, reason: reason), sourceLocation: sourceLocation)
    } catch {
        Issue.record("unexpected error \(error)", sourceLocation: sourceLocation)
    }
}

@Suite("Verification: Apple platform service contracts")
struct VerificationApplePlatformServicesTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var t1: Date { t0.addingTimeInterval(3_600) }

    @Test("ApplePlatformServiceError descriptions identify service and reason")
    func serviceErrorDescriptions() {
        #expect(ApplePlatformServiceError.unavailable(service: "Mail", capability: "search").errorDescription
                == "Mail search is unavailable until the host app provides an integration.")
        #expect(ApplePlatformServiceError.permissionDenied(service: "Contacts").errorDescription
                == "The host app denied access to Contacts.")
        #expect(ApplePlatformServiceError.invalidRequest(service: "Maps", reason: "bad").errorDescription
                == "Invalid Maps request: bad")
        #expect(ApplePlatformServiceError.permissionDenied(service: "A") != .permissionDenied(service: "B"))
    }

    @Test("UnavailableApplePlatformService fails closed on every protocol requirement")
    func unavailableServiceFailsClosed() async {
        let service = UnavailableApplePlatformService()
        let calendar: any CalendarServiceProtocol = service
        await expectUnavailable("Calendar", "access") { try await calendar.listEvents(startDate: t0, endDate: t1) }
        await expectUnavailable("Calendar", "event creation") { try await calendar.createEvent(title: "x", startDate: t0, endDate: t1, location: nil, notes: nil) }
        await expectUnavailable("Calendar", "free/busy lookup") { try await calendar.findFreeSlots(startDate: t0, endDate: t1, slotDurationMinutes: 30) }
        let reminders: any RemindersServiceProtocol = service
        await expectUnavailable("Reminders", "access") { try await reminders.listReminders(completed: false) }
        await expectUnavailable("Reminders", "creation") { try await reminders.createReminder(title: "x", dueDate: nil, priority: 0, notes: nil) }
        await expectUnavailable("Reminders", "completion") { try await reminders.completeReminder(title: "x") }
        let notes: any NotesServiceProtocol = service
        await expectUnavailable("Notes", "search") { try await notes.searchNotes(query: "q") }
        await expectUnavailable("Notes", "creation") { try await notes.createNote(title: "t", body: "b") }
        await expectUnavailable("Notes", "reading") { try await notes.readNote(title: "t") }
        let contacts: any ContactsServiceProtocol = service
        await expectUnavailable("Contacts", "search") { try await contacts.searchContacts(query: "q") }
        await expectUnavailable("Contacts", "lookup") { try await contacts.getContactDetails(name: "n") }
        let mail: any MailServiceProtocol = service
        await expectUnavailable("Mail", "drafting") { try await mail.draftEmail(recipient: "r", subject: "s", body: "b") }
        await expectUnavailable("Mail", "search") { try await mail.searchMail(query: "q") }
        let files: any FilesServiceProtocol = service
        await expectUnavailable("Files", "reading") { try await files.readFile(path: "p") }
        await expectUnavailable("Files", "writing") { try await files.writeFile(path: "p", content: "c") }
        await expectUnavailable("Files", "listing") { try await files.listDirectory(path: "p") }
        await expectUnavailable("Files", "metadata") { try await files.fileMetadata(path: "p") }
        let maps: any MapsServiceProtocol = service
        await expectUnavailable("Maps", "place search") { try await maps.searchPlaces(query: "q", near: nil) }
        await expectUnavailable("Maps", "routing") { try await maps.calculateDistance(from: "a", to: "b") }
        let system: any SystemControlServiceProtocol = service
        await expectUnavailable("System control", "battery status") { try await system.getBatteryStatus() }
        await expectUnavailable("System control", "clipboard access") { try await system.getClipboard() }
        await expectUnavailable("System control", "clipboard writes") { try await system.setClipboard(text: "t") }
        await expectUnavailable("System control", "timer scheduling") { try await system.setTimer(durationSeconds: 5, label: nil) }
    }

    @Test("UnavailableApplePlatformServices bundle routes every accessor to the fail-closed service")
    func unavailableBundle() async {
        let provider: any ApplePlatformAccessProvider = UnavailableApplePlatformServices()
        await expectUnavailable("Calendar", "access") { try await provider.calendar.listEvents(startDate: t0, endDate: t1) }
        await expectUnavailable("Reminders", "access") { try await provider.reminders.listReminders(completed: true) }
        await expectUnavailable("Notes", "reading") { try await provider.notes.readNote(title: "t") }
        await expectUnavailable("Contacts", "lookup") { try await provider.contacts.getContactDetails(name: "n") }
        await expectUnavailable("Mail", "search") { try await provider.mail.searchMail(query: "q") }
        await expectUnavailable("Files", "reading") { try await provider.files.readFile(path: "p") }
        await expectUnavailable("Maps", "routing") { try await provider.maps.calculateDistance(from: "a", to: "b") }
        await expectUnavailable("System control", "battery status") { try await provider.systemControl.getBatteryStatus() }

        let concrete = UnavailableApplePlatformServices()
        await expectUnavailable("Calendar", "event creation") { try await concrete.calendar.createEvent(title: "x", startDate: t0, endDate: t1, location: nil, notes: nil) }
        await expectUnavailable("Reminders", "creation") { try await concrete.reminders.createReminder(title: "x", dueDate: nil, priority: 1, notes: nil) }
        await expectUnavailable("Notes", "search") { try await concrete.notes.searchNotes(query: "q") }
        await expectUnavailable("Contacts", "search") { try await concrete.contacts.searchContacts(query: "q") }
        await expectUnavailable("Mail", "drafting") { try await concrete.mail.draftEmail(recipient: "r", subject: "s", body: "b") }
        await expectUnavailable("Files", "writing") { try await concrete.files.writeFile(path: "p", content: "c") }
        await expectUnavailable("Maps", "place search") { try await concrete.maps.searchPlaces(query: "q", near: "n") }
        await expectUnavailable("System control", "timer scheduling") { try await concrete.systemControl.setTimer(durationSeconds: 1, label: "l") }
    }

    @Test("MockCalendarService lists, appends, and reports the empty state")
    func mockCalendar() async throws {
        let empty = MockCalendarService(events: [])
        #expect(try await empty.listEvents(startDate: t0, endDate: t1) == "No scheduled calendar events.")
        #expect(try await empty.createEvent(title: "Standup", startDate: t0, endDate: t1, location: "Room 1", notes: nil) == "Created calendar event: 'Standup'.")
        #expect(try await empty.createEvent(title: "Lunch", startDate: t0, endDate: t1, location: nil, notes: "n") == "Created calendar event: 'Lunch'.")
        #expect(try await empty.listEvents(startDate: t0, endDate: t1) == "Standup at Room 1\n- Lunch")
        #expect(try await empty.findFreeSlots(startDate: t0, endDate: t1, slotDurationMinutes: 60) == "Available free slot: 11:30 AM - 12:30 PM (60 min).")
    }

    @Test("MockRemindersService moves reminders from pending to completed exactly once")
    func mockReminders() async throws {
        let service = MockRemindersService(reminders: ["A"])
        #expect(try await service.listReminders(completed: true) == "No reminders.")
        #expect(try await service.createReminder(title: "B", dueDate: t0, priority: 5, notes: "n") == "Created reminder: 'B' (Priority: 5).")
        #expect(try await service.listReminders(completed: false) == "A\n- B")
        #expect(try await service.completeReminder(title: "A") == "Marked reminder 'A' as completed.")
        #expect(try await service.completeReminder(title: "A") == "Reminder 'A' not found.")
        #expect(try await service.listReminders(completed: true) == "A")
        #expect(try await service.listReminders(completed: false) == "B")
    }

    @Test("MockNotesService searches title and body case-insensitively and overwrites by title")
    func mockNotes() async throws {
        let service = MockNotesService(notes: ["Plan": "Ship Phase One"])
        #expect(try await service.searchNotes(query: "phase") == "Plan: Ship Phase One")
        #expect(try await service.searchNotes(query: "PLAN") == "Plan: Ship Phase One")
        #expect(try await service.searchNotes(query: "absent") == "No notes matching 'absent'.")
        #expect(try await service.readNote(title: "plan") == "Note 'plan' not found.")
        #expect(try await service.createNote(title: "Plan", body: "v2") == "Created Apple Note: 'Plan'.")
        #expect(try await service.readNote(title: "Plan") == "v2")
    }

    @Test("MockContactsService and MockMailService match queries and report misses")
    func mockContactsAndMail() async throws {
        let contacts = MockContactsService(contacts: ["Ada Lovelace": "ada@example.com"])
        #expect(try await contacts.searchContacts(query: "EXAMPLE") == "Ada Lovelace -> ada@example.com")
        #expect(try await contacts.searchContacts(query: "zzz") == "No contacts matching 'zzz'.")
        #expect(try await contacts.getContactDetails(name: "Ada Lovelace") == "ada@example.com")
        #expect(try await contacts.getContactDetails(name: "Ada") == "Contact 'Ada' not found.")

        let mail = MockMailService(mails: ["From: Bob - Subject: Invoice", "From: Eve - Subject: invoice reminder"])
        #expect(try await mail.searchMail(query: "INVOICE") == "From: Bob - Subject: Invoice\n- From: Eve - Subject: invoice reminder")
        #expect(try await mail.searchMail(query: "none") == "No emails matching 'none'.")
        #expect(try await mail.draftEmail(recipient: "a@b.c", subject: "Hi", body: "Body") == "Successfully created Mail draft to 'a@b.c' with subject 'Hi'.")
        // Drafts are not delivered into the searchable inbox.
        #expect(try await mail.searchMail(query: "a@b.c") == "No emails matching 'a@b.c'.")
    }

    @Test("MockFilesService stores, lists, and reports UTF-8 byte sizes")
    func mockFiles() async throws {
        let service = MockFilesService(storage: [:])
        #expect(try await service.readFile(path: "a.txt") == "File not found at 'a.txt'.")
        #expect(try await service.fileMetadata(path: "a.txt") == "File not found.")
        #expect(try await service.listDirectory(path: "/") == "")
        #expect(try await service.writeFile(path: "a.txt", content: "héllo") == "Successfully saved 6 bytes to 'a.txt'.")
        #expect(try await service.readFile(path: "a.txt") == "héllo")
        #expect(try await service.fileMetadata(path: "a.txt") == "Path: a.txt | Size: 6 bytes | Format: UTF-8")
        #expect(try await service.listDirectory(path: "/") == "a.txt")
    }

    @Test("MockMapsService and MockSystemControlService return deterministic host-independent results")
    func mockMapsAndSystem() async throws {
        let maps = MockMapsService(places: ["Cafe": "1 Main St"])
        #expect(try await maps.searchPlaces(query: "main", near: nil) == "Cafe: 1 Main St")
        #expect(try await maps.searchPlaces(query: "museum", near: "Paris") == "Found nearest location for 'museum': 1 Apple Park Way, Cupertino, CA.")
        #expect(try await maps.calculateDistance(from: "A", to: "B") == "Distance from A to B: approx 4.2 miles (9 min driving).")

        let system = MockSystemControlService(batteryStatus: "Battery: 5%")
        #expect(try await system.getBatteryStatus() == "Battery: 5%")
        #expect(try await system.getClipboard() == "Clipboard is empty.")
        #expect(try await system.setClipboard(text: "copied") == "Copied 6 characters to clipboard.")
        #expect(try await system.getClipboard() == "copied")
        #expect(try await system.setTimer(durationSeconds: 90, label: "tea") == "Set countdown timer for 90 seconds for 'tea'.")
        #expect(try await system.setTimer(durationSeconds: 0, label: nil) == "Set countdown timer for 0 seconds.")
    }

    @Test("MockApplePlatformServices wires custom seed data into every service")
    func mockBundleSeeds() async throws {
        let provider: any ApplePlatformAccessProvider = MockApplePlatformServices(
            events: ["E"], reminderItems: ["R"], noteItems: ["N": "body"], contactItems: ["C": "c@x"],
            mailItems: ["M"], fileStorage: ["f": "data"], mockPlaces: ["P": "addr"], batteryLevel: "B"
        )
        #expect(try await provider.calendar.listEvents(startDate: t0, endDate: t1) == "E")
        #expect(try await provider.reminders.listReminders(completed: false) == "R")
        #expect(try await provider.notes.readNote(title: "N") == "body")
        #expect(try await provider.contacts.getContactDetails(name: "C") == "c@x")
        #expect(try await provider.mail.searchMail(query: "M") == "M")
        #expect(try await provider.files.readFile(path: "f") == "data")
        #expect(try await provider.maps.searchPlaces(query: "P", near: nil) == "P: addr")
        #expect(try await provider.systemControl.getBatteryStatus() == "B")
    }

    @Test("Mock services stay consistent under concurrent writers")
    func mockConcurrency() async throws {
        let files = MockFilesService(storage: [:])
        let reminders = MockRemindersService(reminders: [])
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    _ = try await files.writeFile(path: "f\(index)", content: String(index))
                    _ = try await reminders.createReminder(title: "r\(index)", dueDate: nil, priority: 0, notes: nil)
                }
            }
            try await group.waitForAll()
        }
        #expect(Set(try await files.listDirectory(path: "").split(separator: "\n").map(String.init)) == Set((0..<40).map { "f\($0)" }))
        let pending = try await reminders.listReminders(completed: false)
        #expect(pending.components(separatedBy: "\n- ").count == 40)
    }

    // MARK: - Native services
    //
    // Platform limitation: EventKit, Contacts and MapKit calls that reach the
    // framework require TCC permission prompts / network and cannot be granted
    // in an unhosted test bundle. The contract proven here is everything the
    // services decide *before* touching the framework (argument validation)
    // plus the capabilities that are intentionally fail-closed.

    @Test("NativeCalendarService rejects unordered ranges, empty titles, and non-positive slot durations before touching EventKit")
    func nativeCalendarValidation() async {
        let calendar: any CalendarServiceProtocol = NativeApplePlatformServices().calendar
        await expectInvalid("Calendar", "startDate must be before endDate.") { try await calendar.listEvents(startDate: t1, endDate: t0) }
        await expectInvalid("Calendar", "startDate must be before endDate.") { try await calendar.listEvents(startDate: t0, endDate: t0) }
        await expectInvalid("Calendar", "title must not be empty.") { try await calendar.createEvent(title: " \n", startDate: t0, endDate: t1, location: nil, notes: nil) }
        await expectInvalid("Calendar", "startDate must be before endDate.") { try await calendar.createEvent(title: "x", startDate: t1, endDate: t0, location: nil, notes: nil) }
        let reason = "the date range must be ordered and slotDurationMinutes must be positive."
        await expectInvalid("Calendar", reason) { try await calendar.findFreeSlots(startDate: t0, endDate: t1, slotDurationMinutes: 0) }
        await expectInvalid("Calendar", reason) { try await calendar.findFreeSlots(startDate: t0, endDate: t1, slotDurationMinutes: -15) }
        await expectInvalid("Calendar", reason) { try await calendar.findFreeSlots(startDate: t1, endDate: t0, slotDurationMinutes: 30) }
    }

    @Test("NativeRemindersService, NativeContactsService, and NativeMapsService validate input before requesting access")
    func nativeValidation() async {
        let reminders = NativeRemindersService()
        await expectInvalid("Reminders", "title must not be empty.") { try await reminders.createReminder(title: "", dueDate: nil, priority: 0, notes: nil) }
        await expectInvalid("Reminders", "priority must not be negative.") { try await reminders.createReminder(title: "x", dueDate: nil, priority: -1, notes: nil) }
        await expectInvalid("Reminders", "title must not be empty.") { try await reminders.completeReminder(title: "   ") }

        let contacts = NativeApplePlatformServices().contacts
        await expectInvalid("Contacts", "name must not be empty.") { try await contacts.getContactDetails(name: "\t") }

        let maps = NativeApplePlatformServices().maps
        await expectInvalid("Maps", "query must not be empty.") { try await maps.searchPlaces(query: " ", near: "Paris") }
        await expectInvalid("Maps", "both locations must not be empty.") { try await maps.calculateDistance(from: "", to: "B") }
        await expectInvalid("Maps", "both locations must not be empty.") { try await maps.calculateDistance(from: "A", to: " ") }
    }

    @Test("Native Notes, Mail, battery, and timer capabilities fail closed instead of fabricating results")
    func nativeFailClosed() async {
        let notes = NativeNotesService()
        await expectUnavailable("Notes", "search") { try await notes.searchNotes(query: "q") }
        await expectUnavailable("Notes", "creation") { try await notes.createNote(title: "t", body: "b") }
        await expectUnavailable("Notes", "reading") { try await notes.readNote(title: "t") }
        let mail = NativeMailService()
        await expectUnavailable("Mail", "drafting") { try await mail.draftEmail(recipient: "r", subject: "s", body: "b") }
        await expectUnavailable("Mail", "search") { try await mail.searchMail(query: "q") }
        let system = NativeSystemControlService()
        await expectUnavailable("System control", "battery status") { try await system.getBatteryStatus() }
        await expectUnavailable("System control", "timer scheduling") { try await system.setTimer(durationSeconds: 60, label: "x") }

        let bundle = NativeApplePlatformServices()
        await expectUnavailable("Notes", "search") { try await bundle.notes.searchNotes(query: "q") }
        await expectUnavailable("Mail", "search") { try await bundle.mail.searchMail(query: "q") }
        await expectUnavailable("System control", "battery status") { try await bundle.systemControl.getBatteryStatus() }
        await expectInvalid("Reminders", "title must not be empty.") { try await bundle.reminders.completeReminder(title: "") }
    }

    @Test("NativeFilesService reads, writes, lists, and stats real files inside its sandbox root")
    func nativeFilesRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("archon-verify-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = NativeFilesService(rootDirectory: root)

        #expect(try await files.readFile(path: "note.txt") == "File not found at 'note.txt'.")
        #expect(try await files.fileMetadata(path: "note.txt") == "Unable to read attributes for 'note.txt'.")
        #expect(try await files.writeFile(path: "note.txt", content: "héllo") == "Successfully wrote 6 bytes to 'note.txt'.")
        #expect(try String(contentsOf: root.appendingPathComponent("note.txt"), encoding: .utf8) == "héllo")
        #expect(try await files.readFile(path: "note.txt") == "héllo")
        #expect(try await files.fileMetadata(path: "note.txt") == "File: note.txt | Size: 6 bytes")
        #expect(try await files.listDirectory(path: ".") == "note.txt")
        #expect(try await files.listDirectory(path: "missing-dir") == "Directory is empty or inaccessible.")

        let viaBundle = NativeApplePlatformServices(rootDirectory: root).files
        #expect(try await viaBundle.readFile(path: "note.txt") == "héllo")
    }

    @Test("NativeFilesService refuses absolute, empty, and traversal paths")
    func nativeFilesSandboxEscape() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("archon-verify-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = NativeFilesService(rootDirectory: root)
        let relative = GraphError.toolExecutionFailed(toolName: "fileSystem", errorDescription: "Path must be a non-empty relative path.")
        let escape = GraphError.toolExecutionFailed(toolName: "fileSystem", errorDescription: "Path escapes the configured sandbox root.")

        await #expect(throws: relative) { _ = try await files.readFile(path: "/etc/hosts") }
        await #expect(throws: relative) { _ = try await files.listDirectory(path: "") }
        await #expect(throws: escape) { _ = try await files.readFile(path: "../outside.txt") }
        await #expect(throws: escape) { _ = try await files.writeFile(path: "a/../../outside.txt", content: "x") }
        await #expect(throws: escape) { _ = try await files.fileMetadata(path: "..") }
        #expect(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("outside.txt").path) == false)
    }

    // Platform note: macOS only. In an unhosted iOS-simulator test bundle UIPasteboard has no
    // pasteboard service (XPC connection invalidated) and the call never returns, so the iOS
    // path is an environment limitation recorded in Documentation/verification/ArchonAgent.md.
    #if os(macOS)
    @Test("NativeSystemControlService clipboard round-trips through the real pasteboard")
    func nativeClipboardRoundTrip() async throws {
        let system: any SystemControlServiceProtocol = NativeApplePlatformServices().systemControl
        let previous = try await system.getClipboard()
        let token = "archon-verify-\(UUID().uuidString)"
        #expect(try await system.setClipboard(text: token) == "Copied \(token.count) characters to the clipboard.")
        #expect(try await system.getClipboard() == token)
        if previous != "Clipboard is empty." { _ = try await system.setClipboard(text: previous) }
    }
    #endif
}
