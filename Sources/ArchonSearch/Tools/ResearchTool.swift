import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

#if !LOCAL_STUB
@FoundationModels.Generable
public struct ResearchArguments: Sendable, Codable {
    public var topic: String
    public var maxRounds: Int?
    public var maxDocuments: Int?

    public init(topic: String, maxRounds: Int? = nil, maxDocuments: Int? = nil) {
        self.topic = topic
        self.maxRounds = maxRounds
        self.maxDocuments = maxDocuments
    }
}
#else
public struct ResearchArguments: Sendable, Codable {
    public var topic: String
    public var maxRounds: Int?
    public var maxDocuments: Int?

    public init(topic: String, maxRounds: Int? = nil, maxDocuments: Int? = nil) {
        self.topic = topic
        self.maxRounds = maxRounds
        self.maxDocuments = maxDocuments
    }
}
#endif

/// High-level multi-step autonomous research tool coordinating search, retrieval, and citation verification.
public struct ResearchTool: Tool, Sendable {
    public let name = "deep_research"
    public let description = "Performs bounded autonomous multi-step research on a topic, returning structured findings with verified citations."
    public let coordinator: ResearchCoordinator

    public init(coordinator: ResearchCoordinator) {
        self.coordinator = coordinator
    }

    public init(
        searchEngine: any SearchEngine = DuckDuckGoSearchEngine(),
        retrievalRouter: RetrievalRouter = RetrievalRouter(),
        options: ResearchOptions = ResearchOptions()
    ) {
        self.coordinator = ResearchCoordinator(
            searchEngine: searchEngine,
            retrievalRouter: retrievalRouter,
            options: options
        )
    }

    public init(
        searxngClient: SearXNGClient,
        retrievalRouter: RetrievalRouter = RetrievalRouter(),
        options: ResearchOptions = ResearchOptions()
    ) {
        self.init(searchEngine: searxngClient, retrievalRouter: retrievalRouter, options: options)
    }

    /// Primary structured execution entry point.
    public func execute(topic: String, maxRounds: Int? = nil, maxDocuments: Int? = nil) async throws -> String {
        var options = coordinator.options
        if let maxRounds { options.maxRounds = max(1, min(maxRounds, 10)) }
        if let maxDocuments { options.maxDocuments = max(1, min(maxDocuments, 50)) }
        let report = try await coordinator.research(topic: topic, options: options)
        var lines: [String] = [
            "# Research Report: \(report.query)", "", "## Summary", report.summary, "", "## Key Findings"
        ]

        for section in report.sections {
            lines.append(contentsOf: ["### \(section.heading)", section.content, ""])
        }

        if !report.citations.isEmpty {
            lines.append("## Verified Citations")
            for (idx, citation) in report.citations.enumerated() {
                let title = citation.title ?? "Source"
                lines.append("[\(idx + 1)] \(title) - \(citation.url.absoluteString)")
            }
        }

        return lines.joined(separator: "\n")
    }

    /// Invokes the tool using a JSON string.
    public func call(argumentsJSON: String) async throws -> String {
        guard let data = argumentsJSON.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let topic = json["topic"] as? String ?? json["query"] as? String else {
            throw SearchError.extraction(reason: "deep_research requires a 'topic' or 'query' string parameter.")
        }
        return try await execute(topic: topic, maxRounds: json["maxRounds"] as? Int, maxDocuments: json["maxDocuments"] as? Int)
    }
}

#if !LOCAL_STUB
@available(macOS 26.0, iOS 26.0, visionOS 26.0, *)
extension ResearchTool: FoundationModels.Tool {
    public typealias Arguments = ResearchArguments
    public typealias Output = String

    public func call(arguments: ResearchArguments) async throws -> String {
        try await execute(
            topic: arguments.topic,
            maxRounds: arguments.maxRounds,
            maxDocuments: arguments.maxDocuments
        )
    }
}
#endif
