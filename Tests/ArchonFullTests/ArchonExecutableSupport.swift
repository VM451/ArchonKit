#if os(macOS)
import Foundation
import Testing

/// Locates and runs the package's executable products as child processes.
/// The test target cannot depend on executable targets without editing
/// Package.swift, so the binaries are found next to the test bundle (or via
/// `ARCHON_EXECUTABLE_DIR`). A missing binary is a recorded failure, never a skip.
enum ArchonExecutable {
    struct Result {
        let status: Int32
        let reason: Process.TerminationReason
        let stdout: String
        let stderr: String
    }

    static func url(named name: String) throws -> URL {
        var candidates: [URL] = []
        if let directory = ProcessInfo.processInfo.environment["ARCHON_EXECUTABLE_DIR"] {
            candidates.append(URL(fileURLWithPath: directory).appendingPathComponent(name))
        }
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent(name))
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(root.appendingPathComponent(".build/out/Products/Debug/\(name)"))
        candidates.append(root.appendingPathComponent(".build/debug/\(name)"))
        guard let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw MissingExecutable(name: name, searched: candidates.map(\.path))
        }
        return found
    }

    struct MissingExecutable: Error, CustomStringConvertible {
        let name: String
        let searched: [String]
        var description: String {
            "\(name) was not built. Run `swift build --product \(name)` first. Searched: \(searched.joined(separator: ", "))"
        }
    }

    /// Runs `name` with an isolated HOME so no command can touch the real
    /// user's Application Support model library.
    static func run(
        _ name: String,
        _ arguments: [String],
        workingDirectory: URL? = nil,
        environment overrides: [String: String] = [:],
        timeout: TimeInterval = 60
    ) throws -> Result {
        let home = try TemporaryDirectory()
        let process = Process()
        process.executableURL = try url(named: name)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.url.path
        environment["CFFIXED_USER_HOME"] = home.url.path
        for (key, value) in overrides { environment[key] = value }
        process.environment = environment
        process.currentDirectoryURL = workingDirectory ?? home.url
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let outData = PipeCollector(out.fileHandleForReading)
        let errData = PipeCollector(err.fileHandleForReading)
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            Issue.record("\(name) \(arguments) timed out after \(timeout)s")
        }
        process.waitUntilExit()
        return Result(
            status: process.terminationStatus,
            reason: process.terminationReason,
            stdout: outData.finish(),
            stderr: errData.finish()
        )
    }
}

/// Drains a pipe on a background thread so large outputs cannot deadlock.
final class PipeCollector: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()
    private var data = Data()
    private let done = DispatchSemaphore(value: 0)

    init(_ handle: FileHandle) {
        self.handle = handle
        Thread.detachNewThread { [self] in
            let all = handle.readDataToEndOfFile()
            lock.lock(); data = all; lock.unlock()
            done.signal()
        }
    }

    func finish() -> String {
        done.wait()
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}

final class TemporaryDirectory {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("archon-full-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ text: String, to relativePath: String) throws -> URL {
        let target = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target)
        return target
    }
}
#endif
