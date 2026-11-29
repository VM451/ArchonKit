import Testing
import Foundation
@testable import ArchonAgent

/// External I/O mock: the speech recognizer (microphone/Speech framework seam). Scripted final transcript.
private actor VRRecognizer: StreamingSpeechRecognizer {
    nonisolated let id = "vr.recognizer"
    nonisolated let supportsOnDevice = true
    private(set) var began = 0
    private(set) var ended = 0
    private(set) var appendedSamples = 0

    func begin() async throws -> AsyncThrowingStream<PartialTranscript, Error> {
        began += 1
        return AsyncThrowingStream { $0.finish() }
    }
    func append(samples: [Float], sampleRate: Int) async throws { appendedSamples += samples.count }
    func end() async throws -> PartialTranscript? {
        ended += 1
        return PartialTranscript(text: "hello", isFinal: true)
    }
}

/// External I/O mock: the LLM backend. Echoes the last user message.
private struct VREchoProvider: LLMProvider {
    let id = "vr.echo"
    let capabilities = ModelCapabilities.cloudStandard
    func generate(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) async throws -> ModelResponse {
        ModelResponse(text: "echo:" + (prompt.last?.content ?? ""), toolCalls: [], finishReason: "stop")
    }
    func stream(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) -> AsyncThrowingStream<ModelResponseChunk, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(ModelResponseChunk(deltaText: "echo:" + (prompt.last?.content ?? "")))
            continuation.yield(ModelResponseChunk(isFinished: true))
            continuation.finish()
        }
    }
}

// The ArchonAgent macros currently expand to nothing; these declarations prove they are
// accepted at their documented attachment sites without altering the annotated code.
@ArchonGraph
private struct VRMacroGraph {
    var label = "graph"

    @AgentNode(id: "double", description: "doubles")
    func double(_ value: Int) -> Int { value * 2 }

    @AgentNode
    func identity(_ value: Int) -> Int { value }

    #Tool(description: "freestanding tool declaration")
    #Tool
}

@Suite("Verification: realtime value types, sandbox tools, and macro declarations")
struct VerificationRealtimeSandboxMacroTests {

    @Test("RealtimeError descriptions and realtime enums expose stable identifiers")
    func realtimeErrorsAndEnums() throws {
        #expect(RealtimeError.sessionNotStarted.errorDescription == "Realtime session is not started.")
        #expect(RealtimeError.sessionAlreadyStarted.errorDescription == "Realtime session is already started.")
        #expect(RealtimeError.invalidPolicy(reason: "r").errorDescription == "Invalid realtime turn policy: r")
        #expect(RealtimeError.inputRejected(reason: "r").errorDescription == "Realtime input rejected: r")
        #expect(RealtimeError.speechUnavailable(reason: "r").errorDescription == "Speech capability unavailable: r")
        #expect(RealtimeError.generationFailed(reason: "r").errorDescription == "Realtime generation failed: r")
        #expect(RealtimeError.inputRejected(reason: "a") != .inputRejected(reason: "b"))

        #expect([RealtimeFrameSource.camera, .screen, .image].map(\.rawValue) == ["camera", "screen", "image"])
        #expect([RealtimeSessionState.idle, .listening, .thinking, .speaking].map(\.rawValue) == ["idle", "listening", "thinking", "speaking"])
        #expect([RealtimeInterruptionReason.userSpeech, .userText, .stopped].map(\.rawValue) == ["userSpeech", "userText", "stopped"])
        #expect(RealtimeEvent.partialTranscript("a") != .finalTranscript("a"))
        #expect(RealtimeEvent.responseChunk("a") == .responseChunk("a"))
        #expect(RealtimeEvent.frameDropped(reason: "x") != .frameDropped(reason: "y"))
        #expect(RealtimeEvent.interrupted(.stopped) != .interrupted(.userText))

        let transcript = PartialTranscript(text: "hi", isFinal: true)
        #expect(transcript.text == "hi" && transcript.isFinal)
        #expect(try JSONDecoder().decode(PartialTranscript.self, from: JSONEncoder().encode(transcript)) == transcript)
        #expect(RealtimeInput.text("a") == .text("a"))
        #expect(RealtimeInput.audio(samples: [0.1], sampleRate: 16_000) != .audio(samples: [0.1], sampleRate: 8_000))
    }

