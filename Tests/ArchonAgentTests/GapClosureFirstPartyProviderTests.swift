import Foundation
import Testing

@testable import ArchonAgent

private let gcWeatherTool = ToolDefinition(
    name: "weather",
    description: "Looks up weather",
    parametersJSONSchema: [
        "type": AnySendable("object"),
        "properties": AnySendable(["city": AnySendable(["type": AnySendable("string")])]),
        "required": AnySendable([AnySendable("city")])
    ]
)

@Suite("Gap closure: OpenAI, Anthropic, Gemini, Ollama and LM Studio adapters")
struct GapClosureFirstPartyProviderTests {

    // MARK: OpenAI

    @Test("OpenAIProvider exposes endpoint and model, and generates and streams against that endpoint")
    func openAIConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let defaults = OpenAIProvider(apiKey: token, urlSession: GCHTTPStub.session())
        #expect(defaults.endpoint.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(defaults.model == "gpt-4o")
        #expect(defaults.id == "openai.gpt-4o")

        let host = gcHost("openai")
        let endpoint = URL(string: "https://\(host)/v1/chat/completions")!
        let provider = OpenAIProvider(apiKey: token, model: "gpt-test", endpoint: endpoint, urlSession: GCHTTPStub.session())
        #expect(provider.endpoint == endpoint)
        #expect(provider.model == "gpt-test")

