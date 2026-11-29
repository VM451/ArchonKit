import Foundation
import ArchonCore

public enum ContextTrust: String, Codable, CaseIterable, Sendable {
    case trusted
    case untrusted
    case unknown
}

public struct ContextFragment: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let source: String
    public let content: String
    public let priority: Int
    public let metadata: [String: String]
    public let provenance: String?
    public let trust: ContextTrust

    public init(
        id: String = UUID().uuidString,
        source: String,
        content: String,
        priority: Int = 0,
        metadata: [String: String] = [:],
        provenance: String? = nil,
        trust: ContextTrust = .unknown
    ) {
        self.id = id
        self.source = source
        self.content = content
        self.priority = priority
        self.metadata = metadata
        self.provenance = provenance
        self.trust = trust
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, content, priority, metadata, provenance, trust
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.source = try container.decode(String.self, forKey: .source)
        self.content = try container.decode(String.self, forKey: .content)
        self.priority = try container.decode(Int.self, forKey: .priority)
        self.metadata = try container.decodeIfPresent([String: String].self, forKey: .metadata) ?? [:]
        self.provenance = try container.decodeIfPresent(String.self, forKey: .provenance)
        self.trust = try container.decodeIfPresent(ContextTrust.self, forKey: .trust) ?? .unknown
    }
}

/// Bounds applied when assembling request-scoped context.
///
/// The byte budget is measured on the UTF-8 representation of the final
/// assembled text. The builder includes fragments in descending priority order
/// and truncates only the final included fragment when necessary. It never
/// persists or mutates the underlying contributor data.
public struct ContextBudget: Equatable, Sendable {
    public let maxUTF8Bytes: Int?
    public let maxFragments: Int?
    public let maxTokens: Int?

    public init(maxUTF8Bytes: Int? = nil, maxFragments: Int? = nil, maxTokens: Int? = nil) throws {
        if let maxUTF8Bytes, maxUTF8Bytes < 0 {
            throw ContextBuilderError.invalidBudget
        }
        if let maxFragments, maxFragments < 0 {
            throw ContextBuilderError.invalidBudget
        }
        if let maxTokens, maxTokens < 0 {
            throw ContextBuilderError.invalidBudget
        }
        self.maxUTF8Bytes = maxUTF8Bytes
        self.maxFragments = maxFragments
        self.maxTokens = maxTokens
    }
}

public enum ContextBuilderError: Error, LocalizedError, Equatable, Sendable {
    case invalidBudget

    public var errorDescription: String? {
        switch self {
        case .invalidBudget:
            "Context budgets must use non-negative limits."
        }
    }
}

public struct ContextSnapshot: Codable, Equatable, Sendable {
    public let fragments: [ContextFragment]
    public let createdAt: Date

    public init(fragments: [ContextFragment], createdAt: Date = Date()) {
        self.fragments = Self.ordered(fragments)
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            fragments: container.decode([ContextFragment].self, forKey: .fragments),
            createdAt: container.decode(Date.self, forKey: .createdAt)
        )
    }

    public var assembledText: String {
        fragments
            .map { "[\($0.source)]\n\($0.content)" }
            .joined(separator: "\n\n")
    }

    private enum CodingKeys: String, CodingKey {
        case fragments
        case createdAt
    }

    private static func ordered(_ fragments: [ContextFragment]) -> [ContextFragment] {
        fragments.sorted {
            if $0.priority != $1.priority {
                return $0.priority > $1.priority
            }
            if $0.id != $1.id {
                return $0.id < $1.id
            }
            if $0.source != $1.source {
                return $0.source < $1.source
            }
            if $0.content != $1.content {
                return $0.content < $1.content
            }
            if $0.provenance != $1.provenance {
                guard let lhs = $0.provenance else { return true }
                guard let rhs = $1.provenance else { return false }
                return lhs < rhs
            }
            if $0.trust != $1.trust {
                return $0.trust.rawValue < $1.trust.rawValue
            }
            return $0.metadata.sorted(by: <).lexicographicallyPrecedes($1.metadata.sorted(by: <)) {
                ($0.key, $0.value) < ($1.key, $1.value)
            }
        }
    }
}

public protocol ContextContributor: Sendable {
    var id: String { get }
    func makeContextFragment() async throws -> ContextFragment
}

