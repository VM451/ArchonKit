import Foundation
import Testing

@testable import ArchonAgent

/// Asserts one captured request per (endpoint, mode) pair for the token and returns the JSON body.
private func gcExpectRequest(token: String, url: String, streaming: Bool, sourceLocation: SourceLocation = #_sourceLocation) -> [String: Any]? {
    let matching = GCHTTPStub.requests(token: token).filter {
        $0.url?.absoluteString == url && ($0.value(forHTTPHeaderField: "Accept") == "text/event-stream") == streaming
    }
    #expect(matching.count == 1, "expected exactly one \(streaming ? "streaming" : "blocking") POST to \(url)", sourceLocation: sourceLocation)
    #expect(matching.first?.httpMethod == "POST", sourceLocation: sourceLocation)
    return matching.first.flatMap(GCHTTPStub.jsonBody)
}

/// Each vendor adapter is exercised through its own concrete type (not `any LLMProvider`),
/// so identity, capability, blocking and streaming members are all asserted per adapter.
@Suite("Gap closure: concrete cloud provider adapters")
struct GapClosureCloudProviderTests {

    @Test("CerebrasProvider reports its identity and routes generate and stream to its vendor endpoint")
    func cerebrasProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = CerebrasProvider(apiKey: token, model: "m1", urlSession: session)
        #expect(provider.id == "cerebras.m1")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.cerebras.ai/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m1")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.cerebras.ai/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m1")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("SambaNovaProvider reports its identity and routes generate and stream to its vendor endpoint")
    func sambaNovaProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = SambaNovaProvider(apiKey: token, model: "m2", urlSession: session)
        #expect(provider.id == "sambanova.m2")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.sambanova.ai/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m2")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.sambanova.ai/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m2")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("GroqProvider reports its identity and routes generate and stream to its vendor endpoint")
    func groqProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = GroqProvider(apiKey: token, model: "m3", urlSession: session)
        #expect(provider.id == "groq.m3")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.groq.com/openai/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m3")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.groq.com/openai/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m3")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("AzureOpenAIProvider reports its identity and routes generate and stream to its vendor endpoint")
    func azureOpenAIProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = AzureOpenAIProvider(apiKey: token, resource: "res", deployment: "dep", apiVersion: "v9", urlSession: session)
        #expect(provider.id == "azure.dep")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://res.openai.azure.com/openai/deployments/dep/chat/completions?api-version=v9", streaming: false)
        #expect(blocking?["model"] as? String == "dep")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://res.openai.azure.com/openai/deployments/dep/chat/completions?api-version=v9", streaming: true)
        #expect(streaming?["model"] as? String == "dep")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("DeepInfraProvider reports its identity and routes generate and stream to its vendor endpoint")
    func deepInfraProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = DeepInfraProvider(apiKey: token, model: DeepInfraProvider.baseDefaultModel, urlSession: session)
        #expect(provider.id == "deepinfra.meta-llama/Meta-Llama-3.1-70B-Instruct")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.deepinfra.com/v1/openai/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "meta-llama/Meta-Llama-3.1-70B-Instruct")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.deepinfra.com/v1/openai/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "meta-llama/Meta-Llama-3.1-70B-Instruct")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("CrusoeProvider reports its identity and routes generate and stream to its vendor endpoint")
    func crusoeProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = CrusoeProvider(apiKey: token, model: "m6", urlSession: session)
        #expect(provider.id == "crusoe.m6")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.intelligence.crusoecloud.com/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m6")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.intelligence.crusoecloud.com/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m6")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("NebiusProvider reports its identity and routes generate and stream to its vendor endpoint")
    func nebiusProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = NebiusProvider(apiKey: token, model: "m7", urlSession: session)
        #expect(provider.id == "nebius.m7")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.studio.nebius.com/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m7")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.studio.nebius.com/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m7")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("BasetenProvider reports its identity and routes generate and stream to its vendor endpoint")
    func basetenProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = BasetenProvider(apiKey: token, model: "m8", urlSession: session)
        #expect(provider.id == "baseten.m8")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://inference.baseten.co/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m8")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://inference.baseten.co/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m8")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("ParasailProvider reports its identity and routes generate and stream to its vendor endpoint")
    func parasailProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = ParasailProvider(apiKey: token, model: "m9", urlSession: session)
        #expect(provider.id == "parasail.m9")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.saas.parasail.io/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m9")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.saas.parasail.io/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m9")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("BedrockProvider reports its identity and routes generate and stream to its vendor endpoint")
    func bedrockProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = BedrockProvider(apiKey: token, model: "m10", region: "eu-west-1", urlSession: session)
        #expect(provider.id == "bedrock.m10")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://bedrock-runtime.eu-west-1.amazonaws.com/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m10")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://bedrock-runtime.eu-west-1.amazonaws.com/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m10")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("TogetherProvider reports its identity and routes generate and stream to its vendor endpoint")
    func togetherProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = TogetherProvider(apiKey: token, model: "m11", urlSession: session)
        #expect(provider.id == "together.m11")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.together.xyz/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m11")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.together.xyz/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m11")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("ScalewayProvider reports its identity and routes generate and stream to its vendor endpoint")
    func scalewayProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = ScalewayProvider(apiKey: token, model: "m12", urlSession: session)
        #expect(provider.id == "scaleway.m12")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.scaleway.ai/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m12")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.scaleway.ai/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m12")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("NovitaProvider reports its identity and routes generate and stream to its vendor endpoint")
    func novitaProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = NovitaProvider(apiKey: token, model: "m13", urlSession: session)
        #expect(provider.id == "novita.m13")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.novita.ai/v3/openai/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m13")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.novita.ai/v3/openai/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m13")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("CoreWeaveProvider reports its identity and routes generate and stream to its vendor endpoint")
    func coreWeaveProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = CoreWeaveProvider(apiKey: token, model: "m14", endpoint: URL(string: "https://deploy.coreweave.example/v1/chat/completions")!, urlSession: session)
        #expect(provider.id == "coreweave.m14")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://deploy.coreweave.example/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m14")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://deploy.coreweave.example/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m14")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("CloudflareProvider reports its identity and routes generate and stream to its vendor endpoint")
    func cloudflareProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = CloudflareProvider(apiKey: token, accountID: "acct", model: "m15", urlSession: session)
        #expect(provider.id == "cloudflare.m15")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.cloudflare.com/client/v4/accounts/acct/ai/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m15")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.cloudflare.com/client/v4/accounts/acct/ai/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m15")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("MistralProvider reports its identity and routes generate and stream to its vendor endpoint")
    func mistralProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = MistralProvider(apiKey: token, model: "m16", urlSession: session)
        #expect(provider.id == "mistral.m16")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.mistral.ai/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m16")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.mistral.ai/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m16")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("GrokProvider reports its identity and routes generate and stream to its vendor endpoint")
    func grokProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = GrokProvider(apiKey: token, model: "m17", urlSession: session)
        #expect(provider.id == "xai.m17")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://api.x.ai/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m17")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://api.x.ai/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m17")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("OpenRouterProvider reports its identity and routes generate and stream to its vendor endpoint")
    func openRouterProviderConcrete() async throws {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let provider = OpenRouterProvider(apiKey: token, model: "m18", urlSession: session)
        #expect(provider.id == "openrouter.m18")
        #expect(provider.capabilities == .cloudStandard)
        #expect(provider.capabilities.isOnDevice == false)

        let response = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response == ModelResponse(text: "ok", toolCalls: [], finishReason: "stop", usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)))
        let blocking = gcExpectRequest(token: token, url: "https://openrouter.ai/api/v1/chat/completions", streaming: false)
        #expect(blocking?["model"] as? String == "m18")

        let streamed = try await gcCollect(provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()))
        #expect(streamed.text == "stream")
        #expect(streamed.finishes == 1)
        let streaming = gcExpectRequest(token: token, url: "https://openrouter.ai/api/v1/chat/completions", streaming: true)
        #expect(streaming?["model"] as? String == "m18")
        #expect(streaming?["stream"] as? Bool == true)
    }

    @Test("DeepInfraProvider.baseDefaultModel is the documented Llama default and is what a default-constructed adapter requests")
    func deepInfraDefaultModel() async throws {
        #expect(DeepInfraProvider.baseDefaultModel == "meta-llama/Meta-Llama-3.1-70B-Instruct")
        let token = "tok-\(UUID().uuidString)"
        let provider = DeepInfraProvider(apiKey: token, urlSession: GCHTTPStub.session())
        _ = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        let body = GCHTTPStub.requests(token: token).first.flatMap(GCHTTPStub.jsonBody)
        #expect(body?["model"] as? String == DeepInfraProvider.baseDefaultModel)
    }

    @Test("ZeroCloudMode blocks the Mistral, Grok and OpenRouter wrappers before any request is sent")
    func wrappersBlockedByZeroCloud() async {
        let token = "tok-\(UUID().uuidString)"
        let session = GCHTTPStub.session()
        let mistral = MistralProvider(apiKey: token, urlSession: session)
        let grok = GrokProvider(apiKey: token, urlSession: session)
        let openRouter = OpenRouterProvider(apiKey: token, urlSession: session)
        await ZeroCloudMode.withEnabled {
            await #expect(throws: GraphError.zeroCloudViolation("Blocked network egress to external provider 'Mistral'. ZeroCloudMode is active.")) { _ = try await mistral.generate(prompt: [.user("x")], tools: [], options: GenerationOptions()) }
            await #expect(throws: GraphError.zeroCloudViolation("Blocked network egress to external provider 'xAI.Grok'. ZeroCloudMode is active.")) { _ = try await grok.generate(prompt: [.user("x")], tools: [], options: GenerationOptions()) }
            await #expect(throws: GraphError.zeroCloudViolation("Blocked network egress to external provider 'OpenRouter'. ZeroCloudMode is active.")) { _ = try await openRouter.generate(prompt: [.user("x")], tools: [], options: GenerationOptions()) }
            await #expect(throws: GraphError.zeroCloudViolation("Blocked network egress to external provider 'OpenAI'. ZeroCloudMode is active.")) { _ = try await gcCollect(mistral.stream(prompt: [.user("x")], tools: [], options: GenerationOptions())) }
            await #expect(throws: GraphError.zeroCloudViolation("Blocked network egress to external provider 'OpenAI'. ZeroCloudMode is active.")) { _ = try await gcCollect(grok.stream(prompt: [.user("x")], tools: [], options: GenerationOptions())) }
            await #expect(throws: GraphError.zeroCloudViolation("Blocked network egress to external provider 'OpenAI'. ZeroCloudMode is active.")) { _ = try await gcCollect(openRouter.stream(prompt: [.user("x")], tools: [], options: GenerationOptions())) }
        }
        #expect(GCHTTPStub.requests(token: token).isEmpty)
    }
}
