import Foundation
import Testing
import ArchonContext

private actor SummarizerRecorder {
    private(set) var inputs: [[String]] = []
    private(set) var budgets: [ContextBudget] = []

    func record(_ fragments: [ContextFragment], _ budget: ContextBudget) {
        inputs.append(fragments.map(\.id))
        budgets.append(budget)
    }
}

/// Records its input and returns fragments reversed with inverted priorities so
/// the builder's re-ordering is observable.
private struct RecordingSummarizer: ContextSummarizer {
    let recorder: SummarizerRecorder

    func summarize(_ fragments: [ContextFragment], budget: ContextBudget) async throws -> [ContextFragment] {
        await recorder.record(fragments, budget)
        return fragments.reversed().map {
            ContextFragment(
                id: $0.id,
                source: $0.source,
                content: "sum(\($0.content))",
                priority: -$0.priority,
                metadata: $0.metadata,
                provenance: $0.provenance,
                trust: $0.trust
            )
        }
    }
}

private struct ThrowingSummarizer: ContextSummarizer {
    let error: any Error

    func summarize(_ fragments: [ContextFragment], budget: ContextBudget) async throws -> [ContextFragment] {
        throw error
    }
}

private struct EmptySummarizer: ContextSummarizer {
    func summarize(_ fragments: [ContextFragment], budget: ContextBudget) async throws -> [ContextFragment] { [] }
}

/// Ignores cancellation: signals start, spins until its task is cancelled,
/// then returns normally.
private struct CancellationIgnoringSummarizer: ContextSummarizer {
    let counter: CallCounter

    func summarize(_ fragments: [ContextFragment], budget: ContextBudget) async throws -> [ContextFragment] {
        await counter.increment()
        for _ in 0..<4_000 where !Task.isCancelled {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return fragments
    }
}

struct SummarizationLatencyVerificationTests {
    private func threeFragmentBuilder() -> ContextBuilder {
        ContextBuilder(contributors: [
            makeContributor(makeFragment("low", content: "l", priority: 1, provenance: "p://low", trust: .untrusted)),
            makeContributor(makeFragment("high", content: "h", priority: 3, provenance: "p://high", trust: .trusted)),
            makeContributor(makeFragment("mid", content: "m", priority: 2))
        ])
    }

    // MARK: Summarization

    @Test("Summarizer receives all fragments in deterministic order plus the caller's budget")
    func summarizerInputs() async throws {
        let recorder = SummarizerRecorder()
        let builder = threeFragmentBuilder()
        let budget = try ContextBudget(maxUTF8Bytes: 500, maxFragments: 2, maxTokens: 100)
        _ = try await builder.summarizedSnapshot(budget: budget, summarizer: RecordingSummarizer(recorder: recorder))
        _ = try await builder.summarizedSnapshot(summarizer: RecordingSummarizer(recorder: recorder))
        #expect(await recorder.inputs == [["high", "mid", "low"], ["high", "mid", "low"]])
        #expect(await recorder.budgets == [budget, try ContextBudget()])
    }

    @Test("Summarizer output is re-ordered deterministically and keeps per-fragment provenance and trust")
    func summarizerOutputReordered() async throws {
        let snapshot = try await threeFragmentBuilder().summarizedSnapshot(
            summarizer: RecordingSummarizer(recorder: SummarizerRecorder())
        )
        #expect(snapshot.fragments.map(\.id) == ["low", "mid", "high"])
        #expect(snapshot.fragments.map(\.content) == ["sum(l)", "sum(m)", "sum(h)"])
        #expect(snapshot.fragments.map(\.provenance) == ["p://low", nil, "p://high"])
        #expect(snapshot.fragments.map(\.trust) == [.untrusted, .unknown, .trusted])
    }

    @Test("Summarizer output is returned as-is without re-applying the budget (observed contract)")
    func summarizerOutputNotRebudgeted() async throws {
        let snapshot = try await threeFragmentBuilder().summarizedSnapshot(
            budget: try ContextBudget(maxFragments: 1),
            summarizer: RecordingSummarizer(recorder: SummarizerRecorder())
        )
        #expect(snapshot.fragments.count == 3)
    }

