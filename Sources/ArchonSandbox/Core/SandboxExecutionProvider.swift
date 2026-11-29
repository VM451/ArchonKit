import Foundation

/// Describes the isolation boundary used by a sandbox executor.
///
/// In-process WebKit is useful for local mini-apps, but it is not equivalent to
/// a process, container, or microVM. Keeping this value explicit prevents a
/// local WebKit adapter from making stronger isolation claims than it can prove.
public enum IsolationLevel: String, Codable, Hashable, Sendable {
    case inProcessWebKit
    case localProcess
    case remoteContainer
    case remoteMicroVM
}

/// A bounded script request for an execution provider.
public struct SandboxExecutionRequest: Codable, Hashable, Sendable {
    public let script: String
    public let timeout: TimeInterval?

    public init(script: String, timeout: TimeInterval? = nil) {
        self.script = script
        self.timeout = timeout
    }
}

public struct SandboxResourceUsage: Codable, Hashable, Sendable {
    public let duration: TimeInterval
    public let outputBytes: Int

    public init(duration: TimeInterval, outputBytes: Int) {
        self.duration = max(0, duration)
        self.outputBytes = max(0, outputBytes)
    }
}

/// Provider-neutral execution result with an explicit isolation declaration.
public struct SandboxExecutionResult: Codable, Hashable, Sendable {
    public let output: String
    public let isolationLevel: IsolationLevel
    public let networkAccessPermitted: Bool
    public let duration: TimeInterval
    public let resourceUsage: SandboxResourceUsage

    public init(
        output: String,
        isolationLevel: IsolationLevel,
        networkAccessPermitted: Bool,
        duration: TimeInterval,
        resourceUsage: SandboxResourceUsage? = nil
    ) {
        self.output = output
        self.isolationLevel = isolationLevel
        self.networkAccessPermitted = networkAccessPermitted
        self.duration = duration
        self.resourceUsage = resourceUsage ?? SandboxResourceUsage(
            duration: duration,
            outputBytes: output.utf8.count
        )
    }
}

/// ArchonKit-owned execution contract for local WebKit and optional remote
/// container/microVM adapters. Remote implementations must disclose their
/// network dependence and must not be presented as local execution.
public protocol SandboxExecutionProvider: Sendable {
    var isolationLevel: IsolationLevel { get }
    var isNetworkDependent: Bool { get }
    func execute(_ request: SandboxExecutionRequest) async throws -> SandboxExecutionResult
}

/// Executes JavaScript in an already-bound `SandboxEngine`.
public actor InProcessWebKitExecutionProvider: SandboxExecutionProvider {
    public nonisolated let isolationLevel: IsolationLevel = .inProcessWebKit
    public nonisolated let isNetworkDependent = false

    private let engine: SandboxEngine

    public init(engine: SandboxEngine) {
        self.engine = engine
    }

    public func execute(_ request: SandboxExecutionRequest) async throws -> SandboxExecutionResult {
        try Task.checkCancellation()
        guard !request.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SandboxError.invalidExecutionRequest("Script must not be empty.")
        }
        if let timeout = request.timeout, !(timeout.isFinite && timeout > 0) {
            throw SandboxError.invalidExecutionRequest("Timeout must be greater than zero.")
        }

        let start = ContinuousClock.now
        let output: String
        if let timeout = request.timeout {
            // The evaluator (WebKit) may ignore task cancellation, so the
            // timeout must not wait for it to return: race unstructured tasks.
            let engine = self.engine
            let race = ExecutionRace()
            let work = Task {
                do {
                    race.finish(.success(try await engine.evaluateScript(request.script)))
                } catch {
                    race.finish(.failure(error))
                }
            }
            let timer = Task {
                do {
                    try await Task.sleep(for: .seconds(timeout))
                    race.finish(.failure(SandboxError.timeout("script execution")))
                } catch {}
            }
            defer {
                work.cancel()
                timer.cancel()
            }
            output = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { race.await($0) }
            } onCancel: {
                race.finish(.failure(CancellationError()))
            }
        } else {
            output = try await engine.evaluateScript(request.script)
        }
        try Task.checkCancellation()

        let duration = start.duration(to: .now)
        return SandboxExecutionResult(
            output: output,
            isolationLevel: isolationLevel,
            networkAccessPermitted: engine.configuration.allows(.network),
            duration: duration.timeInterval
        )
    }
}

/// First-result-wins rendezvous between the evaluation, its timeout, and cancellation.
private final class ExecutionRace: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<String, any Error>?
    private var continuation: CheckedContinuation<String, any Error>?

    func finish(_ result: Result<String, any Error>) {
        lock.lock()
        guard self.result == nil else {
            lock.unlock()
            return
        }
        self.result = result
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    func await(_ continuation: CheckedContinuation<String, any Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let components = self.components
        return TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1_000_000_000_000_000_000
    }
}