    @Test("RealtimeFrame validates size and MIME bounds and converts to a message attachment")
    func realtimeFrame() throws {
        let stamp = Date(timeIntervalSince1970: 11)
        let frame = RealtimeFrame(id: "f", source: .screen, mimeType: "image/png", imageData: Data([1, 2, 3]), capturedAt: stamp)
        #expect(frame.id == "f" && frame.source == .screen && frame.mimeType == "image/png")
        #expect(frame.imageData == Data([1, 2, 3]) && frame.capturedAt == stamp)
        #expect(try frame.validated() == frame)
        #expect(try JSONDecoder().decode(RealtimeFrame.self, from: JSONEncoder().encode(frame)) == frame)
        #expect(RealtimeInput.frame(frame) == .frame(frame))

        let attachment = frame.asAttachment()
        #expect(attachment.kind == "screen" && attachment.mimeType == "image/png" && attachment.data == Data([1, 2, 3]) && attachment.capturedAt == stamp)

        #expect(RealtimeFrame.maximumBytes == 8 * 1024 * 1024)
        _ = try RealtimeFrame(source: .camera, mimeType: "image/jpeg", imageData: Data(count: RealtimeFrame.maximumBytes)).validated()
        #expect(throws: RealtimeError.inputRejected(reason: "Frame exceeds the 8 MB bound.")) {
            _ = try RealtimeFrame(source: .camera, mimeType: "image/jpeg", imageData: Data(count: RealtimeFrame.maximumBytes + 1)).validated()
        }
        #expect(throws: RealtimeError.inputRejected(reason: "Frame carries no image bytes.")) {
            _ = try RealtimeFrame(source: .image, mimeType: "image/png", imageData: Data()).validated()
        }
        #expect(throws: RealtimeError.inputRejected(reason: "Frame must be image/jpeg or image/png.")) {
            _ = try RealtimeFrame(source: .image, mimeType: "image/gif", imageData: Data([1])).validated()
        }
    }

    @Test("RealtimeTurnPolicy accepts each boundary value and rejects the value just outside it")
    func turnPolicyBoundaries() throws {
        let defaults = RealtimeTurnPolicy()
        #expect(defaults.sampleRate == 16_000)
        #expect(defaults.vadEnergyThreshold == 0.08)
        #expect(defaults.minSpeechMs == 240)
        #expect(defaults.silenceHangoverMs == 700)
        #expect(defaults.maxUtteranceSeconds == 30)
        #expect(defaults.bargeInEnabled)
        #expect(defaults.speakResponsesAloud)
        #expect(defaults.maxBufferedFrames == 4)
        #expect(try defaults.validated() == defaults)
        #expect(try JSONDecoder().decode(RealtimeTurnPolicy.self, from: JSONEncoder().encode(defaults)) == defaults)

        func reason(_ mutate: (inout RealtimeTurnPolicy) -> Void) -> String? {
            var policy = RealtimeTurnPolicy()
            mutate(&policy)
            do { _ = try policy.validated(); return nil } catch RealtimeError.invalidPolicy(let reason) { return reason } catch { return "unexpected \(error)" }
        }
        for rate in [8_000, 16_000, 24_000, 48_000] { #expect(reason { $0.sampleRate = rate } == nil) }
        #expect(reason { $0.sampleRate = 44_100 } == "Unsupported sample rate.")
        #expect(reason { $0.vadEnergyThreshold = 0 } == "VAD threshold must be within 0...1 exclusive.")
        #expect(reason { $0.vadEnergyThreshold = 1 } == "VAD threshold must be within 0...1 exclusive.")
        #expect(reason { $0.vadEnergyThreshold = .nan } == "VAD threshold must be within 0...1 exclusive.")
        #expect(reason { $0.vadEnergyThreshold = 0.999 } == nil)
        #expect(reason { $0.minSpeechMs = 60 } == nil && reason { $0.minSpeechMs = 5_000 } == nil)
        #expect(reason { $0.minSpeechMs = 59 } == "minSpeechMs must be within 60...5000.")
        #expect(reason { $0.minSpeechMs = 5_001 } == "minSpeechMs must be within 60...5000.")
        #expect(reason { $0.silenceHangoverMs = 100 } == nil && reason { $0.silenceHangoverMs = 10_000 } == nil)
        #expect(reason { $0.silenceHangoverMs = 99 } == "silenceHangoverMs must be within 100...10000.")
        #expect(reason { $0.silenceHangoverMs = 10_001 } == "silenceHangoverMs must be within 100...10000.")
        #expect(reason { $0.maxUtteranceSeconds = 2 } == nil && reason { $0.maxUtteranceSeconds = 180 } == nil)
        #expect(reason { $0.maxUtteranceSeconds = 1 } == "maxUtteranceSeconds must be within 2...180.")
        #expect(reason { $0.maxUtteranceSeconds = 181 } == "maxUtteranceSeconds must be within 2...180.")
        #expect(reason { $0.maxBufferedFrames = 1 } == nil && reason { $0.maxBufferedFrames = 16 } == nil)
        #expect(reason { $0.maxBufferedFrames = 0 } == "maxBufferedFrames must be within 1...16.")
        #expect(reason { $0.maxBufferedFrames = 17 } == "maxBufferedFrames must be within 1...16.")
        #expect(reason { $0.bargeInEnabled = false; $0.speakResponsesAloud = false } == nil)
    }

    @Test("RealtimeSession lifecycle: rejects input before start, double start, invalid policy; restarts after stop")
    func sessionLifecycle() async throws {
        let recognizer = VRRecognizer()
        #expect(throws: RealtimeError.invalidPolicy(reason: "Unsupported sample rate.")) {
            _ = try RealtimeSession(provider: VREchoProvider(), recognizer: recognizer, policy: RealtimeTurnPolicy(sampleRate: 1))
        }
        let session = try RealtimeSession(provider: VREchoProvider(), recognizer: recognizer, policy: RealtimeTurnPolicy(speakResponsesAloud: false), systemPrompt: "be brief")

        await #expect(throws: RealtimeError.sessionNotStarted) { try await session.sendText("hi") }
        await #expect(throws: RealtimeError.sessionNotStarted) { try await session.ingestAudio(samples: [0], sampleRate: 16_000) }
        await #expect(throws: RealtimeError.sessionNotStarted) {
            try await session.ingestFrame(RealtimeFrame(source: .image, mimeType: "image/png", imageData: Data([1])))
        }
        #expect(await session.transcript().isEmpty)

        try await session.start()
        #expect(await recognizer.began == 1)
        await #expect(throws: RealtimeError.sessionAlreadyStarted) { try await session.start() }
        #expect(await session.transcript().map(\.content) == ["be brief"])

        try await session.sendText("  ping  ")
        var reply: String?
        var states: [RealtimeSessionState] = []
        for await event in session.events {
            if case .stateChanged(let state) = event { states.append(state) }
            if case .responseCompleted(let text, let interrupted) = event {
                #expect(interrupted == false)
                reply = text
                break
            }
        }
        #expect(reply == "echo:ping", "text input is trimmed before reaching the provider")
        #expect(states.first == .listening)
        #expect(states.contains(.thinking))
        let history = await session.transcript()
        #expect(history.map(\.role) == [.system, .user, .assistant])
        #expect(history.last?.content == "echo:ping")

        await session.stop()
        #expect(await recognizer.ended >= 1)
        await #expect(throws: RealtimeError.sessionNotStarted) { try await session.sendText("after stop") }
        try await session.start()
        #expect(await recognizer.began == 2)
        await session.stop()
    }

    // MARK: - Sandbox tools

    @Test("Sandbox tools fail closed without a configured backend and forward arguments to handlers")
    func sandboxTools() async throws {
        #expect(SandboxRenderTool().definition.name == "sandboxRender")
        #expect(SandboxPatchTool().definition.name == "sandboxPatch")
        #expect(SandboxInspectDOMTool().definition.name == "sandboxInspectDOM")
        #expect(SandboxInspectDOMTool().outputProvenance == .untrustedExternal)

        await #expect(throws: GraphError.toolExecutionFailed(toolName: "sandboxRender", errorDescription: "No live sandbox renderer has been configured.")) {
            _ = try await SandboxRenderTool().call(argumentsJSON: #"{"html":"<p/>"}"#)
        }
        await #expect(throws: GraphError.toolExecutionFailed(toolName: "sandboxRender", errorDescription: "Missing or invalid 'html' parameter.")) {
            _ = try await SandboxRenderTool { _, _ in "never" }.call(argumentsJSON: "{}")
        }
        #expect(try await SandboxRenderTool { html, workspace in "\(html)|\(workspace ?? "nil")" }.call(argumentsJSON: #"{"html":"<p/>","workspaceName":"ws"}"#) == "<p/>|ws")
        #expect(try await SandboxRenderTool { html, workspace in "\(html)|\(workspace ?? "nil")" }.call(argumentsJSON: #"{"html":"<p/>"}"#) == "<p/>|nil")
        await #expect(throws: GraphError.self) { _ = try await SandboxPatchTool().call(argumentsJSON: #"{"jsDelta":"x()"}"#) }

        await #expect(throws: GraphError.toolExecutionFailed(toolName: "sandboxInspectDOM", errorDescription: "No live sandbox DOM inspector has been configured.")) {
            _ = try await SandboxInspectDOMTool().call(argumentsJSON: "{}")
        }
        let mock = SandboxInspectDOMTool(mockDOM: "<html>0123456789</html>")
        #expect(try await mock.call(argumentsJSON: #"{"format":"JSON","maxTokens":3}"#) == "<html>0123456789</html>")
        #expect(try await mock.call(argumentsJSON: #"{"maxTokens":6}"#) == "<html>")
        #expect(try await mock.call(argumentsJSON: #"{"maxTokens":0}"#) == "")
        #expect(try await mock.call(argumentsJSON: #"{"maxTokens":64000}"#) == "<html>0123456789</html>")
        #expect(try await mock.call(argumentsJSON: #"{"maxTokens":64001}"#) == "Error: maxTokens must be between 0 and 64000.")
        #expect(try await mock.call(argumentsJSON: #"{"maxTokens":-1}"#) == "Error: maxTokens must be between 0 and 64000.")
        let seen = try await SandboxInspectDOMTool { format, maxTokens in "\(format):\(maxTokens)" }.call(argumentsJSON: "garbage")
        #expect(seen == "markdown:4096", "unparseable arguments fall back to defaults")
    }

    // MARK: - Macros

    @Test("@ArchonGraph, @AgentNode, and #Tool are accepted and leave annotated declarations unchanged")
    func macrosAreInertAnnotations() {
        let graph = VRMacroGraph()
        #expect(graph.double(21) == 42)
        #expect(graph.identity(7) == 7)
        // No members are synthesized: the only stored property is the hand-written one.
        #expect(Mirror(reflecting: graph).children.compactMap(\.label) == ["label"])
        #expect(MemoryLayout<VRMacroGraph>.size == MemoryLayout<String>.size)
    }
}