    @Test("Empty summarizer output yields an empty snapshot")
    func emptySummary() async throws {
        let snapshot = try await threeFragmentBuilder().summarizedSnapshot(summarizer: EmptySummarizer())
        #expect(snapshot.fragments.isEmpty)
    }

    @Test("Nil summarizer truncates even when fallbackToTruncation is false")
    func nilSummarizerIgnoresFallbackFlag() async throws {
        let builder = threeFragmentBuilder()
        let budget = try ContextBudget(maxFragments: 2)
        let summarized = try await builder.summarizedSnapshot(budget: budget, summarizer: nil, fallbackToTruncation: false)
        let plain = try await builder.snapshot(budget: budget)
        #expect(summarized.fragments == plain.fragments)
        #expect(summarized.fragments.map(\.id) == ["high", "mid"])
    }

    @Test("Failed summarizer fallback equals plain truncation; without fallback the typed error propagates")
    func failedSummarizer() async throws {
        let builder = threeFragmentBuilder()
        let budget = try ContextBudget(maxUTF8Bytes: 12)
        let failing = ThrowingSummarizer(error: ContextSummarizationError.failed("oom"))
        let fallback = try await builder.summarizedSnapshot(budget: budget, summarizer: failing, fallbackToTruncation: true)
        #expect(fallback.fragments == (try await builder.snapshot(budget: budget)).fragments)
        #expect(fallback.assembledText == "[high]\nh")
        await #expect(throws: ContextSummarizationError.failed("oom")) {
            try await builder.summarizedSnapshot(budget: budget, summarizer: failing, fallbackToTruncation: false)
        }
    }

