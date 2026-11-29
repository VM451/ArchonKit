import Foundation
import MCP
import ArchonCore

extension MCP.Client {
    /// Actor-isolated capability update. Swift forbids cross-actor property
    /// mutation, so the adapter hops through this helper instead of assigning
    /// `capabilities` directly. The SDK reads the live property during
    /// initialize, so applying before `connect()` advertises exactly the
    /// installed hosted capabilities.
    func setArchonCapabilities(_ capabilities: Capabilities) {
        self.capabilities = capabilities
    }
}

/// ArchonKit policy adapter over the official Model Context Protocol Swift SDK.
///
/// The official SDK owns MCP wire types, protocol negotiation, and transport
/// behavior. ArchonKit keeps its own `MCPTransport`, risk classification, typed
/// errors, and host permission boundary so callers do not depend on vendor
/// types. Authentication remains a consuming-app responsibility through
/// already-resolved request headers; credentials are never discovered or
/// persisted by this adapter.
public actor OfficialMCPTransport: MCPTransport {
    public let endpoint: URL

    /// Server notifications forwarded to ArchonKit consumers. Anything outside
    /// this allowlist is never surfaced: unknown or arbitrary vendor
    /// notifications are dropped at the adapter boundary instead of being
    /// forwarded to host streams.
    public static let forwardedNotificationMethods: Set<String> = [
        MCP.ProgressNotification.name,
        MCP.ToolListChangedNotification.name,
        MCP.ResourceListChangedNotification.name,
        MCP.PromptListChangedNotification.name,
        MCP.ResourceUpdatedNotification.name,
        MCP.LogMessageNotification.name
    ]

    private let client: MCP.Client
    private let transport: MCP.HTTPClientTransport
    private var connected = false
    private var authorizedToolNames: Set<String> = []
    private var hostedCapabilities = MCPHostedCapabilities()
    private var progressContinuations: [MCP.ProgressToken: AsyncThrowingStream<MCPStreamEvent, Error>.Continuation] = [:]
    private var notificationContinuations: [UUID: AsyncThrowingStream<MCPStreamEvent, Error>.Continuation] = [:]
    private var activeRequestIDs: Set<MCP.ID> = []

    /// Creates the adapter. `authorizer` passes through to the official SDK
    /// transport untouched: ArchonKit never stores, prints, or caches the
    /// credentials it produces, and validation/header callbacks run on the
    /// SDK's networking path. Pass nil to send no Authorization headers.
    public init(
        endpoint: URL,
        configuration: URLSessionConfiguration = .default,
        headers: [String: String] = [:],
        streaming: Bool = true,
        requestTimeout: TimeInterval? = 60,
        clientName: String = "ArchonKit",
        clientVersion: String = "1.0",
        authorizer: (any MCP.HTTPClientAuthorizer)? = nil
    ) {
        self.endpoint = endpoint

        // Do not mutate a configuration owned by the consuming application.
        // URLSessionConfiguration is reference-backed on Apple platforms, so
        // the adapter must apply its timeout to an isolated copy.
        let sessionConfiguration = (configuration.copy() as? URLSessionConfiguration) ?? configuration
        // Preserve custom URL protocol handlers on the isolated configuration.
        // This is required for host-owned networking policies and deterministic
        // test fixtures; assigning the array does not mutate the caller's copy.
        sessionConfiguration.protocolClasses = configuration.protocolClasses
        if let requestTimeout {
            sessionConfiguration.timeoutIntervalForRequest = max(requestTimeout, 0)
        }

        let requestModifier: (URLRequest) -> URLRequest = { request in
            var request = request
            for (field, value) in headers {
                request.setValue(value, forHTTPHeaderField: field)
            }
            return request
        }

        self.transport = MCP.HTTPClientTransport(
            endpoint: endpoint,
            configuration: sessionConfiguration,
            streaming: streaming,
            authorizer: authorizer,
            requestModifier: requestModifier
        )
        self.client = MCP.Client(name: clientName, version: clientVersion)
    }

    public func connect() async throws {
        try Self.ensureNetworkAllowed()
        do {
            // Advertise hosted capabilities before the initialize handshake
            // so the server negotiates against exactly what the host provides.
            await applyHostedCapabilities()
            _ = try await client.connect(transport: transport)
            await client.onNotification(MCP.ProgressNotification.self) { [weak self] message in
                guard let self else { return }
                await self.route(progress: message.params)
            }
            await client.onNotification(MCP.ToolListChangedNotification.self) { [weak self] _ in
                guard let self else { return }
                await self.broadcast(method: MCP.ToolListChangedNotification.name, params: nil)
            }
            await client.onNotification(MCP.ResourceListChangedNotification.self) { [weak self] _ in
                guard let self else { return }
                await self.broadcast(method: MCP.ResourceListChangedNotification.name, params: nil)
            }
            await client.onNotification(MCP.PromptListChangedNotification.self) { [weak self] _ in
                guard let self else { return }
                await self.broadcast(method: MCP.PromptListChangedNotification.name, params: nil)
            }
            await client.onNotification(MCP.ResourceUpdatedNotification.self) { [weak self] message in
                guard let self else { return }
                await self.broadcast(
                    method: MCP.ResourceUpdatedNotification.name,
                    params: .object(["uri": .string(message.params.uri)])
                )
            }
            await client.onNotification(MCP.LogMessageNotification.self) { [weak self] message in
                guard let self else { return }
                var parameters: [String: JSONValue] = [
                    "level": .string(message.params.level.rawValue),
                    "data": Self.jsonValue(from: message.params.data)
                ]
                if let logger = message.params.logger {
                    parameters["logger"] = .string(logger)
                }
                await self.broadcast(
                    method: MCP.LogMessageNotification.name,
                    params: .object(parameters)
                )
            }
            connected = true
        } catch {
            throw Self.mapped(error)
        }
    }

    /// Streams connection-level server notifications (list changes, resource
    /// updates, log messages) for the lifetime of the connection. Progress
    /// notifications stay scoped to their tool stream. The stream ends when
    /// the consumer terminates it or the transport disconnects.
    public func notificationStream() async -> AsyncThrowingStream<MCPStreamEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<MCPStreamEvent, Error>.makeStream()
        guard connected else {
            continuation.finish(throwing: MCPTransportError.notConnected)
            return stream
        }
        let id = UUID()
        notificationContinuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeNotificationContinuation(id) }
        }
        return stream
    }

    /// Teardown ordering (both `disconnect` spellings): (1) finish ArchonKit
    /// stream continuations so consumers observe termination promptly, (2)
    /// cancel SDK request contexts while the connection is still live — the
    /// official SDK keeps the HTTP request task separate from its message
    /// loop, so merely finishing the ArchonKit stream could otherwise leave an
    /// in-flight POST waiting — (3) clear tool grants, (4) disconnect the SDK
    /// client. Hosted capabilities persist across disconnect; pass `.init()`
    /// to `setHostedCapabilities` to clear them. Idempotent.
    public func disconnect() async {
        // Cancel request contexts while the client connection is still live.
        // The official SDK keeps the HTTP request task separate from its
        // message loop; merely finishing the ArchonKit stream can otherwise leave
        // an in-flight POST waiting for a server response.
        let requestIDs = Array(activeRequestIDs)
        for requestID in requestIDs {
            try? await client.cancelRequest(
                requestID,
                reason: "The ArchonKit MCP transport is disconnecting."
            )
        }
        await finishTeardown()
    }

    /// Bounded variant of `disconnect()`: the SDK request-context
    /// cancellations race a `timeout` sleep so teardown never blocks past the
    /// bound, then teardown completes in the same order as `disconnect()`.
    public func disconnect(timeout: TimeInterval) async {
        let requestIDs = Array(activeRequestIDs)
        if timeout > 0, !requestIDs.isEmpty {
            let client = self.client
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    for requestID in requestIDs {
                        try? await client.cancelRequest(
                            requestID,
                            reason: "The ArchonKit MCP transport is disconnecting."
                        )
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(max(timeout, 0)))
                }
                await group.next()
                group.cancelAll()
            }
        } else {
            for requestID in requestIDs {
                try? await client.cancelRequest(
                    requestID,
                    reason: "The ArchonKit MCP transport is disconnecting."
                )
            }
        }
        await finishTeardown()
    }

    private func finishTeardown() async {
        activeRequestIDs.removeAll()
        authorizedToolNames.removeAll()
        for continuation in progressContinuations.values {
            continuation.finish(throwing: CancellationError())
        }
        progressContinuations.removeAll()
        for continuation in notificationContinuations.values {
            continuation.finish(throwing: CancellationError())
        }
        notificationContinuations.removeAll()
        await client.disconnect()
        connected = false
    }

    public func listTools() async throws -> [MCPTool] {
        try requireConnection()
        do {
            var tools: [MCPTool] = []
            var cursor: String?
            var pagination = MCPPaginationGuard()
            repeat {
                try pagination.checkPage()
                let page = try await client.listTools(cursor: cursor)
                tools.append(contentsOf: try page.tools.map(Self.archonTool(from:)))
                try MCPPaginationGuard.checkCollection(count: tools.count)
                guard let nextCursor = page.nextCursor else { break }
                try pagination.checkCursor(nextCursor)
                cursor = nextCursor
            } while true
            return tools
        } catch {
            throw Self.mapped(error)
        }
    }

    public func callTool(name: String, arguments: [String: JSONValue]) async throws -> MCPToolResult {
        try requireConnection()
        guard authorizedToolNames.contains(name) else {
            throw ArchonCoreError.invalidConfiguration("MCP tool \(name) has not been approved by the host.")
        }
        do {
            return try await callToolWithRequestContext(
                name: name,
                arguments: arguments,
                progressToken: nil
            )
        } catch {
            throw Self.mapped(error)
        }
    }

    public func streamTool(
        name: String,
        arguments: [String: JSONValue]
    ) async -> AsyncThrowingStream<MCPStreamEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<MCPStreamEvent, Error>.makeStream()
        guard connected else {
            continuation.finish(throwing: MCPTransportError.notConnected)
            return stream
        }
        guard authorizedToolNames.contains(name) else {
            continuation.finish(throwing: ArchonCoreError.invalidConfiguration("MCP tool \(name) has not been approved by the host."))
            return stream
        }
        do {
            try Self.ensureNetworkAllowed()
        } catch {
            continuation.finish(throwing: error)
            return stream
        }

        let progressToken = MCP.ProgressToken.unique()
        progressContinuations[progressToken] = continuation
        let task = Task { [weak self] in
            guard let self else {
                continuation.finish(throwing: MCPTransportError.notConnected)
                return
            }
            do {
                let result = try await self.callToolWithRequestContext(
                    name: name,
                    arguments: arguments,
                    progressToken: progressToken
                )
                continuation.yield(.result(result))
                continuation.finish()
            } catch {
                continuation.finish(throwing: Self.mapped(error))
            }
            await self.removeProgressContinuation(progressToken)
        }
        // Stream termination cancels the SDK request context: cancelling the
        // task trips the `withTaskCancellationHandler` inside
        // `callToolWithRequestContext`, which issues `client.cancelRequest`
        // for the in-flight tool call.
        continuation.onTermination = { [weak self] _ in
            task.cancel()
            Task { await self?.removeProgressContinuation(progressToken) }
        }
        return stream
    }

    public func listResources() async throws -> [MCPResource] {
        try requireConnection()
        do {
            var resources: [MCPResource] = []
            var cursor: String?
            var pagination = MCPPaginationGuard()
            repeat {
                try pagination.checkPage()
                let page = try await client.listResources(cursor: cursor)
                resources.append(contentsOf: page.resources.map {
                    MCPResource(
                        id: $0.uri,
                        uri: $0.uri,
                        name: $0.name,
                        description: $0.description ?? "",
                        mimeType: $0.mimeType
                    )
                })
                try MCPPaginationGuard.checkCollection(count: resources.count)
                guard let nextCursor = page.nextCursor else { break }
                try pagination.checkCursor(nextCursor)
                cursor = nextCursor
            } while true
            return resources
        } catch {
            throw Self.mapped(error)
        }
    }

    public func readResource(uri: String) async throws -> [MCPResourceContent] {
        try requireConnection()
        do {
            let contents = try await client.readResource(uri: uri)
            guard contents.count <= MCPTransportLimits.maximumCollectionItems else {
                throw MCPTransportError.collectionTooLarge(maximumItems: MCPTransportLimits.maximumCollectionItems)
            }
            return contents.map {
                MCPResourceContent(
                    uri: $0.uri,
                    mimeType: $0.mimeType,
                    text: $0.text,
                    blob: $0.blob
                )
            }
        } catch {
            throw Self.mapped(error)
        }
    }

    public func listPrompts() async throws -> [MCPPrompt] {
        try requireConnection()
        do {
            var prompts: [MCPPrompt] = []
            var cursor: String?
            var pagination = MCPPaginationGuard()
            repeat {
                try pagination.checkPage()
                let page = try await client.listPrompts(cursor: cursor)
                prompts.append(contentsOf: page.prompts.map(Self.archonPrompt(from:)))
                try MCPPaginationGuard.checkCollection(count: prompts.count)
                guard let nextCursor = page.nextCursor else { break }
                try pagination.checkCursor(nextCursor)
                cursor = nextCursor
            } while true
            return prompts
        } catch {
            throw Self.mapped(error)
        }
    }

    public func getPrompt(name: String, arguments: [String: String]) async throws -> MCPPromptResult {
        try requireConnection()
        do {
            let result = try await client.getPrompt(
                name: name,
                arguments: arguments.isEmpty ? nil : arguments
            )
            guard result.messages.count <= MCPTransportLimits.maximumCollectionItems else {
                throw MCPTransportError.collectionTooLarge(maximumItems: MCPTransportLimits.maximumCollectionItems)
            }
            return MCPPromptResult(
                description: result.description,
                messages: result.messages.map(Self.archonPromptMessage(from:))
            )
        } catch {
            throw Self.mapped(error)
        }
    }

    private func requireConnection() throws {
        guard connected else { throw MCPTransportError.notConnected }
        try Self.ensureNetworkAllowed()
    }

    /// ZeroCloud gate: the SDK opens its own URLSession requests, so the
    /// adapter must enforce the ArchonCore egress policy before each one.
    private nonisolated static func ensureNetworkAllowed() throws {
        try ArchonNetworkSecurity.ensureRemoteNetworkAllowed(provider: "MCP official SDK transport")
    }

    public func setAuthorizedToolNames(_ names: Set<String>) async {
        authorizedToolNames = names
    }

    /// Installs host-provided MCP client capabilities. Handlers apply
    /// immediately; capability advertisement takes effect on `connect()`
    /// (including reconnects). Unlike tool grants, hosted capabilities persist
    /// across `disconnect()`; pass `.init()` to clear them.
    public func setHostedCapabilities(_ capabilities: MCPHostedCapabilities) async {
        hostedCapabilities = capabilities
        await applyHostedCapabilities()
    }

    private func applyHostedCapabilities() async {
        if hostedCapabilities.roots != nil {
            await client.withMethodHandler(MCP.ListRoots.self) { [weak self] _ in
                guard let self else { throw MCPTransportError.notConnected }
                return try await self.handleListRoots()
            }
        }
        if hostedCapabilities.sampling != nil {
            await client.withMethodHandler(MCP.CreateSamplingMessage.self) { [weak self] params in
                guard let self else { throw MCPTransportError.notConnected }
                return try await self.handleSampling(params)
            }
        }
        if hostedCapabilities.elicitation != nil {
            await client.withMethodHandler(MCP.CreateElicitation.self) { [weak self] params in
                guard let self else { throw MCPTransportError.notConnected }
                return try await self.handleElicitation(params)
            }
        }
        await client.setArchonCapabilities(MCP.Client.Capabilities(
            sampling: hostedCapabilities.sampling == nil ? nil : .init(),
            elicitation: hostedCapabilities.elicitation == nil ? nil : .init(),
            roots: hostedCapabilities.roots == nil ? nil : .init()
        ))
    }

    func handleListRoots() async throws -> MCP.ListRoots.Result {
        guard let roots = hostedCapabilities.roots else {
            throw MCPTransportError.unsupported("roots/list")
        }
        let hosted = try await roots()
        guard hosted.count <= MCPTransportLimits.maximumCollectionItems else {
            throw MCPTransportError.collectionTooLarge(maximumItems: MCPTransportLimits.maximumCollectionItems)
        }
        return MCP.ListRoots.Result(roots: hosted.map { MCP.Root(uri: $0.uri, name: $0.name) })
    }

    func handleSampling(_ params: MCP.CreateSamplingMessage.Parameters) async throws -> MCP.CreateSamplingMessage.Result {
        guard let sampling = hostedCapabilities.sampling else {
            throw MCPTransportError.unsupported("sampling/createMessage")
        }
        let response = try await sampling(Self.samplingRequest(from: params))
        return MCP.CreateSamplingMessage.Result(
            model: response.model,
            stopReason: response.stopReason.map(MCP.Sampling.StopReason.init(rawValue:)),
            role: .assistant,
            content: .single(.text(response.text))
        )
    }

    func handleElicitation(_ params: MCP.CreateElicitation.Parameters) async throws -> MCP.CreateElicitation.Result {
        guard let elicitation = hostedCapabilities.elicitation else {
            throw MCPTransportError.unsupported("elicitation/create")
        }
        let response = try await elicitation(Self.elicitationRequest(from: params))
        let action: MCP.CreateElicitation.Result.Action = switch response.action {
        case .accept: .accept
        case .decline: .decline
        case .cancel: .cancel
        }
        return MCP.CreateElicitation.Result(
            action: action,
            content: response.action == .accept ? response.content?.mapValues(Self.mcpValue(from:)) : nil
        )
    }

    private func callToolWithRequestContext(
        name: String,
        arguments: [String: JSONValue],
        progressToken: MCP.ProgressToken?
    ) async throws -> MCPToolResult {
        try requireConnection()
        let metadata = progressToken.map { MCP.Metadata(progressToken: $0) }
        let context: MCP.RequestContext<MCP.CallTool.Result> = try await client.callTool(
            name: name,
            arguments: arguments.mapValues(Self.mcpValue(from:)),
            meta: metadata
        )
        activeRequestIDs.insert(context.requestID)

        defer {
            activeRequestIDs.remove(context.requestID)
        }
        let result = try await withTaskCancellationHandler {
            try await context.value
        } onCancel: {
            Task {
                try? await client.cancelRequest(
                    context.requestID,
                    reason: "The ArchonKit stream consumer was cancelled."
                )
            }
        }
        guard result.content.count <= MCPTransportLimits.maximumCollectionItems else {
            throw MCPTransportError.collectionTooLarge(maximumItems: MCPTransportLimits.maximumCollectionItems)
        }
        return Self.archonToolResult(from: result)
    }

    private func route(progress: MCP.ProgressNotification.Parameters) {
        guard let continuation = progressContinuations[progress.progressToken] else {
            return
        }

        var parameters: [String: JSONValue] = [
            "progressToken": Self.jsonValue(from: progress.progressToken),
            "progress": .number(progress.progress)
        ]
        if let total = progress.total {
            parameters["total"] = .number(total)
        }
        if let message = progress.message {
            parameters["message"] = .string(message)
        }
        continuation.yield(
            .notification(
                method: MCP.ProgressNotification.name,
                params: .object(parameters)
            )
        )
    }

    private func removeProgressContinuation(_ token: MCP.ProgressToken) {
        progressContinuations[token] = nil
    }

    private func broadcast(method: String, params: JSONValue?) {
        // Enforce the forwarding allowlist at the single fan-out point so an
        // arbitrary or future vendor notification can never reach host streams.
        guard Self.forwardedNotificationMethods.contains(method) else { return }
        for continuation in notificationContinuations.values {
            continuation.yield(.notification(method: method, params: params))
        }
    }

    private func removeNotificationContinuation(_ id: UUID) {
        notificationContinuations[id] = nil
    }

    private nonisolated static func mapped(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let error = error as? MCPTransportError { return error }
        if let error = error as? ArchonNetworkPolicyError { return error }
        if let error = error as? MCP.MCPError {
            switch error {
            case .methodNotFound(let message):
                return MCPTransportError.serverError(code: error.code, message: message ?? "Method not found")
            case .invalidParams(let message):
                return MCPTransportError.serverError(code: error.code, message: message ?? "Invalid params")
            case .serverError(let code, let message):
                return MCPTransportError.serverError(code: code, message: message)
            case .connectionClosed:
                return MCPTransportError.notConnected
            case .transportError(let underlying):
                return Self.mapped(underlying)
            default:
                return MCPTransportError.sdkFailure(error.localizedDescription)
            }
        }
        return MCPTransportError.sdkFailure(error.localizedDescription)
    }

    private static func archonTool(from tool: MCP.Tool) throws -> MCPTool {
        guard case .object(let schema) = tool.inputSchema else {
            throw MCPTransportError.invalidResponse
        }

        let risk: MCPRisk
        if tool.annotations.readOnlyHint == true {
            risk = .read
        } else if tool.annotations.destructiveHint == true {
            risk = .destructive
        } else if tool.annotations.openWorldHint == true {
            risk = .external
        } else {
            risk = .modify
        }

        return MCPTool(
            id: tool.name,
            name: tool.name,
            description: tool.description ?? "",
            inputSchema: schema.mapValues(Self.jsonValue(from:)),
            risk: risk,
            trust: .remoteUnverified,
            title: tool.title,
            outputSchema: tool.outputSchema.flatMap {
                guard case .object(let schema) = $0 else { return nil }
                return schema.mapValues(Self.jsonValue(from:))
            }
        )
    }

    private static func archonPrompt(from prompt: MCP.Prompt) -> MCPPrompt {
        MCPPrompt(
            id: prompt.name,
            name: prompt.name,
            title: prompt.title,
            description: prompt.description ?? "",
            arguments: prompt.arguments?.map {
                MCPPromptArgument(
                    name: $0.name,
                    title: $0.title,
                    description: $0.description,
                    required: $0.required
                )
            } ?? []
        )
    }

    private static func archonPromptMessage(from message: MCP.Prompt.Message) -> MCPPromptMessage {
        MCPPromptMessage(
            role: message.role.rawValue,
            content: jsonValue(from: message.content)
        )
    }

    private static func archonToolResult(
        from result: MCP.CallTool.Result
    ) -> MCPToolResult {
        MCPToolResult(
            content: result.content.map(Self.jsonValue(from:)),
            isError: result.isError ?? false,
            structuredContent: result.structuredContent.map(Self.jsonValue(from:))
        )
    }

    private static func mcpValue(from value: JSONValue) -> MCP.Value {
        switch value {
        case .string(let value): .string(value)
        case .number(let value): .double(value)
        case .bool(let value): .bool(value)
        case .array(let values): .array(values.map(Self.mcpValue(from:)))
        case .object(let values): .object(values.mapValues(Self.mcpValue(from:)))
        case .null: .null
        }
    }

    private static func jsonValue(from value: MCP.Value) -> JSONValue {
        switch value {
        case .null: .null
        case .bool(let value): .bool(value)
        case .int(let value): .number(Double(value))
        case .double(let value): .number(value)
        case .string(let value): .string(value)
        case .data(_, let data): .string(data.base64EncodedString())
        case .array(let values): .array(values.map(Self.jsonValue(from:)))
        case .object(let values): .object(values.mapValues(Self.jsonValue(from:)))
        }
    }

    private static func jsonValue(from token: MCP.ProgressToken) -> JSONValue {
        switch token {
        case .string(let value): .string(value)
        case .integer(let value): .number(Double(value))
        }
    }

    private static func jsonValue(from content: MCP.Tool.Content) -> JSONValue {
        switch content {
        case .text(let text, _, _):
            return .object(["type": .string("text"), "text": .string(text)])
        case .image(let data, let mimeType, _, _):
            return .object([
                "type": .string("image"),
                "data": .string(data),
                "mimeType": .string(mimeType)
            ])
        case .audio(let data, let mimeType, _, _):
            return .object([
                "type": .string("audio"),
                "data": .string(data),
                "mimeType": .string(mimeType)
            ])
        case .resource(let resource, _, _):
            return .object([
                "type": .string("resource"),
                "resource": jsonValue(from: resource)
            ])
        case .resourceLink(let uri, let name, let title, let description, let mimeType, _):
            var value: [String: JSONValue] = [
                "type": .string("resource_link"),
                "uri": .string(uri),
                "name": .string(name)
            ]
            if let title { value["title"] = .string(title) }
            if let description { value["description"] = .string(description) }
            if let mimeType { value["mimeType"] = .string(mimeType) }
            return .object(value)
        }
    }

    private static func jsonValue(from content: MCP.Prompt.Message.Content) -> JSONValue {
        switch content {
        case .text(let text):
            return .object(["type": .string("text"), "text": .string(text)])
        case .image(let data, let mimeType):
            return .object([
                "type": .string("image"),
                "data": .string(data),
                "mimeType": .string(mimeType)
            ])
        case .audio(let data, let mimeType):
            return .object([
                "type": .string("audio"),
                "data": .string(data),
                "mimeType": .string(mimeType)
            ])
        case .resource(let resource, _, _):
            return .object([
                "type": .string("resource"),
                "resource": jsonValue(from: resource)
            ])
        case .resourceLink(let uri, let name, let title, let description, let mimeType, _):
            var value: [String: JSONValue] = [
                "type": .string("resource_link"),
                "uri": .string(uri),
                "name": .string(name)
            ]
            if let title { value["title"] = .string(title) }
            if let description { value["description"] = .string(description) }
            if let mimeType { value["mimeType"] = .string(mimeType) }
            return .object(value)
        }
    }

    private static func jsonValue(from content: MCP.Resource.Content) -> JSONValue {
        var value: [String: JSONValue] = [
            "uri": .string(content.uri)
        ]
        if let mimeType = content.mimeType { value["mimeType"] = .string(mimeType) }
        if let text = content.text { value["text"] = .string(text) }
        if let blob = content.blob { value["blob"] = .string(blob) }
        return .object(value)
    }

    private static func samplingRequest(from params: MCP.CreateSamplingMessage.Parameters) -> MCPSamplingRequest {
        var modelHints: [String] = []
        if let preferences = params.modelPreferences, let hints = preferences.hints {
            modelHints = hints.compactMap(\.name)
        }
        return MCPSamplingRequest(
            messages: params.messages.map { message in
                MCPSamplingRequest.Message(
                    role: message.role == .assistant ? .assistant : .user,
                    content: message.content.asArray.map(Self.samplingContent(from:))
                )
            },
            systemPrompt: params.systemPrompt,
            maxTokens: params.maxTokens,
            temperature: params.temperature,
            stopSequences: params.stopSequences,
            modelHints: modelHints,
            includeContext: params.includeContext?.rawValue
        )
    }

    private static func samplingContent(from block: MCP.Sampling.Message.Content.ContentBlock) -> MCPSamplingContent {
        switch block {
        case .text(let text):
            .text(text)
        case .image(let data, let mimeType):
            .image(data: data, mimeType: mimeType)
        case .audio(let data, let mimeType):
            .audio(data: data, mimeType: mimeType)
        case .toolUse(let use):
            .toolUse(id: use.id, name: use.name, input: use.input.mapValues(Self.jsonValue(from:)))
        case .toolResult(let result):
            .toolResult(
                toolUseId: result.toolUseId,
                blocks: result.content.map(Self.samplingResultBlock(from:)),
                structured: result.structuredContent?.mapValues(Self.jsonValue(from:)),
                isError: result.isError ?? false
            )
        }
    }

    private static func samplingResultBlock(from block: MCP.Sampling.ToolResultContent.ContentBlock) -> MCPSamplingContent {
        switch block {
        case .text(let text):
            .text(text)
        case .image(let data, let mimeType):
            .image(data: data, mimeType: mimeType)
        case .audio(let data, let mimeType):
            .audio(data: data, mimeType: mimeType)
        case .resource(let resource, _, _):
            .embeddedResource(
                uri: resource.uri,
                mimeType: resource.mimeType,
                text: resource.text,
                blob: resource.blob
            )
        case .resourceLink(let uri, let name, _, _, let mimeType, _):
            .resourceLink(uri: uri, name: name, mimeType: mimeType)
        }
    }

    private static func elicitationRequest(from params: MCP.CreateElicitation.Parameters) -> MCPElicitationRequest {
        switch params {
        case .form(let form):
            MCPElicitationRequest(
                message: form.message,
                mode: form.mode?.rawValue,
                kind: .form(
                    properties: form.requestedSchema.properties.mapValues(Self.jsonValue(from:)),
                    required: form.requestedSchema.required ?? []
                )
            )
        case .url(let url):
            MCPElicitationRequest(
                message: url.message,
                mode: url.mode.rawValue,
                kind: .url(url: url.url, elicitationId: url.elicitationId)
            )
        }
    }
}
