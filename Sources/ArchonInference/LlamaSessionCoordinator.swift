import Foundation
import ArchonAgent
import ArchonCore

/// Serializes session loading, unloading, and single-context generation execution.
actor LlamaSessionCoordinator {
    private let source: LlamaModelSource
    private let configuration: LlamaConfiguration
    private let explicitPeakMemoryBytes: UInt64?
    private let backend: any LlamaBackendDriver
    private let memoryBudgetProvider: @Sendable () -> UInt64

    private var cachedSession: (any LlamaLoadedSession)?
    private var loadingTask: Task<any LlamaLoadedSession, Error>?
    private var activeGenerationLock = false
    private var generationWaiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    init(
        source: LlamaModelSource,
        configuration: LlamaConfiguration,
        explicitPeakMemoryBytes: UInt64?,
        backend: any LlamaBackendDriver,
        memoryBudgetProvider: @escaping @Sendable () -> UInt64
    ) {
        self.source = source
        self.configuration = configuration
        self.explicitPeakMemoryBytes = explicitPeakMemoryBytes
        self.backend = backend
        self.memoryBudgetProvider = memoryBudgetProvider
    }

    func loadedSession() async throws -> any LlamaLoadedSession {
        if let cachedSession {
            return cachedSession
        }
        let task = loadingTask ?? makeLoadingTask()
        loadingTask = task

        let session: any LlamaLoadedSession
        do {
            session = try await task.value
        } catch {
            if loadingTask == task {
                loadingTask = nil
            }
            throw error
        }

        if loadingTask == task {
            cachedSession = session
            loadingTask = nil
            return session
        }
        if let cachedSession, cachedSession === session {
            return session
        }
        // `unload()` ran while this load was in flight; release the late session
        // instead of resurrecting it as the cached session.
        await session.unload()
        throw CancellationError()
    }

    private func makeLoadingTask() -> Task<any LlamaLoadedSession, Error> {
        let source = self.source
        let configuration = self.configuration
        let explicitPeak = self.explicitPeakMemoryBytes
        let backend = self.backend
        let budgetProvider = self.memoryBudgetProvider

        return Task<any LlamaLoadedSession, Error> {
            try configuration.validate()
            let metadata = try LlamaGGUFInspector.inspect(
                source: source,
                allowSymlinks: configuration.allowSymlinks
            )
            let predictedPeak = explicitPeak
                ?? metadata.estimatedMemory(contextLength: configuration.contextLength).peakBytes
            guard predictedPeak > 0 else {
                throw LlamaProviderError.memoryEstimateUnavailable
            }
            let availableBudget = budgetProvider()
            guard predictedPeak <= availableBudget else {
                throw LlamaProviderError.insufficientMemory(
                    predictedPeakBytes: predictedPeak,
                    availableBudgetBytes: availableBudget
                )
            }
            try Task.checkCancellation()
            return try await backend.loadSession(
                source: source,
                configuration: configuration,
                metadata: metadata
            )
        }
    }

    func streamEvents(
        prompt: [ChatMessage],
        tools: [ToolDefinition],
        options: GenerationOptions
    ) -> AsyncThrowingStream<LlamaStreamTokenEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await acquireGenerationSlot()
                    defer { releaseGenerationSlot() }
                    try Task.checkCancellation()

                    let session = try await loadedSession()
                    for try await event in session.generateStream(
                        prompt: prompt,
                        tools: tools,
                        options: options,
                        configuration: configuration
                    ) {
                        try Task.checkCancellation()
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func unload() async {
        loadingTask?.cancel()
        loadingTask = nil
        if let session = cachedSession {
            cachedSession = nil
            await session.unload()
        }
    }

    private func acquireGenerationSlot() async throws {
        try Task.checkCancellation()
        if !activeGenerationLock {
            activeGenerationLock = true
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) -> Void in
                enqueueGenerationWaiter(id: waiterID, continuation: continuation)
            }
        } onCancel: {
            Task { await self.cancelGenerationWaiter(waiterID) }
        }
    }

    private func enqueueGenerationWaiter(id: UUID, continuation: CheckedContinuation<Void, Error>) {
        if Task.isCancelled {
            continuation.resume(throwing: CancellationError())
            return
        }
        generationWaiters.append((id: id, continuation: continuation))
    }

    private func cancelGenerationWaiter(_ waiterID: UUID) {
        guard let index = generationWaiters.firstIndex(where: { $0.id == waiterID }) else { return }
        generationWaiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func releaseGenerationSlot() {
        if !generationWaiters.isEmpty {
            generationWaiters.removeFirst().continuation.resume()
            return
        }
        activeGenerationLock = false
    }
}
