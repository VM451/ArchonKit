import Testing
import Foundation
import ArchonCore
@testable import ArchonSandbox

/// Zero-trust verification of the WebKit-free value types in `Core/`.
@Suite("Verification: Core model contracts")
struct VerificationCoreModelTests {

    // MARK: - SandboxFile / FileContent

    @Test("FileContent reports byte length, raw data, and UTF-8 text for both cases")
    func fileContentAccessors() {
        let text = SandboxFile.FileContent.text("héllo")
        #expect(text.byteLength == 6)
        #expect(text.rawData == Data("héllo".utf8))
        #expect(text.utf8Text == "héllo")

        let validBinary = SandboxFile.FileContent.binary(Data("abc".utf8))
        #expect(validBinary.byteLength == 3)
        #expect(validBinary.rawData == Data([0x61, 0x62, 0x63]))
        #expect(validBinary.utf8Text == "abc")

        let invalidUTF8 = SandboxFile.FileContent.binary(Data([0xFF, 0xFE, 0x00]))
        #expect(invalidUTF8.byteLength == 3)
        #expect(invalidUTF8.utf8Text == nil)

        #expect(SandboxFile.FileContent.text("").byteLength == 0)
        #expect(SandboxFile.FileContent.binary(Data()).rawData.isEmpty)
        #expect(SandboxFile.FileContent.text("abc") != validBinary)
    }

    @Test("SandboxFile initializers normalize the path, infer MIME, and checksum the content")
    func fileInitializers() {
        let stamp = Date(timeIntervalSince1970: 1_000)
        let file = SandboxFile(path: "/src/app.js", content: .text("let a = 1;"), lastModified: stamp)
        #expect(file.path == "src/app.js")
        #expect(file.id == "src/app.js")
        #expect(file.mimeType == "application/javascript; charset=utf-8")
        #expect(file.lastModified == stamp)
        #expect(file.sizeInBytes == 10)
        // Known SHA-256 vectors.
        #expect(SandboxFile.computeChecksum(for: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SandboxFile.computeChecksum(for: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(file.checksum == SandboxFile.computeChecksum(for: Data("let a = 1;".utf8)))

        let textFile = SandboxFile(path: "a.txt", text: "abc", mimeType: "text/x-custom", lastModified: stamp)
        #expect(textFile.mimeType == "text/x-custom")
        #expect(textFile.content == .text("abc"))
        #expect(textFile.checksum == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

        let dataFile = SandboxFile(path: "a.bin", data: Data("abc".utf8), lastModified: stamp)
        #expect(dataFile.content == .binary(Data("abc".utf8)))
        #expect(dataFile.mimeType == "application/octet-stream")
        // Same bytes => same checksum regardless of text/binary representation.
        #expect(dataFile.checksum == textFile.checksum)
        // Only a single leading slash is stripped (documented limitation).
        #expect(SandboxFile(path: "//x", text: "").path == "/x")
    }

    @Test("inferMimeType covers every mapped extension, case-insensitively, with a binary default",
          arguments: [
            ("a.html", "text/html; charset=utf-8"), ("a.HTM", "text/html; charset=utf-8"),
            ("a.css", "text/css; charset=utf-8"), ("a.js", "application/javascript; charset=utf-8"),
            ("a.mjs", "application/javascript; charset=utf-8"), ("a.json", "application/json; charset=utf-8"),
            ("a.wasm", "application/wasm"), ("a.svg", "image/svg+xml"), ("a.png", "image/png"),
            ("a.jpg", "image/jpeg"), ("a.JPEG", "image/jpeg"), ("a.gif", "image/gif"),
            ("a.webp", "image/webp"), ("a.ico", "image/x-icon"), ("a.txt", "text/plain; charset=utf-8"),
            ("a.md", "text/plain; charset=utf-8"), ("a.pdf", "application/pdf"), ("a.mp3", "audio/mpeg"),
            ("a.mp4", "video/mp4"), ("a.woff2", "font/woff2"), ("a.woff", "font/woff"), ("a.ttf", "font/ttf"),
            ("noextension", "application/octet-stream"), ("a.unknown", "application/octet-stream"),
            ("", "application/octet-stream"), ("dir.html/file", "application/octet-stream")
          ])
    func mimeInference(path: String, expected: String) {
        #expect(SandboxFile.inferMimeType(from: path) == expected)
    }

    @Test("updateContent recalculates checksum, size, and modification date")
    func fileUpdateContent() {
        let old = Date(timeIntervalSince1970: 10)
        var file = SandboxFile(path: "a.txt", text: "one", lastModified: old)
        let before = file.checksum
        file.updateContent(.binary(Data([1, 2, 3, 4])))
        #expect(file.content == .binary(Data([1, 2, 3, 4])))
        #expect(file.sizeInBytes == 4)
        #expect(file.checksum != before)
        #expect(file.checksum == SandboxFile.computeChecksum(for: Data([1, 2, 3, 4])))
        #expect(file.lastModified > old)
        #expect(file.mimeType == "text/plain; charset=utf-8") // MIME is intentionally left alone
    }

