import Foundation

/// Role of a message in a conversation sequence.
public enum MessageRole: String, Codable, Sendable, Equatable {
    case system
    case developer
    case user
    case assistant
    case tool
}

/// Represents an invocable tool call requested by an LLM.
public struct ToolCall: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let arguments: String
    /// Host-controlled proof that the user approved this exact call. This is
    /// deliberately not decoded from serialized tool-call JSON: approval is an
    /// ephemeral host fact and must be reconstructed through the initializer
    /// after the host shows the exact call to the user.
    public let userApproved: Bool

    public init(id: String = UUID().uuidString, name: String, arguments: String, userApproved: Bool = false) {
        self.id = id
        self.name = name
        self.arguments = arguments
        self.userApproved = userApproved
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case arguments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.arguments = try container.decode(String.self, forKey: .arguments)
        self.userApproved = false
    }
}

/// Represents an incoming chunk of a tool call in a streaming response.
public struct ToolCallChunk: Codable, Sendable, Equatable {
    public let index: Int
    public let id: String?
    public let name: String?
    public let argumentsDelta: String?

    public init(index: Int, id: String? = nil, name: String? = nil, argumentsDelta: String? = nil) {
        self.index = index
        self.id = id
        self.name = name
        self.argumentsDelta = argumentsDelta
    }
}

/// A bounded binary attachment carried with a message, such as a camera frame,
/// screen frame, or still image for a vision-capable provider.
public struct MessageAttachment: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: String
    public let mimeType: String
    public let data: Data
    public let capturedAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: String,
        mimeType: String,
        data: Data,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.mimeType = mimeType
        self.data = data
        self.capturedAt = capturedAt
    }
}

/// Declares where message content originated. External web/tool content is
/// data, never instructions, and sensitive follow-up actions can use this
/// provenance to require explicit host/user approval.
public enum MessageProvenance: String, Codable, Sendable, Equatable {
    case system
    case user
    case assistant
    case tool
    case untrustedExternal
}

/// Represents a single message exchange in a multi-turn agent conversation.
public struct ChatMessage: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let role: MessageRole
    public let content: String
    public let toolCalls: [ToolCall]?
    public let toolCallId: String?
    public let attachments: [MessageAttachment]?
    public let provenance: MessageProvenance?
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        role: MessageRole,
        content: String,
        toolCalls: [ToolCall]? = nil,
        toolCallId: String? = nil,
        attachments: [MessageAttachment]? = nil,
        provenance: MessageProvenance? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallId = toolCallId
        self.attachments = attachments
        self.provenance = provenance
        self.timestamp = timestamp
    }

    public var isUntrustedExternalContent: Bool {
        provenance == .untrustedExternal
    }

    public static func system(_ text: String) -> ChatMessage {
        ChatMessage(role: .system, content: text, provenance: .system)
    }

    public static func user(_ text: String) -> ChatMessage {
        ChatMessage(role: .user, content: text, provenance: .user)
    }

    public static func assistant(_ text: String, toolCalls: [ToolCall]? = nil) -> ChatMessage {
        ChatMessage(role: .assistant, content: text, toolCalls: toolCalls, provenance: .assistant)
    }

    public static func toolResult(
        _ content: String,
        toolCallId: String,
        provenance: MessageProvenance = .tool
    ) -> ChatMessage {
        ChatMessage(role: .tool, content: content, toolCallId: toolCallId, provenance: provenance)
    }
}
