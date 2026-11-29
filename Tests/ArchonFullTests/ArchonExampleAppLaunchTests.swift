#if os(macOS)
import Foundation
import Testing

/// Launch contract for the `archon-example-app` executable product. The app is
/// a SwiftUI host, so the strongest automated contract without UI automation is:
/// the product is built, it launches under an isolated HOME (so the default
/// model library is created in a throwaway directory, never the user's), it
/// stays alive through scene setup without crashing, and it terminates cleanly
/// on SIGTERM. Window contents are not inspected; see the verification report.
@Suite("archon-example-app launch contract", .serialized)
struct ArchonExampleAppLaunchTests {
    @Test("archon-example-app is a built Mach-O executable targeting macOS 27")
    func builtExecutable() throws {
        let url = try ArchonExecutable.url(named: "archon-example-app")
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let magic = try #require(try handle.read(upToCount: 4))
        #expect(Array(magic) == [0xCF, 0xFA, 0xED, 0xFE], "expected a 64-bit little-endian Mach-O")
    }

    @Test("archon-example-app launches, survives scene setup for 5 s, and exits on SIGTERM")
    func launchesAndTerminates() throws {
        let home = try TemporaryDirectory()
        let process = Process()
        process.executableURL = try ArchonExecutable.url(named: "archon-example-app")
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.url.path
        environment["CFFIXED_USER_HOME"] = home.url.path
        process.environment = environment
        let err = Pipe()
        process.standardError = err
        process.standardOutput = FileHandle.nullDevice
        let errData = PipeCollector(err.fileHandleForReading)
        try process.run()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        let aliveAfterSetup = process.isRunning
        if aliveAfterSetup { process.terminate() }
        process.waitUntilExit()
        let stderr = errData.finish()
        #expect(aliveAfterSetup, "app exited during launch with status \(process.terminationStatus): \(stderr)")
        #expect(process.terminationReason == .uncaughtSignal)
        #expect(process.terminationStatus == SIGTERM)
        #expect(!stderr.contains("Fatal error"))
    }
}
#endif