    @Test("SandboxFile and FileContent survive a Codable round trip and hash by value")
    func fileCodableHashable() throws {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let files = [
            SandboxFile(path: "a.txt", text: "x", lastModified: stamp),
            SandboxFile(path: "b.bin", data: Data([0, 255]), lastModified: stamp)
        ]
        let decoded = try JSONDecoder().decode([SandboxFile].self, from: JSONEncoder().encode(files))
        #expect(decoded == files)
        #expect(Set(files + decoded).count == 2)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SandboxFile.self, from: Data(#"{"path":"a"}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SandboxFile.FileContent.self, from: Data(#"{"nope":{}}"#.utf8))
        }
    }

    // MARK: - SandboxWorkspace

    @Test("Workspace memberwise init stores every field and derives size and entry point")
    func workspaceInit() {
        let id = UUID()
        let created = Date(timeIntervalSince1970: 1)
        let modified = Date(timeIntervalSince1970: 2)
        let files = [SandboxFile(path: "main.html", text: "<p>"), SandboxFile(path: "b.bin", data: Data(count: 7))]
        let workspace = SandboxWorkspace(
            id: id, name: "W", files: files, entryPointPath: "main.html",
            metadata: ["k": "v"], createdAt: created, lastModified: modified
        )
        #expect(workspace.id == id)
        #expect(workspace.name == "W")
        #expect(workspace.files == files)
        #expect(workspace.entryPointPath == "main.html")
        #expect(workspace.metadata == ["k": "v"])
        #expect(workspace.createdAt == created)
        #expect(workspace.lastModified == modified)
        #expect(workspace.totalSizeInBytes == 10)
        #expect(workspace.entryPointFile == files[0])
        #expect(workspace.file(at: "/b.bin") == files[1])
        #expect(workspace.file(at: "missing") == nil)

        let empty = SandboxWorkspace(name: "Empty")
        #expect(empty.files.isEmpty)
        #expect(empty.entryPointPath == "index.html")
        #expect(empty.entryPointFile == nil)
        #expect(empty.totalSizeInBytes == 0)
        #expect(empty.metadata.isEmpty)
        #expect(empty.id != SandboxWorkspace(name: "Empty").id)
    }

    @Test("fileMap and binaryFiles initializers import content; export skips non-UTF-8 binaries")
    func workspaceMaps() {
        let textWorkspace = SandboxWorkspace(name: "T", fileMap: ["/index.html": "<h1>", "js/app.js": "1"], entryPointPath: "index.html")
        #expect(Set(textWorkspace.files.map(\.path)) == ["index.html", "js/app.js"])
        #expect(textWorkspace.exportFileMap() == ["index.html": "<h1>", "js/app.js": "1"])
        #expect(textWorkspace.entryPointFile?.content == .text("<h1>"))

        let binaryWorkspace = SandboxWorkspace(
            name: "B",
            binaryFiles: ["m.wasm": Data([0xFF, 0xFE]), "t.txt": Data("ok".utf8)],
            entryPointPath: "t.txt"
        )
        #expect(binaryWorkspace.files.count == 2)
        #expect(binaryWorkspace.entryPointPath == "t.txt")
        #expect(binaryWorkspace.file(at: "m.wasm")?.mimeType == "application/wasm")
        // Only decodable UTF-8 is exported.
        #expect(binaryWorkspace.exportFileMap() == ["t.txt": "ok"])
    }

    @Test("upsert replaces by path, remove normalizes slashes, and both advance lastModified")
    func workspaceMutation() {
        let old = Date(timeIntervalSince1970: 5)
        var workspace = SandboxWorkspace(name: "M", files: [SandboxFile(path: "a", text: "1")], lastModified: old)
        workspace.upsertFile(SandboxFile(path: "/a", text: "22"))
        #expect(workspace.files.count == 1)
        #expect(workspace.file(at: "a")?.content == .text("22"))
        #expect(workspace.lastModified > old)

        workspace.upsertFile(SandboxFile(path: "b", text: "3"))
        #expect(workspace.files.map(\.path) == ["a", "b"])

        workspace.lastModified = old
        #expect(workspace.removeFile(at: "missing") == nil)
        #expect(workspace.lastModified == old) // a miss must not touch the timestamp
        let removed = workspace.removeFile(at: "/a")
        #expect(removed?.path == "a")
        #expect(workspace.files.map(\.path) == ["b"])
        #expect(workspace.lastModified > old)
    }

    @Test("defaultTemplate embeds the name and a bridge call; workspace is Codable and Hashable")
    func workspaceTemplateAndCodable() throws {
        let template = SandboxWorkspace.defaultTemplate(name: "Zed")
        #expect(template.name == "Zed")
        #expect(template.files.count == 1)
        let html = try #require(template.entryPointFile?.content.utf8Text)
        #expect(html.contains("<title>Zed</title>"))
        #expect(html.contains("window.SwiftSandboxBridge.postMessage"))
        #expect(template.entryPointFile?.mimeType == "text/html; charset=utf-8")
        #expect(SandboxWorkspace.defaultTemplate().name == "Interactive Sandbox")

        let decoded = try JSONDecoder().decode(SandboxWorkspace.self, from: JSONEncoder().encode(template))
        #expect(decoded == template)
        #expect(decoded.hashValue == template.hashValue)
        var changed = template
        changed.name = "Other"
        #expect(changed != template)
    }

    // MARK: - SandboxError

    @Test("Every SandboxError case has an exact description and value equality")
    func errorDescriptions() {
        let cases: [(SandboxError, String)] = [
            (.invalidExecutionRequest("d"), "SandboxError.invalidExecutionRequest: d"),
            (.serializationFailed("d"), "SandboxError.serializationFailed: d"),
            (.executionFailed("d"), "SandboxError.executionFailed: d"),
            (.toolNotFound("T"), "SandboxError.toolNotFound: Tool 'T' is not registered."),
            (.toolExecutionFailed(toolName: "T", reason: "r"), "SandboxError.toolExecutionFailed: Tool 'T' failed with reason: r"),
            (.securityViolation("d"), "SandboxError.securityViolation: d"),
            (.cspViolation("d"), "SandboxError.cspViolation: d"),
            (.fileNotFound("p"), "SandboxError.fileNotFound: Virtual file not found at path 'p'."),
            (.entryPointMissing("p"), "SandboxError.entryPointMissing: Workspace entry point 'p' does not exist."),
            (.invalidScheme("ftp"), "SandboxError.invalidScheme: Unsupported URI scheme 'ftp'. Only sandbox:// and allowed schemes are supported."),
            (.memoryLimitExceeded(usedMB: 300, limitMB: 256), "SandboxError.memoryLimitExceeded: Sandbox memory footprint (300MB) exceeded limit of 256MB."),
            (.engineDeallocated, "SandboxError.engineDeallocated: The underlying SandboxEngine was deallocated."),
            (.timeout("op"), "SandboxError.timeout: Operation 'op' timed out."),
            (.cloudKitSyncError("r"), "SandboxError.cloudKitSyncError: r"),
            (.crdtConflict("d"), "SandboxError.crdtConflict: d")
        ]
        #expect(cases.count == 15)
        for (error, description) in cases {
            #expect(error.description == description)
            #expect("\(error)" == description)
            #expect(error == error)
        }
        #expect(Set(cases.map(\.1)).count == 15)
        #expect(SandboxError.timeout("a") != SandboxError.timeout("b"))
        #expect(SandboxError.cspViolation("d") != SandboxError.securityViolation("d"))
        #expect(SandboxError.memoryLimitExceeded(usedMB: 1, limitMB: 2) != .memoryLimitExceeded(usedMB: 2, limitMB: 1))
    }

    // MARK: - SandboxEvent

    @Test("Every SandboxEvent case round-trips through Codable and has an exact summary")
    func eventCodableAndSummary() throws {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let events: [(SandboxEvent, String)] = [
            (.consoleLog(level: .debug, message: "m", timestamp: stamp), "[DEBUG] m"),
            (.consoleLog(level: .info, message: "m", timestamp: stamp), "[INFO] m"),
            (.consoleLog(level: .warning, message: "m", timestamp: stamp), "[WARNING] m"),
            (.consoleLog(level: .error, message: "m", timestamp: stamp), "[ERROR] m"),
            (.uncaughtError(message: "boom", stackTrace: "s"), "[ERROR] Uncaught: boom"),
            (.uncaughtError(message: "boom", stackTrace: nil), "[ERROR] Uncaught: boom"),
            (.domMutation(summary: "3 nodes", targetSelector: "body", timestamp: stamp), "[DOM] 3 nodes"),
            (.domMutation(summary: "3 nodes", targetSelector: nil, timestamp: stamp), "[DOM] 3 nodes"),
            (.customMessage(name: "n", payload: "p"), "[MESSAGE: n] p"),
            (.toolCall(id: "1", toolName: "T", argumentsJSON: "{}"), "[TOOL_CALL: T (id: 1)] {}"),
            (.capabilityDecision(permission: "network", scope: "session", allowed: true, timestamp: stamp), "[CAPABILITY] network @ session: allowed"),
            (.capabilityDecision(permission: "network", scope: "session", allowed: false, timestamp: stamp), "[CAPABILITY] network @ session: denied"),
            (.lifecycle(.initializing), "[LIFECYCLE] initializing"),
            (.lifecycle(.ready), "[LIFECYCLE] ready"),
            (.lifecycle(.reloading), "[LIFECYCLE] reloading"),
            (.lifecycle(.terminated), "[LIFECYCLE] terminated"),
            (.lifecycle(.error), "[LIFECYCLE] error")
        ]
        for (event, summary) in events {
            #expect(event.summary == summary)
            let decoded = try JSONDecoder().decode(SandboxEvent.self, from: JSONEncoder().encode(event))
            #expect(decoded == event)
        }
        #expect(SandboxEvent.uncaughtError(message: "a", stackTrace: nil) != .uncaughtError(message: "a", stackTrace: ""))
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SandboxEvent.self, from: Data(#"{"unknownCase":{}}"#.utf8))
        }
    }

    @Test("LogLevel orders debug < info < warning < error; raw values are stable")
    func logLevelOrdering() {
        let ordered: [SandboxEvent.LogLevel] = [.debug, .info, .warning, .error]
        #expect(ordered.shuffled().sorted() == ordered)
        #expect(SandboxEvent.LogLevel.debug < .info)
        #expect(SandboxEvent.LogLevel.warning < .error)
        #expect(!(SandboxEvent.LogLevel.error < .error))
        #expect(SandboxEvent.LogLevel.error >= .warning)
        #expect(ordered.map(\.rawValue) == ["debug", "info", "warning", "error"])
        #expect(SandboxEvent.LogLevel(rawValue: "warning") == .warning)
        #expect(SandboxEvent.LogLevel(rawValue: "warn") == nil)
        #expect(SandboxEvent.LifecycleState(rawValue: "ready") == .ready)
        #expect(SandboxEvent.LifecycleState(rawValue: "READY") == nil)
        let states: [SandboxEvent.LifecycleState] = [.initializing, .ready, .reloading, .terminated, .error]
        #expect(states.map(\.rawValue) == ["initializing", "ready", "reloading", "terminated", "error"])
    }

    // MARK: - Audit

    @Test("Audit outcome raw values, record fields, and filter semantics")
    func auditRecordAndFilter() throws {
        #expect(SandboxAuditOutcome.allCases == [.allowed, .denied, .error])
        #expect(SandboxAuditOutcome.allCases.map(\.rawValue) == ["allowed", "denied", "error"])
        #expect(SandboxAuditOutcome(rawValue: "denied") == .denied)
        #expect(SandboxAuditOutcome(rawValue: "nope") == nil)
        #expect(try JSONDecoder().decode(SandboxAuditOutcome.self, from: Data(#""error""#.utf8)) == .error)

        let stamp = Date(timeIntervalSince1970: 42)
        let event = SandboxEvent.lifecycle(.ready)
        var record = SandboxAuditRecord(event: event, outcome: .allowed, capability: .camera, recordedAt: stamp)
        #expect(record.event == event)
        #expect(record.outcome == .allowed)
        #expect(record.capability == .camera)
        #expect(record.recordedAt == stamp)
        let defaulted = SandboxAuditRecord(event: event, outcome: .error)
        #expect(defaulted.capability == nil)
        #expect(abs(defaulted.recordedAt.timeIntervalSinceNow) < 5)
        record.outcome = .denied
        #expect(record != SandboxAuditRecord(event: event, outcome: .allowed, capability: .camera, recordedAt: stamp))

        let records = [
            SandboxAuditRecord(event: event, outcome: .allowed, capability: .network, recordedAt: stamp),
            SandboxAuditRecord(event: event, outcome: .denied, capability: .network, recordedAt: stamp),
            SandboxAuditRecord(event: event, outcome: .denied, capability: nil, recordedAt: stamp),
            SandboxAuditRecord(event: event, outcome: .error, capability: .camera, recordedAt: stamp)
        ]
        #expect(SandboxAuditFilter.all == SandboxAuditFilter())
        #expect(SandboxAuditFilter.all.outcome == nil)
        #expect(SandboxAuditFilter.all.capability == nil)
        #expect(SandboxAuditFilter.all.apply(to: records) == records)
        #expect(SandboxAuditFilter(outcome: .denied).apply(to: records) == [records[1], records[2]])
        #expect(SandboxAuditFilter(capability: .network).apply(to: records) == [records[0], records[1]])
        #expect(SandboxAuditFilter(outcome: .denied, capability: .network).apply(to: records) == [records[1]])
        #expect(SandboxAuditFilter(outcome: .error, capability: .network).apply(to: records).isEmpty)
        // A capability filter never matches a record that has no capability.
        #expect(!SandboxAuditFilter(capability: .camera).matches(records[2]))
        #expect(SandboxAuditFilter(outcome: .error).matches(records[3]))
        #expect(SandboxAuditFilter.all.apply(to: []).isEmpty)
        var mutable = SandboxAuditFilter.all
        mutable.outcome = .allowed
        mutable.capability = .network
        #expect(mutable.apply(to: records) == [records[0]])
    }

    // MARK: - Scope and grants

    @Test("SandboxScope.covers matches only the same kind with normalized values")
    func scopeCovers() throws {
        #expect(SandboxScope.session.covers(.session))
        #expect(!SandboxScope.session.covers(.workspaceFile("a")))
        #expect(!SandboxScope.session.covers(.scheme("https")))
        #expect(SandboxScope.workspaceFile("/app.js").covers(.workspaceFile("app.js")))
        #expect(SandboxScope.workspaceFile("app.js").covers(.workspaceFile("/app.js")))
        #expect(!SandboxScope.workspaceFile("app.js").covers(.workspaceFile("App.js"))) // paths stay case-sensitive
        #expect(!SandboxScope.workspaceFile("dir").covers(.workspaceFile("dir/app.js"))) // no prefix widening
        #expect(!SandboxScope.workspaceFile("a").covers(.session))
        #expect(SandboxScope.scheme("HTTPS").covers(.scheme("https")))
        #expect(!SandboxScope.scheme("http").covers(.scheme("https")))
        #expect(!SandboxScope.scheme("https").covers(.workspaceFile("https")))
        #expect(!SandboxScope.scheme("https").covers(.session))

        let scopes: [SandboxScope] = [.session, .workspaceFile("a/b.js"), .scheme("wss")]
        let decoded = try JSONDecoder().decode([SandboxScope].self, from: JSONEncoder().encode(scopes))
        #expect(decoded == scopes)
        #expect(Set(scopes + decoded).count == 3)
        // Equality (unlike `covers`) is exact.
        #expect(SandboxScope.scheme("HTTPS") != .scheme("https"))
    }

    @Test("Capability grants expire inclusively at expiresAt and never before")
    func grantValidity() {
        let expiry = Date(timeIntervalSince1970: 1_000)
        var grant = SandboxCapabilityGrant(permission: .network, scope: .scheme("https"), expiresAt: expiry)
        #expect(grant.permission == .network)
        #expect(grant.scope == .scheme("https"))
        #expect(grant.expiresAt == expiry)
        #expect(grant.isValid(at: expiry.addingTimeInterval(-1)))
        #expect(grant.isValid(at: expiry)) // boundary is inclusive
        #expect(!grant.isValid(at: expiry.addingTimeInterval(0.001)))
        grant.expiresAt = Date.distantPast
        #expect(!grant.isValid())

        let forever = SandboxCapabilityGrant(permission: .storage)
        #expect(forever.scope == .session)
        #expect(forever.expiresAt == nil)
        #expect(forever.isValid(at: .distantFuture))
        #expect(forever.isValid())
        #expect(forever != SandboxCapabilityGrant(permission: .clipboard))
    }

    // MARK: - SandboxConfiguration

    @Test("Default configuration matches every documented default")
    func configurationDefaults() {
        let configuration = SandboxConfiguration()
        #expect(configuration == SandboxConfiguration.default)
        #expect(configuration.allowNetworkAccess == false)
        #expect(configuration.allowedPermissions.isEmpty)
        #expect(configuration.enableWebAssembly)
        #expect(configuration.enableWebGPU)
        #expect(configuration.cornerRadius == 12.0)
        #expect(configuration.maxMemoryMB == 256)
        #expect(configuration.customCSP == nil)
        #expect(configuration.developerModeEnabled == false)
        #expect(configuration.allowedSchemes == ["sandbox", "data", "blob"])
        #expect(configuration.isInspectable)
        #expect(configuration.watchdogCheckIntervalSeconds == 5.0)
        #expect(configuration.allowedSandboxToolNames.isEmpty)
        #expect(configuration.capabilityGrants.isEmpty)
        #expect(configuration.isolationLevel == .strictLocal)
        #expect(configuration.isolationDisclosure == SandboxIsolationLevel.strictLocal.disclosure)
        #expect(configuration.effectiveAllowedSchemes == ["sandbox", "data", "blob"])
        for permission in ArchonPermission.allCases {
            #expect(!configuration.allows(permission))
            #expect(!configuration.allows(permission, scope: .session))
        }
    }

    @Test("Every configuration option is stored, mutable, and participates in equality")
    func configurationOptions() {
        let grant = SandboxCapabilityGrant(permission: .camera)
        let configuration = SandboxConfiguration(
            allowNetworkAccess: true,
            allowedPermissions: [.camera, .storage],
            enableWebAssembly: false,
            enableWebGPU: false,
            cornerRadius: 3,
            maxMemoryMB: 64,
            customCSP: "default-src 'none'",
            developerModeEnabled: true,
            allowedSchemes: ["sandbox"],
            isInspectable: false,
            watchdogCheckIntervalSeconds: 0.5,
            allowedSandboxToolNames: ["T"],
            capabilityGrants: [grant]
        )
        #expect(configuration.allowNetworkAccess)
        #expect(configuration.allowedPermissions == [.camera, .storage])
        #expect(!configuration.enableWebAssembly)
        #expect(!configuration.enableWebGPU)
        #expect(configuration.cornerRadius == 3)
        #expect(configuration.maxMemoryMB == 64)
        #expect(configuration.customCSP == "default-src 'none'")
        #expect(configuration.developerModeEnabled)
        #expect(configuration.allowedSchemes == ["sandbox"])
        #expect(!configuration.isInspectable)
        #expect(configuration.watchdogCheckIntervalSeconds == 0.5)
        #expect(configuration.allowedSandboxToolNames == ["T"])
        #expect(configuration.capabilityGrants == [grant])
        #expect(configuration.isolationLevel == .developer)
        #expect(configuration != .default)

        // Each stored property independently breaks equality with the default.
        let mutations: [(inout SandboxConfiguration) -> Void] = [
            { $0.allowNetworkAccess = true }, { $0.allowedPermissions = [.location] },
            { $0.enableWebAssembly = false }, { $0.enableWebGPU = false }, { $0.cornerRadius = 1 },
            { $0.maxMemoryMB = 1 }, { $0.customCSP = "x" }, { $0.developerModeEnabled = true },
            { $0.allowedSchemes = [] }, { $0.isInspectable = false },
            { $0.watchdogCheckIntervalSeconds = 1 }, { $0.allowedSandboxToolNames = ["a"] },
            { $0.capabilityGrants = [grant] }
        ]
        for mutate in mutations {
            var copy = SandboxConfiguration.default
            mutate(&copy)
            #expect(copy != .default)
        }
    }

    @Test("Presets: secure is locked down, developer enables the overlay")
    func configurationPresets() {
        let secure = SandboxConfiguration.secure
        #expect(!secure.allowNetworkAccess)
        #expect(secure.enableWebAssembly)
        #expect(!secure.enableWebGPU)
        #expect(secure.maxMemoryMB == 128)
        #expect(!secure.developerModeEnabled)
        #expect(!secure.isInspectable)
        #expect(secure.isolationLevel == .strictLocal)

        let developer = SandboxConfiguration.developer
        #expect(!developer.allowNetworkAccess)
        #expect(developer.enableWebGPU)
        #expect(developer.maxMemoryMB == 512)
        #expect(developer.developerModeEnabled)
        #expect(developer.isInspectable)
        #expect(developer.isolationLevel == .developer)
        #expect(developer.isolationDisclosure.contains("Do not use with untrusted content"))
    }

    @Test("allows(_:) treats the legacy network flag as an alias for .network only")
    func configurationAllows() {
        let legacy = SandboxConfiguration(allowNetworkAccess: true)
        #expect(legacy.allows(.network))
        for permission in ArchonPermission.allCases where permission != .network {
            #expect(!legacy.allows(permission))
        }
        let explicit = SandboxConfiguration(allowedPermissions: [.network, .clipboard])
        #expect(explicit.allows(.network))
        #expect(explicit.allows(.clipboard))
        #expect(!explicit.allows(.storage))
        for permission in ArchonPermission.allCases {
            #expect(SandboxConfiguration(allowedPermissions: [permission]).allows(permission))
        }
    }

    @Test("Scoped allows: resource scopes fail closed without grants; grants narrow, expire, and never widen")
    func configurationScopedAllows() {
        let now = Date(timeIntervalSince1970: 5_000)
        let noGrants = SandboxConfiguration(allowedPermissions: [.storage])
        #expect(noGrants.allows(.storage, scope: .session, at: now))
        #expect(!noGrants.allows(.storage, scope: .workspaceFile("a.txt"), at: now))
        #expect(!noGrants.allows(.storage, scope: .scheme("https"), at: now))

        let granted = SandboxConfiguration(
            allowedPermissions: [.storage, .network],
            capabilityGrants: [
                SandboxCapabilityGrant(permission: .storage, scope: .workspaceFile("a.txt"), expiresAt: now),
                SandboxCapabilityGrant(permission: .camera, scope: .session) // not in base policy
            ]
        )
        #expect(granted.allows(.storage, scope: .workspaceFile("/a.txt"), at: now))
        #expect(!granted.allows(.storage, scope: .workspaceFile("a.txt"), at: now.addingTimeInterval(1)))
        #expect(!granted.allows(.storage, scope: .workspaceFile("b.txt"), at: now))
        // Once any grant exists, session scope also needs a covering grant.
        #expect(!granted.allows(.storage, scope: .session, at: now))
        // A grant for another permission does not transfer.
        #expect(!granted.allows(.network, scope: .session, at: now))
        // A grant cannot widen the base policy.
        #expect(!granted.allows(.camera, scope: .session, at: now))
    }

    @Test("allowsURLScheme and effectiveAllowedSchemes: allowlist is case-insensitive; legacy flag adds https/wss only without permissions")
    func configurationSchemes() {
        let base = SandboxConfiguration()
        #expect(base.allowsURLScheme("sandbox"))
        #expect(base.allowsURLScheme("DATA"))
        #expect(base.allowsURLScheme("blob"))
        for scheme in ["https", "http", "wss", "ws", "file", "javascript", "", "about"] {
            #expect(!base.allowsURLScheme(scheme))
        }
        let legacy = SandboxConfiguration(allowNetworkAccess: true)
        #expect(legacy.allowsURLScheme("HTTPS"))
        #expect(legacy.allowsURLScheme("wss"))
        #expect(!legacy.allowsURLScheme("http"))
        #expect(!legacy.allowsURLScheme("ws"))
        #expect(legacy.effectiveAllowedSchemes == ["sandbox", "data", "blob", "https", "wss"])

        // Adopting the permission set disables the legacy scheme defaults.
        let adopted = SandboxConfiguration(allowNetworkAccess: true, allowedPermissions: [.network])
        #expect(!adopted.allowsURLScheme("https"))
        #expect(adopted.effectiveAllowedSchemes == ["sandbox", "data", "blob"])

        let custom = SandboxConfiguration(allowedPermissions: [.network], allowedSchemes: ["Sandbox", "HTTPS"])
        #expect(custom.allowsURLScheme("https"))
        #expect(custom.effectiveAllowedSchemes == ["sandbox", "https"])
        #expect(SandboxConfiguration(allowedSchemes: []).effectiveAllowedSchemes.isEmpty)
        #expect(!SandboxConfiguration(allowedSchemes: []).allowsURLScheme("sandbox"))
    }

    // MARK: - Isolation levels

    @Test("SandboxIsolationLevel derivation, disclosures, and flags")
    func sandboxIsolationLevel() throws {
        #expect(SandboxIsolationLevel.allCases == [.strictLocal, .networkRestricted, .developer])
        #expect(SandboxIsolationLevel.allCases.map(\.rawValue) == ["strictLocal", "networkRestricted", "developer"])
        #expect(SandboxIsolationLevel(rawValue: "developer") == .developer)
        #expect(SandboxIsolationLevel(rawValue: "x") == nil)
        #expect(try JSONDecoder().decode(SandboxIsolationLevel.self, from: JSONEncoder().encode(SandboxIsolationLevel.networkRestricted)) == .networkRestricted)

        #expect(SandboxIsolationLevel.strictLocal.disclosure.hasPrefix("Strict local isolation."))
        #expect(SandboxIsolationLevel.networkRestricted.disclosure.hasPrefix("Network-restricted isolation."))
        #expect(SandboxIsolationLevel.developer.disclosure.hasPrefix("Developer isolation."))
        #expect(Set(SandboxIsolationLevel.allCases.map(\.disclosure)).count == 3)

        #expect(!SandboxIsolationLevel.strictLocal.allowsRemoteContent)
        #expect(SandboxIsolationLevel.networkRestricted.allowsRemoteContent)
        #expect(!SandboxIsolationLevel.developer.allowsRemoteContent)
        #expect(!SandboxIsolationLevel.strictLocal.requiresHostAcknowledgement)
        #expect(!SandboxIsolationLevel.networkRestricted.requiresHostAcknowledgement)
        #expect(SandboxIsolationLevel.developer.requiresHostAcknowledgement)

        func level(_ permissions: Set<ArchonPermission>, network: Bool, developer: Bool, inspectable: Bool) -> SandboxIsolationLevel {
            SandboxIsolationLevel.level(for: permissions, allowNetworkAccess: network, developerModeEnabled: developer, isInspectable: inspectable)
        }
        #expect(level([], network: false, developer: false, inspectable: false) == .strictLocal)
        // Bare inspectability does not widen the level.
        #expect(level([], network: false, developer: false, inspectable: true) == .strictLocal)
        #expect(level([], network: true, developer: false, inspectable: false) == .networkRestricted)
        // Any granted permission widens (fail closed), not just network.
        for permission in ArchonPermission.allCases {
            #expect(level([permission], network: false, developer: false, inspectable: false) == .networkRestricted)
        }
        // Developer mode dominates everything else.
        #expect(level([], network: false, developer: true, inspectable: false) == .developer)
        #expect(level([.network], network: true, developer: true, inspectable: true) == .developer)
    }

    @Test("Execution-provider IsolationLevel raw values are stable and Codable")
    func executionIsolationLevel() throws {
        let all: [IsolationLevel] = [.inProcessWebKit, .localProcess, .remoteContainer, .remoteMicroVM]
        #expect(all.map(\.rawValue) == ["inProcessWebKit", "localProcess", "remoteContainer", "remoteMicroVM"])
        #expect(IsolationLevel(rawValue: "remoteMicroVM") == .remoteMicroVM)
        #expect(IsolationLevel(rawValue: "vm") == nil)
        #expect(try JSONDecoder().decode([IsolationLevel].self, from: JSONEncoder().encode(all)) == all)
        #expect(Set(all).count == 4)
    }

    // MARK: - Execution request / result

    @Test("Execution request, resource usage, and result store fields, clamp negatives, and derive usage")
    func executionValueTypes() throws {
        let request = SandboxExecutionRequest(script: "1+1", timeout: 2.5)
        #expect(request.script == "1+1")
        #expect(request.timeout == 2.5)
        #expect(SandboxExecutionRequest(script: "x").timeout == nil)
        #expect(try JSONDecoder().decode(SandboxExecutionRequest.self, from: JSONEncoder().encode(request)) == request)
        #expect(Set([request, SandboxExecutionRequest(script: "1+1", timeout: 2.5)]).count == 1)

        let usage = SandboxResourceUsage(duration: 1.5, outputBytes: 10)
        #expect(usage.duration == 1.5)
        #expect(usage.outputBytes == 10)
        let clamped = SandboxResourceUsage(duration: -3, outputBytes: -7)
        #expect(clamped.duration == 0)
        #expect(clamped.outputBytes == 0)
        #expect(try JSONDecoder().decode(SandboxResourceUsage.self, from: JSONEncoder().encode(usage)) == usage)

        let derived = SandboxExecutionResult(output: "héllo", isolationLevel: .inProcessWebKit, networkAccessPermitted: false, duration: 0.25)
        #expect(derived.output == "héllo")
        #expect(derived.isolationLevel == .inProcessWebKit)
        #expect(derived.networkAccessPermitted == false)
        #expect(derived.duration == 0.25)
        #expect(derived.resourceUsage == SandboxResourceUsage(duration: 0.25, outputBytes: 6)) // UTF-8 bytes, not characters

        let explicit = SandboxExecutionResult(output: "x", isolationLevel: .remoteContainer, networkAccessPermitted: true, duration: 1, resourceUsage: usage)
        #expect(explicit.resourceUsage == usage)
        #expect(explicit.networkAccessPermitted)
        #expect(explicit != derived)
        #expect(try JSONDecoder().decode(SandboxExecutionResult.self, from: JSONEncoder().encode(explicit)) == explicit)
    }

    // MARK: - Tool authorization

    @Test("Tool authorization is by explicit name only; read-only classification is not authorization")
    func toolAuthorization() async throws {
        #expect(SandboxToolAuthorizationRequirement.readOnly.rawValue == "readOnly")
        #expect(SandboxToolAuthorizationRequirement.explicitApproval.rawValue == "explicitApproval")
        #expect(SandboxToolAuthorizationRequirement(rawValue: "readOnly") == .readOnly)
        #expect(SandboxToolAuthorizationRequirement(rawValue: "none") == nil)
        #expect(try JSONDecoder().decode(SandboxToolAuthorizationRequirement.self, from: Data(#""explicitApproval""#.utf8)) == .explicitApproval)

        let readOnly = ClosureAgentTool(name: "Reader", description: "reads", authorizationRequirement: .readOnly) { $0 }
        let defaulted = ClosureAgentTool(name: "Writer", description: "writes") { arguments in "echo:\(arguments)" }
        #expect(readOnly.name == "Reader")
        #expect(readOnly.description == "reads")
        #expect(readOnly.authorizationRequirement == .readOnly)
        #expect(defaulted.parametersSchemaJSON == "{}")
        #expect(defaulted.authorizationRequirement == .explicitApproval)
        #expect(ClosureAgentTool(name: "S", description: "", parametersSchemaJSON: #"{"type":"object"}"#) { $0 }.parametersSchemaJSON == #"{"type":"object"}"#)
        #expect(try await defaulted.execute(argumentsJSON: "{\"a\":1}") == "echo:{\"a\":1}")

        struct Boom: Error {}
        let throwing = ClosureAgentTool(name: "Boom", description: "") { _ in throw Boom() }
        await #expect(throws: Boom.self) { try await throwing.execute(argumentsJSON: "{}") }

        let empty = SandboxToolAuthorizationPolicy()
        #expect(empty.allowedToolNames.isEmpty)
        #expect(!empty.allows(readOnly)) // read-only tools are still denied by default
        #expect(!empty.allows(defaulted))
        let policy = SandboxToolAuthorizationPolicy(allowedToolNames: ["Writer"])
        #expect(policy.allows(defaulted))
        #expect(!policy.allows(readOnly))
        #expect(!SandboxToolAuthorizationPolicy(allowedToolNames: ["writer"]).allows(defaulted)) // names are case-sensitive
        #expect(policy == SandboxToolAuthorizationPolicy(allowedToolNames: ["Writer"]))
        #expect(policy != empty)
    }

    // MARK: - WASM policy

    private static let wasmHeader = Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00])

    @Test("WASM policy constants and module defaults")
    func wasmConstants() {
        #expect(SandboxWasmPolicy.defaultMaximumModuleBytes == 4 * 1024 * 1024)
        #expect(SandboxWasmPolicy.absoluteMaximumModuleBytes == 16 * 1024 * 1024)
        #expect(SandboxWasmPolicy.maximumPathLength == 512)
        var module = SandboxWasmModule(path: "m.wasm")
        #expect(module.path == "m.wasm")
        #expect(module.maxBytes == SandboxWasmPolicy.defaultMaximumModuleBytes)
        module.maxBytes = 9
        module.path = "n.wasm"
        #expect(module == SandboxWasmModule(path: "n.wasm", maxBytes: 9))
    }

    @Test("WASM validation accepts a well-formed module and normalizes its path")
    func wasmValid() throws {
        let workspace = SandboxWorkspace(name: "W", files: [SandboxFile(path: "assets/m.wasm", data: Self.wasmHeader)])
        let file = try SandboxWasmPolicy.validatedFile(for: SandboxWasmModule(path: "/assets/m.wasm"), in: workspace, configuration: .default)
        #expect(file.path == "assets/m.wasm")
        #expect(file.content.rawData == Self.wasmHeader)
        // Extension check is case-insensitive.
        let upper = SandboxWorkspace(name: "W", files: [SandboxFile(path: "M.WASM", data: Self.wasmHeader)])
        #expect(try SandboxWasmPolicy.validatedFile(for: SandboxWasmModule(path: "M.WASM"), in: upper, configuration: .default).path == "M.WASM")
        // Size boundary: exactly maxBytes passes.
        #expect(try SandboxWasmPolicy.validatedFile(for: SandboxWasmModule(path: "assets/m.wasm", maxBytes: 8), in: workspace, configuration: .default).sizeInBytes == 8)
    }

    @Test("WASM validation fails closed with the exact error for each rejection reason")
    func wasmRejections() {
        let workspace = SandboxWorkspace(name: "W", files: [
            SandboxFile(path: "m.wasm", data: Self.wasmHeader),
            SandboxFile(path: "bad.wasm", data: Data([0x00, 0x61, 0x73])),
            SandboxFile(path: "text.wasm", text: "not wasm"),
            SandboxFile(path: "m.js", data: Self.wasmHeader)
        ])
        func validate(_ module: SandboxWasmModule, _ configuration: SandboxConfiguration = .default) throws -> SandboxFile {
            try SandboxWasmPolicy.validatedFile(for: module, in: workspace, configuration: configuration)
        }
        #expect(throws: SandboxWasmError.webAssemblyDisabled) {
            try validate(SandboxWasmModule(path: "m.wasm"), SandboxConfiguration(enableWebAssembly: false))
        }
        for path in ["", "/", "//m.wasm", "../m.wasm", "a/../m.wasm", "./m.wasm", "a//m.wasm", "a\\m.wasm", "%2e%2e/m.wasm", "m.wasm/", String(repeating: "a", count: 508) + ".wasm"] {
            #expect(throws: SandboxWasmError.invalidPath(path)) { try validate(SandboxWasmModule(path: path)) }
        }
        #expect(throws: SandboxWasmError.invalidModule("m.js")) { try validate(SandboxWasmModule(path: "m.js")) }
        #expect(throws: SandboxWasmError.moduleNotFound("missing.wasm")) { try validate(SandboxWasmModule(path: "missing.wasm")) }
        #expect(throws: SandboxWasmError.invalidModule("bad.wasm")) { try validate(SandboxWasmModule(path: "bad.wasm")) }
        #expect(throws: SandboxWasmError.invalidModule("text.wasm")) { try validate(SandboxWasmModule(path: "text.wasm")) }
        #expect(throws: SandboxWasmError.moduleTooLarge(path: "m.wasm", size: 8, maximum: 7)) {
            try validate(SandboxWasmModule(path: "m.wasm", maxBytes: 7))
        }
        // Non-positive ceilings clamp to one byte instead of disabling the check.
        #expect(throws: SandboxWasmError.moduleTooLarge(path: "m.wasm", size: 8, maximum: 1)) {
            try validate(SandboxWasmModule(path: "m.wasm", maxBytes: -5))
        }
    }

    @Test("A caller cannot raise the WASM ceiling above the absolute maximum")
    func wasmAbsoluteCeiling() {
        let oversized = Data([0x00, 0x61, 0x73, 0x6D]) + Data(count: SandboxWasmPolicy.absoluteMaximumModuleBytes)
        let workspace = SandboxWorkspace(name: "W", files: [SandboxFile(path: "big.wasm", data: oversized)])
        #expect(throws: SandboxWasmError.moduleTooLarge(
            path: "big.wasm",
            size: SandboxWasmPolicy.absoluteMaximumModuleBytes + 4,
            maximum: SandboxWasmPolicy.absoluteMaximumModuleBytes
        )) {
            try SandboxWasmPolicy.validatedFile(for: SandboxWasmModule(path: "big.wasm", maxBytes: .max), in: workspace, configuration: .default)
        }
    }

    @Test("SandboxWasmError has a distinct localized description per case")
    func wasmErrorDescriptions() {
        let cases: [(SandboxWasmError, String)] = [
            (.webAssemblyDisabled, "WebAssembly execution is disabled by the sandbox configuration."),
            (.invalidPath("p"), "Invalid WebAssembly module path: p"),
            (.moduleNotFound("p"), "WebAssembly module not found in the sandbox workspace: p"),
            (.moduleTooLarge(path: "p", size: 9, maximum: 8), "WebAssembly module p is 9 bytes, exceeding the 8-byte limit."),
            (.invalidModule("p"), "WebAssembly module failed validation (expected a .wasm asset with a valid magic header): p")
        ]
        for (error, description) in cases {
            #expect(error.errorDescription == description)
            #expect(error.localizedDescription == description)
        }
        #expect(SandboxWasmError.invalidPath("a") != .invalidPath("b"))
        #expect(SandboxWasmError.invalidPath("a") != .moduleNotFound("a"))
    }
}

@Suite("Verification: Scope coding")
struct VerificationScopeCodingTests {
    @Test("SandboxScope round-trips every case through Codable and rejects malformed payloads")
    func scopeCodable() throws {
        for scope in [SandboxScope.session, .workspaceFile("a/b.txt"), .scheme("https")] {
            let data = try JSONEncoder().encode(scope)
            #expect(try JSONDecoder().decode(SandboxScope.self, from: data) == scope)
        }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SandboxScope.self, from: Data(#"{"bogus":{}}"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SandboxScope.self, from: Data("3".utf8)) }
    }
}