    @Test("CancellationError thrown by a summarizer is never masked by fallback")
    func summarizerCancellationNotMasked() async {
        await #expect(throws: CancellationError.self) {
            try await threeFragmentBuilder().summarizedSnapshot(
                summarizer: ThrowingSummarizer(error: CancellationError()),
                fallbackToTruncation: true
            )
        }
    }

    @Test("Contributor failures propagate from summarizedSnapshot even with fallback enabled")
    func contributorFailureInSummarizedSnapshot() async {
        let builder = ContextBuilder(contributors: [FailingContributor(id: "bad")])
        await #expect(throws: FailingContributor.Failure(id: "bad")) {
            try await builder.summarizedSnapshot(
                summarizer: EmptySummarizer(),
                fallbackToTruncation: true
            )
        }
    }

    @Test("Cancellation is honored after a summarizer that ignores cancellation returns")
    func cancellationAfterSummarizer() async {
        let counter = CallCounter()
        let builder = threeFragmentBuilder()
        let task = Task {
            try await builder.summarizedSnapshot(summarizer: CancellationIgnoringSummarizer(counter: counter))
        }
        await counter.waitUntilStarted()
        #expect(await counter.count == 1)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("ContextSummarizationError cases are distinct with exact descriptions")
    func summarizationErrorDescriptions() {
        #expect(ContextSummarizationError.unavailable("x").errorDescription == "Context summarizer is unavailable: x")
        #expect(ContextSummarizationError.failed("y").errorDescription == "Context summarization failed: y")
        #expect((ContextSummarizationError.failed("y") as any Error).localizedDescription == "Context summarization failed: y")
        #expect(ContextSummarizationError.unavailable("x") != .failed("x"))
        #expect(ContextSummarizationError.unavailable("x") != .unavailable("y"))
    }

    // MARK: Latency policy

    @Test("ContributorLatencyPolicy stores its values, defaults to failClosed, and accepts the smallest positive timeout")
    func latencyPolicyValues() throws {
        let policy = try ContributorLatencyPolicy(perContributorTimeout: .milliseconds(250))
        #expect(policy.perContributorTimeout == .milliseconds(250))
        #expect(policy.onTimeout == .failClosed)
        #expect(policy.onTimeout == TimeoutAction.failClosed)
        #expect(try ContributorLatencyPolicy(perContributorTimeout: .nanoseconds(1)).perContributorTimeout == .nanoseconds(1))
        #expect(try ContributorLatencyPolicy(perContributorTimeout: .seconds(1), onTimeout: .failClosed) == ContributorLatencyPolicy(perContributorTimeout: .seconds(1)))
        #expect(try ContributorLatencyPolicy(perContributorTimeout: .seconds(1)) != ContributorLatencyPolicy(perContributorTimeout: .seconds(2)))
        #expect(throws: ContributorLatencyError.invalidPolicy) {
            try ContributorLatencyPolicy(perContributorTimeout: .nanoseconds(-1))
        }
    }

    @Test("ContributorLatencyError cases have exact descriptions and id-sensitive equality")
    func latencyErrorDescriptions() {
        #expect(ContributorLatencyError.invalidPolicy.errorDescription == "Contributor latency policies require a positive per-contributor timeout.")
        #expect(ContributorLatencyError.contributorTimeout(id: "mem").errorDescription == "Context contributor timed out: mem")
        #expect((ContributorLatencyError.contributorTimeout(id: "mem") as any Error).localizedDescription == "Context contributor timed out: mem")
        #expect(ContributorLatencyError.contributorTimeout(id: "a") != .contributorTimeout(id: "b"))
        #expect(ContributorLatencyError.contributorTimeout(id: "a") != .invalidPolicy)
    }

    @Test("Fast contributors produce identical snapshots with or without a latency policy")
    func policyTransparentForFastContributors() async throws {
        let builder = threeFragmentBuilder()
        let policy = try ContributorLatencyPolicy(perContributorTimeout: .seconds(10))
        let budget = try ContextBudget(maxFragments: 2)
        #expect(try await builder.snapshot(budget: budget, latencyPolicy: policy).fragments
            == builder.snapshot(budget: budget).fragments)
    }

    @Test("Contributor errors under a latency policy propagate as the original error, not a timeout")
    func policyPropagatesContributorError() async throws {
        let builder = ContextBuilder(contributors: [FailingContributor(id: "bad")])
        let policy = try ContributorLatencyPolicy(perContributorTimeout: .seconds(10))
        await #expect(throws: FailingContributor.Failure(id: "bad")) {
            try await builder.snapshot(latencyPolicy: policy)
        }
    }

    @Test("Timeouts fail promptly instead of waiting for the slow contributor")
    func timeoutIsPrompt() async throws {
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("slow", content: "never"), delay: .seconds(60))
        ])
        let policy = try ContributorLatencyPolicy(perContributorTimeout: .milliseconds(50))
        let start = ContinuousClock.now
        await #expect(throws: ContributorLatencyError.contributorTimeout(id: "slow")) {
            try await builder.snapshot(latencyPolicy: policy)
        }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test("Contributor timeouts are not masked by summarization fallback, and the summarizer never runs")
    func timeoutNotMaskedBySummarizationFallback() async throws {
        let recorder = SummarizerRecorder()
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("slow", content: "never"), delay: .seconds(60))
        ])
        let policy = try ContributorLatencyPolicy(perContributorTimeout: .milliseconds(50))
        await #expect(throws: ContributorLatencyError.contributorTimeout(id: "slow")) {
            try await builder.summarizedSnapshot(
                summarizer: RecordingSummarizer(recorder: recorder),
                fallbackToTruncation: true,
                latencyPolicy: policy
            )
        }
        #expect(await recorder.inputs.isEmpty)
    }

    @Test("Cancelling mid-flight under a latency policy yields CancellationError, not a timeout")
    func cancellationUnderPolicy() async throws {
        let counter = CallCounter()
        let builder = ContextBuilder(contributors: [CountingContributor(id: "c", counter: counter, delay: .seconds(60))])
        let policy = try ContributorLatencyPolicy(perContributorTimeout: .seconds(30))
        let task = Task { try await builder.snapshot(latencyPolicy: policy) }
        await counter.waitUntilStarted()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
