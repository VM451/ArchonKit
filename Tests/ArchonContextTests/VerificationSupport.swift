import Foundation
import ArchonContext

/// Test doubles for the `ContextContributor` / `ContextSummarizer` seams.
/// These stand in for host-supplied collaborators only; `ContextBuilder`
/// itself is always exercised for real.
struct StaticContributor: ContextContributor {
    let id: String
    let fragment: ContextFragment
    var delay: Duration = .zero

    func makeContextFragment() async throws -> ContextFragment {
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        return fragment
    }
}

struct FailingContributor: ContextContributor {
    struct Failure: Error, Equatable {
        let id: String
    }

    let id: String
    var delay: Duration = .zero

    func makeContextFragment() async throws -> ContextFragment {
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        throw Failure(id: id)
    }
}

actor CallCounter {
    private(set) var count = 0
    private(set) var started = false

    func increment() {
        count += 1
        started = true
    }

    /// Polls until a call is observed. Bounded so a regression fails instead of hanging.
    func waitUntilStarted() async {
        for _ in 0..<2_000 where !started {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Counts invocations and then sleeps for `delay` (honoring cancellation).
struct CountingContributor: ContextContributor {
    let id: String
    let counter: CallCounter
    var delay: Duration = .zero

    func makeContextFragment() async throws -> ContextFragment {
        await counter.increment()
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        return ContextFragment(id: id, source: id, content: id)
    }
}

/// Counts characters (grapheme clusters) as tokens, so tests can prove that an
/// injected estimator — not the default UTF-8 estimator — drives token budgets.
struct CharacterCountEstimator: ContextTokenEstimator {
    func estimateTokens(_ text: String) -> Int { text.count }
}

func makeFragment(
    _ id: String,
    content: String,
    priority: Int = 0,
    metadata: [String: String] = [:],
    provenance: String? = nil,
    trust: ContextTrust = .unknown
) -> ContextFragment {
    ContextFragment(
        id: id,
        source: id,
        content: content,
        priority: priority,
        metadata: metadata,
        provenance: provenance,
        trust: trust
    )
}

func makeContributor(_ fragment: ContextFragment, delay: Duration = .zero) -> StaticContributor {
    StaticContributor(id: fragment.id, fragment: fragment, delay: delay)
}