public protocol ContextTokenEstimator: Sendable {
    func estimateTokens(_ text: String) -> Int
}

/// A deterministic, dependency-free fallback estimator. Hosts can inject a
/// model-family tokenizer when exact token accounting is available.
public struct UTF8ContextTokenEstimator: ContextTokenEstimator, Sendable {
    public init() {}

    public func estimateTokens(_ text: String) -> Int {
        max(0, (text.utf8.count + 3) / 4)
    }
}

/// Builds current request context. It deliberately does not persist memory or execute actions.
public actor ContextBuilder {
    private var contributors: [String: any ContextContributor] = [:]
    private let tokenEstimator: any ContextTokenEstimator

    public init(
        contributors: [any ContextContributor] = [],
        tokenEstimator: any ContextTokenEstimator = UTF8ContextTokenEstimator()
    ) {
        self.tokenEstimator = tokenEstimator
        for contributor in contributors where !contributor.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.contributors[contributor.id] = contributor
        }
    }

    /// Registers a contributor, ignoring blank identifiers fail-closed so an
    /// unaddressable contributor can never enter deterministic ordering.
    public func register(_ contributor: any ContextContributor) {
        guard !contributor.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        contributors[contributor.id] = contributor
    }

    public func removeContributor(id: String) {
        contributors.removeValue(forKey: id)
    }

    public func snapshot(
        budget: ContextBudget? = nil,
        latencyPolicy: ContributorLatencyPolicy? = nil
    ) async throws -> ContextSnapshot {
        try Task.checkCancellation()
        let fragments = try await collectFragments(latencyPolicy: latencyPolicy)
        try Task.checkCancellation()
        return ContextSnapshot(
            fragments: Self.apply(budget: budget, to: fragments, tokenEstimator: tokenEstimator)
        )
    }

    /// Builds a snapshot through a host-supplied summarizer. A `nil`
    /// summarizer, or a throwing one when `fallbackToTruncation` is set, falls
    /// back to deterministic truncation. Summarized fragments keep their own
    /// provenance and trust; ordering is re-applied deterministically.
    public func summarizedSnapshot(
        budget: ContextBudget? = nil,
        summarizer: (any ContextSummarizer)? = nil,
        fallbackToTruncation: Bool = true,
        latencyPolicy: ContributorLatencyPolicy? = nil
    ) async throws -> ContextSnapshot {
        try Task.checkCancellation()
        let fragments = try await collectFragments(latencyPolicy: latencyPolicy)
        try Task.checkCancellation()
        let ordered = ContextSnapshot(fragments: fragments).fragments
        guard let summarizer else {
            return ContextSnapshot(
                fragments: Self.apply(budget: budget, to: ordered, tokenEstimator: tokenEstimator)
            )
        }
        do {
            try Task.checkCancellation()
            let effectiveBudget = try budget ?? ContextBudget()
            let summarized = try await summarizer.summarize(ordered, budget: effectiveBudget)
            try Task.checkCancellation()
            return ContextSnapshot(fragments: summarized)
        } catch {
            if error is CancellationError {
                throw error
            }
            guard fallbackToTruncation else {
                throw error
            }
            return ContextSnapshot(
                fragments: Self.apply(budget: budget, to: ordered, tokenEstimator: tokenEstimator)
            )
        }
    }

    private func collectFragments(latencyPolicy: ContributorLatencyPolicy?) async throws -> [ContextFragment] {
        let orderedContributors = contributors.values.sorted { $0.id < $1.id }
        return try await withThrowingTaskGroup(of: (Int, ContextFragment).self, returning: [ContextFragment].self) { group in
            for (index, contributor) in orderedContributors.enumerated() {
                group.addTask {
                    try Task.checkCancellation()
                    if let latencyPolicy {
                        return (index, try await Self.withContributorTimeout(
                            latencyPolicy.perContributorTimeout,
                            id: contributor.id
                        ) {
                            try await contributor.makeContextFragment()
                        })
                    }
                    return (index, try await contributor.makeContextFragment())
                }
            }

            // Normalize by contributor order, not completion order.
            var fragments = [ContextFragment?](repeating: nil, count: orderedContributors.count)
            for try await (index, fragment) in group {
                fragments[index] = fragment
            }
            return fragments.compactMap { $0 }
        }
    }

    private static func withContributorTimeout(
        _ timeout: Duration,
        id: String,
        operation: @escaping @Sendable () async throws -> ContextFragment
    ) async throws -> ContextFragment {
        let outcome: ContributorTimeoutOutcome = await withTaskGroup(of: ContributorTimeoutOutcome.self) { group in
            group.addTask {
                do {
                    return .success(try await operation())
                } catch {
                    return .failure(ContributorBoxedError(error))
                }
            }
            group.addTask {
                do {
                    try await Task.sleep(for: timeout)
                    return .timeout
                } catch {
                    return .failure(ContributorBoxedError(error))
                }
            }
            let first = await group.next() ?? .timeout
            group.cancelAll()
            for await _ in group {}
            return first
        }
        switch outcome {
        case .success(let fragment):
            return fragment
        case .timeout:
            throw ContributorLatencyError.contributorTimeout(id: id)
        case .failure(let boxed):
            throw boxed.error
        }
    }

    private static func apply(
        budget: ContextBudget?,
        to fragments: [ContextFragment],
        tokenEstimator: any ContextTokenEstimator
    ) -> [ContextFragment] {
        guard let budget,
              budget.maxUTF8Bytes != nil || budget.maxFragments != nil || budget.maxTokens != nil
        else {
            return fragments
        }

        let ordered = ContextSnapshot(fragments: fragments).fragments
        var result: [ContextFragment] = []
        result.reserveCapacity(min(ordered.count, budget.maxFragments ?? ordered.count))
        var usedBytes = 0
        var usedTokens = 0

        for fragment in ordered {
            if let maxFragments = budget.maxFragments,
               result.count >= maxFragments {
                break
            }

            let separator = result.isEmpty ? "" : "\n\n"
            let header = "[\(fragment.source)]\n"
            let fullContent = fragment.content
            var content = fullContent
            if let maxBytes = budget.maxUTF8Bytes {
                let available = maxBytes - usedBytes - separator.utf8.count - header.utf8.count
                guard available >= 0 else { break }
                content = Self.prefix(content, maxUTF8Bytes: available)
            }
            if let maxTokens = budget.maxTokens {
                let overhead = tokenEstimator.estimateTokens(separator + header)
                let available = maxTokens - usedTokens - overhead
                guard available >= 0 else { break }
                content = Self.prefix(content, maxTokens: available, estimator: tokenEstimator)
            }

            let addedBytes = separator.utf8.count + header.utf8.count + content.utf8.count
            let addedTokens = tokenEstimator.estimateTokens(separator + header + content)
            if let maxBytes = budget.maxUTF8Bytes, usedBytes + addedBytes > maxBytes { break }
            if let maxTokens = budget.maxTokens, usedTokens + addedTokens > maxTokens { break }
            result.append(
                ContextFragment(
                    id: fragment.id,
                    source: fragment.source,
                    content: content,
                    priority: fragment.priority,
                    metadata: fragment.metadata.merging(
                        content == fullContent ? [:] : ["archon.truncated": "true"]
                    ) { _, new in new },
                    provenance: fragment.provenance,
                    trust: fragment.trust
                )
            )
            usedBytes += addedBytes
            usedTokens += addedTokens
            if content.utf8.count < fullContent.utf8.count {
                break
            }
        }
        return result
    }

    private static func prefix(_ value: String, maxUTF8Bytes: Int) -> String {
        guard maxUTF8Bytes > 0 else { return "" }
        var result = ""
        result.reserveCapacity(min(value.utf8.count, maxUTF8Bytes))
        for character in value {
            let candidate = result + String(character)
            guard candidate.utf8.count <= maxUTF8Bytes else { break }
            result = candidate
        }
        return result
    }

    private static func prefix(
        _ value: String,
        maxTokens: Int,
        estimator: any ContextTokenEstimator
    ) -> String {
        guard maxTokens > 0 else { return "" }
        var result = ""
        for character in value {
            let candidate = result + String(character)
            guard estimator.estimateTokens(candidate) <= maxTokens else { break }
            result = candidate
        }
        return result
    }
}

private enum ContributorTimeoutOutcome: Sendable {
    case success(ContextFragment)
    case timeout
    case failure(ContributorBoxedError)
}

private struct ContributorBoxedError: @unchecked Sendable {
    let error: Error

    init(_ error: Error) {
        self.error = error
    }
}
