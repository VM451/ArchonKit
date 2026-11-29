#if os(macOS)
import Foundation
import Testing
import ArchonComputerUse

/// Fake host CLI written as a /bin/sh script. Only the external process I/O is
/// mocked; the Swift adapters under test run unmodified. The script appends
/// its argv (one argument per line, then "--END--") to a log, prints the
/// configured stdout, and exits with the configured status.
private struct FakeCLI {
    let directory: URL
    let executable: URL
    let argvLog: URL

    init(stdout: String, exitCode: Int32 = 0) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("archon-cu-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        executable = directory.appendingPathComponent("fake-cli")
        argvLog = directory.appendingPathComponent("argv.log")
        let payload = directory.appendingPathComponent("stdout.txt")
        try stdout.write(to: payload, atomically: true, encoding: .utf8)
        let script = """
        #!/bin/sh
        for arg in "$@"; do printf '%s\\n' "$arg" >> '\(argvLog.path)'; done
        printf '%s\\n' '--END--' >> '\(argvLog.path)'
        cat '\(payload.path)'
        exit \(exitCode)
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func invocations() throws -> [[String]] {
        guard FileManager.default.fileExists(atPath: argvLog.path) else { return [] }
        let lines = try String(contentsOf: argvLog, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var result: [[String]] = []
        var current: [String] = []
        for line in lines {
            if line == "--END--" { result.append(current); current = [] } else if !line.isEmpty { current.append(line) }
        }
        return result
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

private let snapshotJSON = #"{"title":"Inbox","url":"https://mail.example.com/","elements":[{"ref":"@e1","role":"button","label":"Compose"}]}"#

@Suite("Host CLI provider contracts (macOS)")
struct CLIProviderContractTests {
    @Test("agent-browser: verbs send exact argv, with and without a session")
    func agentBrowserArgv() async throws {
        let cli = try FakeCLI(stdout: "ok")
        defer { cli.remove() }
        let withSession = AgentBrowserCLIProvider(executableURL: cli.executable, session: "work")
        #expect(withSession.session == "work")
        #expect(withSession.executableURL == cli.executable)
        try await withSession.navigate(to: URL(string: "https://example.com/a?b=1")!)
        try await withSession.activate(ref: "@e1")
        try await withSession.fill(ref: "@e2", text: "two words")
        try await withSession.back()
        let bare = AgentBrowserCLIProvider(executableURL: cli.executable)
        #expect(bare.session == nil)
        try await bare.back()
        #expect(try cli.invocations() == [
            ["open", "https://example.com/a?b=1", "--session", "work"],
            ["click", "@e1", "--session", "work"],
            ["fill", "@e2", "two words", "--session", "work"],
            ["back", "--session", "work"],
            ["back"]
        ])
    }

    @Test("agent-browser: snapshot JSON is returned and parsed into a page snapshot")
    func agentBrowserSnapshot() async throws {
        let cli = try FakeCLI(stdout: snapshotJSON)
        defer { cli.remove() }
        let provider = AgentBrowserCLIProvider(executableURL: cli.executable, session: "s1")
        let raw = try await provider.snapshotJSON()
        #expect(String(decoding: raw, as: UTF8.self).contains("\"Compose\""))
        let page = try await provider.currentSnapshot()
        #expect(page.title == "Inbox")
        #expect(page.url.absoluteString == "https://mail.example.com/")
        #expect(page.elements == [BrowserElementSnapshot(ref: "@e1", role: "button", label: "Compose")])
        #expect(try cli.invocations() == [["snapshot", "--session", "s1"], ["snapshot", "--session", "s1"]])

        let semantic = try await BrowserSemanticBridge(provider: provider, pageURL: page.url).captureSnapshot()
        #expect(semantic.screenID == "https://mail.example.com/")
        #expect(semantic.elements.map(\.id) == ["@e1"])
    }

    @Test("agent-browser: non-JSON snapshot output yields an empty about:blank page")
    func agentBrowserGarbageSnapshot() async throws {
        let cli = try FakeCLI(stdout: "warning: chrome not running")
        defer { cli.remove() }
        let page = try await AgentBrowserCLIProvider(executableURL: cli.executable).currentSnapshot()
        #expect(page.url.absoluteString == "about:blank")
        #expect(page.elements.isEmpty)
    }

    @Test("agent-browser: non-zero exits fail with verificationFailed for every verb")
    func agentBrowserFailures() async throws {
        let cli = try FakeCLI(stdout: "boom-output", exitCode: 7)
        defer { cli.remove() }
        let provider = AgentBrowserCLIProvider(executableURL: cli.executable)
        await #expect(throws: ComputerUseError.verificationFailed("agent-browser snapshot failed (7)")) {
            try await provider.snapshotJSON()
        }
        await #expect(throws: ComputerUseError.verificationFailed("agent-browser snapshot failed (7)")) {
            try await provider.currentSnapshot()
        }
        await #expect(throws: ComputerUseError.verificationFailed("agent-browser open failed: boom-output")) {
            try await provider.navigate(to: URL(string: "https://example.com")!)
        }
        await #expect(throws: ComputerUseError.verificationFailed("agent-browser fill failed: boom-output")) {
            try await provider.fill(ref: "@e1", text: "x")
        }
        await #expect(throws: ComputerUseError.verificationFailed("agent-browser back failed")) {
            try await provider.back()
        }
        let (data, code) = try await provider.run(arguments: ["anything"])
        #expect(code == 7)
        #expect(String(decoding: data, as: UTF8.self) == "boom-output")
    }

    @Test("cua-driver: verbs send exact argv including pid, window, and token")
    func cuaDriverArgv() async throws {
        let cli = try FakeCLI(stdout: #"{"windows":[]}"#)
        defer { cli.remove() }
        let driver = CUADriverProvider(executableURL: cli.executable)
        #expect(driver.executableURL == cli.executable)
        #expect(String(decoding: try await driver.listWindowsJSON(), as: UTF8.self) == #"{"windows":[]}"#)
        _ = try await driver.windowStateJSON(pid: 321, windowID: "w-7")
        try await driver.click(token: "@e3", pid: 321, windowID: "w-7")
        try await driver.typeText("hello world", token: "@e4", pid: 321, windowID: "w-7")
        #expect(try cli.invocations() == [
            ["list_windows"],
            ["get_window_state", "--pid", "321", "--window", "w-7"],
            ["click", "--pid", "321", "--window", "w-7", "--token", "@e3"],
            ["type_text", "--pid", "321", "--window", "w-7", "--token", "@e4", "hello world"]
        ])
    }

    @Test("cua-driver: non-zero exits fail with verificationFailed for every verb")
    func cuaDriverFailures() async throws {
        let cli = try FakeCLI(stdout: "ax-denied", exitCode: 1)
        defer { cli.remove() }
        let driver = CUADriverProvider(executableURL: cli.executable)
        await #expect(throws: ComputerUseError.verificationFailed("cua-driver list_windows failed")) {
            try await driver.listWindowsJSON()
        }
        await #expect(throws: ComputerUseError.verificationFailed("cua-driver get_window_state failed")) {
            try await driver.windowStateJSON(pid: 1, windowID: "w")
        }
        await #expect(throws: ComputerUseError.verificationFailed("cua-driver click failed: ax-denied")) {
            try await driver.click(token: "@e1", pid: 1, windowID: "w")
        }
        await #expect(throws: ComputerUseError.verificationFailed("cua-driver type_text failed: ax-denied")) {
            try await driver.typeText("x", token: "@e1", pid: 1, windowID: "w")
        }
    }

    @Test("DesktopObservationProvider: exact-window state feeds the controller")
    func desktopObservationProvider() async throws {
        let cli = try FakeCLI(stdout: #"{"elements":[{"token":"@e1","role":"button","label":"Save"},{"token":"","role":"x"}]}"#)
        defer { cli.remove() }
        let window = DesktopWindow(pid: 77, windowID: "doc-1", appIdentifier: "com.example.editor", title: "Doc")
        let provider = DesktopObservationProvider(driver: CUADriverProvider(executableURL: cli.executable), window: window)
        let desktop = try await provider.snapshot()
        #expect(desktop.window == window)
        #expect(desktop.elements == [DesktopElementSnapshot(token: "@e1", role: "button", label: "Save")])

        let controller = ComputerUseController(observationProvider: provider)
        let semantic = try await controller.observe()
        #expect(semantic.screenID == "com.example.editor/doc-1")
        #expect(semantic.elements == [SemanticElement(id: "@e1", role: "button", label: "Save")])
        #expect(try cli.invocations() == Array(repeating: ["get_window_state", "--pid", "77", "--window", "doc-1"], count: 2))
    }

    @Test("DesktopObservationProvider: driver failure propagates through observe()")
    func desktopObservationFailure() async throws {
        let cli = try FakeCLI(stdout: "", exitCode: 2)
        defer { cli.remove() }
        let window = DesktopWindow(pid: 1, windowID: "w", appIdentifier: "a", title: "t")
        let controller = ComputerUseController(
            observationProvider: DesktopObservationProvider(driver: CUADriverProvider(executableURL: cli.executable), window: window)
        )
        await #expect(throws: ComputerUseError.verificationFailed("cua-driver get_window_state failed")) {
            try await controller.observe()
        }
        #expect(await controller.state == .idle)
    }

    @Test("Missing executables throw a launch error instead of hanging")
    func missingExecutable() async {
        let missing = URL(fileURLWithPath: "/nonexistent/archon-\(UUID().uuidString)")
        await #expect(throws: (any Error).self) {
            try await CUADriverProvider(executableURL: missing).run(arguments: [])
        }
        await #expect(throws: (any Error).self) {
            try await AgentBrowserCLIProvider(executableURL: missing).navigate(to: URL(string: "https://example.com")!)
        }
    }

    @Test("stderr is merged into the returned output")
    func stderrMerged() async throws {
        let (data, code) = try await CUADriverProvider(executableURL: URL(fileURLWithPath: "/bin/sh"))
            .run(arguments: ["-c", "printf out; printf err >&2; exit 4"])
        #expect(code == 4)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("out") && text.contains("err"))
    }

    @Test("Concurrent CLI runs complete independently")
    func concurrentRuns() async throws {
        let driver = CUADriverProvider(executableURL: URL(fileURLWithPath: "/bin/sh"))
        let outputs = try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<12 {
                group.addTask {
                    let (data, _) = try await driver.run(arguments: ["-c", "printf \(index)"])
                    return String(decoding: data, as: UTF8.self)
                }
            }
            var all: [String] = []
            for try await output in group { all.append(output) }
            return all
        }
        #expect(Set(outputs) == Set((0..<12).map(String.init)))
    }
}
#endif