        GCHTTPStub.register(host: host, body: #"{"choices":[{"message":{"content":"hello","tool_calls":[{"id":"c1","type":"function","function":{"name":"weather","arguments":"{\"city\":\"Oslo\"}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":1,"completion_tokens":2,"total_tokens":3}}"#)
        let response = try await provider.generate(prompt: [.system("be brief"), .user("hi")], tools: [gcWeatherTool], options: GenerationOptions(temperature: 0.25, topP: 0.5, maxTokens: 64))
        #expect(response.text == "hello")
        #expect(response.toolCalls == [ToolCall(id: "c1", name: "weather", arguments: #"{"city":"Oslo"}"#)])
        #expect(response.finishReason == "tool_calls")
        #expect(response.usage == TokenUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3))

        let sent = try #require(GCHTTPStub.requests(host: host).first)
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        let body = try #require(GCHTTPStub.jsonBody(sent))
        #expect(body["model"] as? String == "gpt-test")
        #expect((body["messages"] as? [[String: Any]])?.count == 2)
        #expect((body["tools"] as? [[String: Any]])?.count == 1)

        GCHTTPStub.register(host: host, body: "data: {\"choices\":[{\"delta\":{\"content\":\"a\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"b\"}}]}\n\ndata: [DONE]\n\n")
        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "ab")
        #expect(streamed.finishes == 1)
    }

    @Test("OpenAIProvider surfaces the HTTP status of a failed request from generate and stream")
    func openAIHTTPFailure() async {
        let host = gcHost("openai-fail")
        GCHTTPStub.register(host: host, status: 503, body: #"{"error":"overloaded"}"#)
        let provider = OpenAIProvider(apiKey: "k", endpoint: URL(string: "https://\(host)/v1/chat/completions")!, urlSession: GCHTTPStub.session())
        let expected = GraphError.toolExecutionFailed(toolName: "OpenAI", errorDescription: "The provider returned HTTP status 503.")
        await #expect(throws: expected) {
            _ = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }
        await #expect(throws: expected) {
            _ = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        }
    }

    // MARK: Anthropic

    @Test("AnthropicProvider sends the Messages API shape and parses text, tool_use and usage")
    func anthropicConcrete() async throws {
        let host = gcHost("anthropic")
        let endpoint = URL(string: "https://\(host)/v1/messages")!
        let token = "key-\(UUID().uuidString)"
        let defaults = AnthropicProvider(apiKey: token)
        #expect(defaults.endpoint.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(defaults.model == "claude-3-5-sonnet-20241022")

        let provider = AnthropicProvider(apiKey: token, model: "claude-test", endpoint: endpoint, urlSession: GCHTTPStub.session())
        #expect(provider.endpoint == endpoint)
        #expect(provider.model == "claude-test")
        #expect(provider.id == "anthropic.claude-test")
        #expect(provider.capabilities.supportsStreaming == false)

        GCHTTPStub.register(host: host, body: #"{"content":[{"type":"text","text":"Hel"},{"type":"text","text":"lo"},{"type":"tool_use","id":"tu1","name":"weather","input":{"city":"Oslo"}}],"stop_reason":"tool_use","usage":{"input_tokens":11,"output_tokens":5}}"#)
        let response = try await provider.generate(prompt: [.system("sys"), .user("u"), .assistant("a")], tools: [gcWeatherTool], options: GenerationOptions(temperature: 0.5, maxTokens: 77))
        #expect(response.text == "Hello")
        #expect(response.toolCalls == [ToolCall(id: "tu1", name: "weather", arguments: #"{"city":"Oslo"}"#)])
        #expect(response.finishReason == "tool_use")
        #expect(response.usage == TokenUsage(promptTokens: 11, completionTokens: 5, totalTokens: 16))

        let sent = try #require(GCHTTPStub.requests(host: host).first)
        #expect(sent.value(forHTTPHeaderField: "x-api-key") == token)
        #expect(sent.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let body = try #require(GCHTTPStub.jsonBody(sent))
        #expect(body["model"] as? String == "claude-test")
        #expect(body["system"] as? String == "sys")
        #expect(body["max_tokens"] as? Int == 77)
        #expect(body["temperature"] as? Double == 0.5)
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages == [["role": "user", "content": "u"], ["role": "assistant", "content": "a"]])
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.first?["name"] as? String == "weather")
        #expect(tools.first?["input_schema"] != nil)

        // stream() replays the blocking response as text, tool-call and finish chunks.
        let streamed = try await gcCollect(provider.stream(prompt: [.user("u")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "Hello")
        #expect(streamed.finishes == 1)
        #expect(streamed.toolChunks == [ToolCallChunk(index: 0, id: "tu1", name: "weather", argumentsDelta: #"{"city":"Oslo"}"#)])
        // The default GenerationOptions request 4096 tokens at temperature 0.7.
        let second = try #require(GCHTTPStub.requests(host: host).last.flatMap(GCHTTPStub.jsonBody))
        #expect(second["max_tokens"] as? Int == 4096)
        #expect(second["temperature"] as? Double == 0.7)
        #expect(second["tools"] == nil)

        // Regression: tool schemas are `AnySendable` trees and must be unwrapped before JSON
        // serialization; the schema reaches the wire as plain JSON.
        let inputSchema = try #require(tools.first?["input_schema"] as? [String: Any])
        #expect(inputSchema["type"] as? String == "object")
        #expect(inputSchema["required"] as? [String] == ["city"])
        #expect(((inputSchema["properties"] as? [String: Any])?["city"] as? [String: Any])?["type"] as? String == "string")
    }

    @Test("AnthropicProvider reports the real HTTP status code and rejects malformed bodies (regression: status was not interpolated)")
    func anthropicFailures() async {
        let failing = gcHost("anthropic-fail")
        GCHTTPStub.register(host: failing, status: 429, body: #"{"error":"rate"}"#)
        let provider = AnthropicProvider(apiKey: "k", endpoint: URL(string: "https://\(failing)/v1/messages")!, urlSession: GCHTTPStub.session())
        let statusError = GraphError.toolExecutionFailed(toolName: "Anthropic", errorDescription: "The provider returned HTTP status 429.")
        await #expect(throws: statusError) {
            _ = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }
        await #expect(throws: statusError) {
            _ = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        }

        let malformed = gcHost("anthropic-bad")
        GCHTTPStub.register(host: malformed, body: #"{"unexpected":true}"#)
        let bad = AnthropicProvider(apiKey: "k", endpoint: URL(string: "https://\(malformed)/v1/messages")!, urlSession: GCHTTPStub.session())
        await #expect(throws: GraphError.stateDeserializationFailed("Invalid Anthropic response format.")) {
            _ = try await bad.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }

        await ZeroCloudMode.withEnabled {
            let blocked = GraphError.zeroCloudViolation("Blocked network egress to external provider 'Anthropic'. ZeroCloudMode is active.")
            await #expect(throws: blocked) {
                _ = try await bad.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
            }
            await #expect(throws: blocked) {
                _ = try await gcCollect(bad.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
            }
        }
    }

    // MARK: Gemini

    @Test("GoogleGeminiProvider targets baseURL/model:generateContent and parses text and functionCall parts")
    func geminiConcrete() async throws {
        let token = "key-\(UUID().uuidString)"
        let defaults = GoogleGeminiProvider(apiKey: token)
        #expect(defaults.model == "gemini-1.5-pro")
        #expect(defaults.baseURL == "https://generativelanguage.googleapis.com/v1beta/models")

        let host = gcHost("gemini")
        let provider = GoogleGeminiProvider(apiKey: token, model: "gemini-test", urlSession: GCHTTPStub.session(), baseURL: "https://\(host)/v1beta/models")
        #expect(provider.model == "gemini-test")
        #expect(provider.baseURL == "https://\(host)/v1beta/models")
        #expect(provider.id == "google.gemini-test")
        #expect(provider.capabilities.supportsStreaming == false)

        GCHTTPStub.register(host: host, body: #"{"candidates":[{"content":{"parts":[{"text":"sun"},{"text":"ny"},{"functionCall":{"name":"weather","args":{"city":"Oslo"}}}]},"finishReason":"STOP"}]}"#)
        let response = try await provider.generate(prompt: [.user("u"), .assistant("a")], tools: [gcWeatherTool], options: GenerationOptions())
        #expect(response.text == "sunny")
        #expect(response.finishReason == "STOP")
        #expect(response.toolCalls.count == 1)
        #expect(response.toolCalls.first?.name == "weather")
        #expect(response.toolCalls.first?.arguments == #"{"city":"Oslo"}"#)

        let sent = try #require(GCHTTPStub.requests(host: host).first)
        #expect(sent.url?.absoluteString == "https://\(host)/v1beta/models/gemini-test:generateContent")
        #expect(sent.value(forHTTPHeaderField: "x-goog-api-key") == token)
        let body = try #require(GCHTTPStub.jsonBody(sent))
        let contents = try #require(body["contents"] as? [[String: Any]])
        #expect(contents.map { $0["role"] as? String } == ["user", "model"])
        let declarations = ((body["tools"] as? [[String: Any]])?.first?["function_declarations"] as? [[String: Any]]) ?? []
        #expect(declarations.first?["name"] as? String == "weather")
        // Regression: the `AnySendable` schema is unwrapped to plain JSON instead of trapping serialization.
        #expect((declarations.first?["parameters"] as? [String: Any])?["required"] as? [String] == ["city"])

        let streamed = try await gcCollect(provider.stream(prompt: [.user("u")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "sunny")
        #expect(streamed.finishes == 1)
        #expect(streamed.toolChunks.map(\.name) == ["weather"])
        #expect(streamed.toolChunks.map(\.index) == [0])
    }

    @Test("GoogleGeminiProvider reports the real HTTP status code and rejects malformed bodies (regression: status was not interpolated)")
    func geminiFailures() async {
        let failing = gcHost("gemini-fail")
        GCHTTPStub.register(host: failing, status: 500, body: "{}")
        let provider = GoogleGeminiProvider(apiKey: "k", urlSession: GCHTTPStub.session(), baseURL: "https://\(failing)/models")
        let statusError = GraphError.toolExecutionFailed(toolName: "GoogleGemini", errorDescription: "The provider returned HTTP status 500.")
        await #expect(throws: statusError) {
            _ = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }
        await #expect(throws: statusError) {
            _ = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        }

        let malformed = gcHost("gemini-bad")
        GCHTTPStub.register(host: malformed, body: #"{"candidates":[]}"#)
        let bad = GoogleGeminiProvider(apiKey: "k", urlSession: GCHTTPStub.session(), baseURL: "https://\(malformed)/models")
        await #expect(throws: GraphError.stateDeserializationFailed("Invalid Gemini response format.")) {
            _ = try await bad.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }

        await ZeroCloudMode.withEnabled {
            let blocked = GraphError.zeroCloudViolation("Blocked network egress to external provider 'GoogleGemini'. ZeroCloudMode is active.")
            await #expect(throws: blocked) {
                _ = try await bad.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
            }
            await #expect(throws: blocked) {
                _ = try await gcCollect(bad.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
            }
        }
    }

    // MARK: Ollama

    @Test("OllamaProvider posts a non-streaming chat request and parses content and tool calls")
    func ollamaConcrete() async throws {
        let defaults = OllamaProvider()
        #expect(defaults.endpoint.absoluteString == "http://localhost:11434/api/chat")
        #expect(defaults.model == "llama3.3")
        #expect(defaults.id == "ollama.llama3.3")
        #expect(defaults.capabilities == ModelCapabilities.appleFoundation.withStreaming(false))

        let host = gcHost("ollama")
        let endpoint = URL(string: "http://\(host)/api/chat")!
        let provider = OllamaProvider(model: "qwen-test", endpoint: endpoint, capabilities: .mlxLocal, urlSession: GCHTTPStub.session())
        #expect(provider.endpoint == endpoint)
        #expect(provider.model == "qwen-test")
        #expect(provider.capabilities == ModelCapabilities.mlxLocal.withStreaming(false))
        #expect(provider.capabilities.supportsStreaming == false)

        GCHTTPStub.register(host: host, body: #"{"message":{"content":"local","tool_calls":[{"function":{"name":"weather","arguments":{"city":"Oslo"}}},{"function":{"arguments":{}}}]}}"#)
        let response = try await provider.generate(prompt: [.system("s"), .user("u")], tools: [gcWeatherTool], options: GenerationOptions())
        #expect(response.text == "local")
        // The nameless tool call is dropped; the valid one keeps its JSON arguments.
        #expect(response.toolCalls.count == 1)
        #expect(response.toolCalls.first?.name == "weather")
        #expect(response.toolCalls.first?.arguments == #"{"city":"Oslo"}"#)

        let sent = try #require(GCHTTPStub.requests(host: host).first)
        #expect(sent.httpMethod == "POST")
        let body = try #require(GCHTTPStub.jsonBody(sent))
        #expect(body["model"] as? String == "qwen-test")
        #expect(body["stream"] as? Bool == false)
        #expect(body["messages"] as? [[String: String]] == [["role": "system", "content": "s"], ["role": "user", "content": "u"]])
        let ollamaTool = try #require((body["tools"] as? [[String: Any]])?.first)
        #expect(ollamaTool["type"] as? String == "function")
        // Regression: the `AnySendable` schema is unwrapped to plain JSON instead of trapping serialization.
        let ollamaParameters = (ollamaTool["function"] as? [String: Any])?["parameters"] as? [String: Any]
        #expect(ollamaParameters?["required"] as? [String] == ["city"])

        let streamed = try await gcCollect(provider.stream(prompt: [.user("u")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "local")
        #expect(streamed.finishes == 1)
    }

    @Test("OllamaProvider reports the real HTTP status code, rejects malformed bodies, and is loopback-only under ZeroCloudMode (regression: status was not interpolated)")
    func ollamaFailures() async {
        let failing = gcHost("ollama-fail")
        GCHTTPStub.register(host: failing, status: 404, body: #"{"error":"model not found"}"#)
        let provider = OllamaProvider(endpoint: URL(string: "http://\(failing)/api/chat")!, urlSession: GCHTTPStub.session())
        let statusError = GraphError.toolExecutionFailed(toolName: "Ollama", errorDescription: "The provider returned HTTP status 404.")
        await #expect(throws: statusError) {
            _ = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }
        await #expect(throws: statusError) {
            _ = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        }

        let malformed = gcHost("ollama-bad")
        GCHTTPStub.register(host: malformed, body: #"{"done":true}"#)
        let badEndpoint = URL(string: "http://\(malformed)/api/chat")!
        let bad = OllamaProvider(endpoint: badEndpoint, urlSession: GCHTTPStub.session())
        await #expect(throws: GraphError.stateDeserializationFailed("Invalid Ollama response.")) {
            _ = try await bad.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        }

        await ZeroCloudMode.withEnabled {
            let blocked = GraphError.zeroCloudViolation("Blocked Ollama endpoint '\(badEndpoint.absoluteString)'. ZeroCloudMode only permits loopback model servers.")
            await #expect(throws: blocked) {
                _ = try await bad.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
            }
            await #expect(throws: blocked) {
                _ = try await gcCollect(bad.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
            }
        }
        #expect(GCHTTPStub.requests(host: malformed).count == 1)
    }

    // MARK: LM Studio

    @Test("LMStudioProvider derives its chat endpoint from the base URL and streams through it")
    func lmStudioConcrete() async throws {
        #expect(LMStudioProvider.defaultBaseURL.absoluteString == "http://localhost:1234/v1")
        let defaults = LMStudioProvider()
        #expect(defaults.model == "local-model")
        #expect(defaults.endpoint == LMStudioProvider.defaultBaseURL.appendingPathComponent("chat/completions"))

        let host = gcHost("lmstudio")
        let provider = LMStudioProvider(model: "gemma-local", baseURL: URL(string: "http://\(host)/v1")!, urlSession: GCHTTPStub.session())
        #expect(provider.model == "gemma-local")
        #expect(provider.id == "lmstudio.gemma-local")
        #expect(provider.endpoint.absoluteString == "http://\(host)/v1/chat/completions")

        GCHTTPStub.register(host: host, body: "data: {\"choices\":[{\"delta\":{\"content\":\"lo\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"cal\"}}]}\n\ndata: [DONE]\n\n")
        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "local")
        #expect(streamed.finishes == 1)
        let sent = try #require(GCHTTPStub.requests(host: host).first)
        #expect(sent.url?.absoluteString == "http://\(host)/v1/chat/completions")
        #expect(GCHTTPStub.jsonBody(sent)?["model"] as? String == "gemma-local")
        #expect(GCHTTPStub.jsonBody(sent)?["stream"] as? Bool == true)
    }
}
