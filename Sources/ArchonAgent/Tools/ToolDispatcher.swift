import Foundation

/// Thread-safe registry holding available agent tools.
public final class ToolRegistry: @unchecked Sendable {
    private var tools: [String: any Tool] = [:]
    private let lock = NSLock()

    public init() {}

    /// Registers a tool into the registry.
    @discardableResult
    public func register(_ tool: any Tool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard tools[tool.definition.name] == nil else { return false }
        tools[tool.definition.name] = tool
        return true
    }

    /// Fetches all active tool definitions for LLM prompt injection.
    public func definitions() -> [ToolDefinition] {
        lock.lock()
        defer { lock.unlock() }
        return tools.values
            .map(\.definition)
            .sorted { lhs, rhs in
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.id < rhs.id
            }
    }

    /// Looks up a registered tool by its name.
    public func tool(named name: String) -> (any Tool)? {
        lock.lock()
        defer { lock.unlock() }
        return tools[name]
    }
}

/// Dynamic Tool Dispatcher that isolates tool execution, validates JSON inputs against declared schemas,
/// and handles runtime execution errors cleanly without breaking the agent loop.
public struct ToolDispatcher: Sendable {
    private static let maximumOutputBytes = 1 * 1024 * 1024
    public let registry: ToolRegistry
    public let authorizationPolicy: ToolAuthorizationPolicy
    public let effectLedger: (any ToolEffectLedger)?
    /// When true, side-effecting tools require host/user approval if the
    /// visible conversation includes untrusted external content. Read-only
    /// tools remain governed only by the base authorization policy.
    public let untrustedContextRequiresApproval: Bool

    public init(
        registry: ToolRegistry = ToolRegistry(),
        authorizationPolicy: ToolAuthorizationPolicy = ToolAuthorizationPolicy(),
        effectLedger: (any ToolEffectLedger)? = nil,
        untrustedContextRequiresApproval: Bool = true
    ) {
        self.registry = registry
        self.authorizationPolicy = authorizationPolicy
        self.effectLedger = effectLedger
        self.untrustedContextRequiresApproval = untrustedContextRequiresApproval
    }

    /// Dispatches a batch of tool calls and returns results mapped by call ID.
    /// Untrusted output produced earlier in the batch is visible to later
    /// authorization decisions even before the host appends it to persistent
    /// conversation history.
    public func dispatch(toolCalls: [ToolCall], conversationHistory: [ChatMessage] = []) async -> [ChatMessage] {
        var results: [ChatMessage] = []
        var effectiveHistory = conversationHistory
        for call in toolCalls {
            let resultMessage = await execute(call: call, conversationHistory: effectiveHistory)
            results.append(resultMessage)
            effectiveHistory.append(resultMessage)
        }
        return results
    }

    /// Safely executes a single tool call with error recovery.
    public func execute(call: ToolCall, conversationHistory: [ChatMessage] = []) async -> ChatMessage {
        guard let tool = registry.tool(named: call.name) else {
            return ChatMessage.toolResult("Error: Tool '\(call.name)' is not registered.", toolCallId: call.id)
        }
        guard authorizationPolicy.allows(tool) else {
            return ChatMessage.toolResult(
                "Authorization required for tool '\(call.name)'. Add the tool to the application's explicit capability allowlist.",
                toolCallId: call.id
            )
        }
        if untrustedContextRequiresApproval,
           tool.authorizationRequirement == .explicitApproval,
           containsUntrustedExternalContent(conversationHistory),
           !call.userApproved {
            return ChatMessage.toolResult(
                "Approval required for tool '\(call.name)' because the conversation contains untrusted external content. Show the exact call to the user and retry with host-controlled approval.",
                toolCallId: call.id
            )
        }

        if let effectLedger {
            do {
                switch try await effectLedger.reserve(callID: call.id, toolName: call.name) {
                case .replay(let receipt):
                    return ChatMessage.toolResult(receipt.output, toolCallId: call.id, provenance: tool.outputProvenance)
                case .inFlight:
                    return ChatMessage.toolResult("Tool call is already executing.", toolCallId: call.id)
                case .execute:
                    break
                }
            } catch {
                return ChatMessage.toolResult("Unable to reserve tool effect safely.", toolCallId: call.id)
            }
        }

        do {
            try tool.definition.validate(argumentsJSON: call.arguments)
            let output = Self.boundedOutput(try await tool.call(argumentsJSON: call.arguments))
            if let effectLedger {
                try? await effectLedger.record(ToolEffectReceipt(
                    callID: call.id,
                    toolName: call.name,
                    output: output
                ))
            }
            return ChatMessage.toolResult(output, toolCallId: call.id, provenance: tool.outputProvenance)
        } catch {
            if let effectLedger {
                try? await effectLedger.release(callID: call.id)
            }
            let reason = (error as? ToolValidationError)?.errorDescription ?? "The tool failed without exposing internal details."
            return ChatMessage.toolResult("Execution Error in '\(call.name)': \(reason)", toolCallId: call.id)
        }
    }

    private func containsUntrustedExternalContent(_ history: [ChatMessage]) -> Bool {
        history.contains { message in
            message.isUntrustedExternalContent || message.content.contains("<reference_data>")
        }
    }

    private static func boundedOutput(_ output: String) -> String {
        guard output.utf8.count > maximumOutputBytes else { return output }
        let prefix = output.utf8.prefix(maximumOutputBytes)
        return String(decoding: prefix, as: UTF8.self) + "\n[output truncated]"
    }
}
