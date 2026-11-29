import Foundation
import Testing

@testable import ArchonAgent

/// External I/O mock: the vendor HTTP endpoints. Requests are captured and
/// answered with canned Chat Completions / SSE / Gemini payloads; the provider
/// adapters under test run unmodified.
private final class VerificationCloudStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var requests: [URLRequest] = []

    /// Captured requests whose credentials carry `token` (keeps parallel tests isolated).
    static func requests(token: String) -> [URLRequest] {
        lock.withLock {
            requests.filter { ($0.allHTTPHeaderFields ?? [:]).values.contains { $0.contains(token) } }
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.withLock { Self.requests.append(request) }
        let isStream = request.value(forHTTPHeaderField: "Accept") == "text/event-stream"
        let isGemini = request.url?.host == "aiplatform.googleapis.com"
        let body: String
        if isGemini {
            body = #"{"candidates":[{"content":{"parts":[{"text":"vertex-ok"}]},"finishReason":"STOP"}]}"#
        } else if isStream {
            body = "data: {\"choices\":[{\"delta\":{\"content\":\"str\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"eam\"}}]}\n\ndata: [DONE]\n\n"
        } else {
            body = #"{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}],"usage":{"prompt_tokens":3,"completion_tokens":4,"total_tokens":7}}"#
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": isStream ? "text/event-stream" : "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func verificationSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [VerificationCloudStub.self]
    return URLSession(configuration: configuration)
}

private struct CloudCase {
    let provider: any LLMProvider
    let id: String
    let url: String
    let model: String
}

private func openAICompatibleCases(token: String) -> [CloudCase] {
    let session = verificationSession()
    return [
        CloudCase(provider: CerebrasProvider(apiKey: token, model: "m1", urlSession: session), id: "cerebras.m1", url: "https://api.cerebras.ai/v1/chat/completions", model: "m1"),
        CloudCase(provider: SambaNovaProvider(apiKey: token, model: "m2", urlSession: session), id: "sambanova.m2", url: "https://api.sambanova.ai/v1/chat/completions", model: "m2"),
        CloudCase(provider: GroqProvider(apiKey: token, model: "m3", urlSession: session), id: "groq.m3", url: "https://api.groq.com/openai/v1/chat/completions", model: "m3"),
        CloudCase(provider: AzureOpenAIProvider(apiKey: token, resource: "res", deployment: "dep", apiVersion: "v9", urlSession: session), id: "azure.dep", url: "https://res.openai.azure.com/openai/deployments/dep/chat/completions?api-version=v9", model: "dep"),
        CloudCase(provider: DeepInfraProvider(apiKey: token, model: DeepInfraProvider.baseDefaultModel, urlSession: session), id: "deepinfra.meta-llama/Meta-Llama-3.1-70B-Instruct", url: "https://api.deepinfra.com/v1/openai/chat/completions", model: "meta-llama/Meta-Llama-3.1-70B-Instruct"),
        CloudCase(provider: CrusoeProvider(apiKey: token, model: "m6", urlSession: session), id: "crusoe.m6", url: "https://api.intelligence.crusoecloud.com/v1/chat/completions", model: "m6"),
        CloudCase(provider: NebiusProvider(apiKey: token, model: "m7", urlSession: session), id: "nebius.m7", url: "https://api.studio.nebius.com/v1/chat/completions", model: "m7"),
        CloudCase(provider: BasetenProvider(apiKey: token, model: "m8", urlSession: session), id: "baseten.m8", url: "https://inference.baseten.co/v1/chat/completions", model: "m8"),
        CloudCase(provider: ParasailProvider(apiKey: token, model: "m9", urlSession: session), id: "parasail.m9", url: "https://api.saas.parasail.io/v1/chat/completions", model: "m9"),
        CloudCase(provider: BedrockProvider(apiKey: token, model: "m10", region: "eu-west-1", urlSession: session), id: "bedrock.m10", url: "https://bedrock-runtime.eu-west-1.amazonaws.com/v1/chat/completions", model: "m10"),
        CloudCase(provider: TogetherProvider(apiKey: token, model: "m11", urlSession: session), id: "together.m11", url: "https://api.together.xyz/v1/chat/completions", model: "m11"),
        CloudCase(provider: ScalewayProvider(apiKey: token, model: "m12", urlSession: session), id: "scaleway.m12", url: "https://api.scaleway.ai/v1/chat/completions", model: "m12"),
        CloudCase(provider: NovitaProvider(apiKey: token, model: "m13", urlSession: session), id: "novita.m13", url: "https://api.novita.ai/v3/openai/chat/completions", model: "m13"),
        CloudCase(provider: CoreWeaveProvider(apiKey: token, model: "m14", endpoint: URL(string: "https://deploy.coreweave.example/v1/chat/completions")!, urlSession: session), id: "coreweave.m14", url: "https://deploy.coreweave.example/v1/chat/completions", model: "m14"),
        CloudCase(provider: CloudflareProvider(apiKey: token, accountID: "acct", model: "m15", urlSession: session), id: "cloudflare.m15", url: "https://api.cloudflare.com/client/v4/accounts/acct/ai/v1/chat/completions", model: "m15")
    ]
}

private func requestModel(_ request: URLRequest) -> String? {
    var data = request.httpBody
    if data == nil, let stream = request.httpBodyStream {
        stream.open(); defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var collected = Data()
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            collected.append(buffer, count: read)
        }
        data = collected
    }
    guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return json["model"] as? String
}

@Suite("Verification: cloud inference provider adapters")
struct VerificationCloudProvidersTests {

    @Test("Every OpenAI-compatible adapter generates through its vendor endpoint with the configured model")
    func generateRoutesToVendorEndpoint() async throws {
        let token = "tok-\(UUID().uuidString)"
        for testCase in openAICompatibleCases(token: token) {
            #expect(testCase.provider.id == testCase.id)
            #expect(testCase.provider.capabilities == .cloudStandard)
            #expect(testCase.provider.capabilities.isOnDevice == false)
            let response = try await testCase.provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
            #expect(response.text == "ok", "\(testCase.id)")
            #expect(response.finishReason == "stop")
            #expect(response.usage?.totalTokens == 7)
            let matching = VerificationCloudStub.requests(token: token).filter { $0.url?.absoluteString == testCase.url }
            #expect(matching.count == 1, "\(testCase.id) should hit \(testCase.url) exactly once")
            #expect(matching.first?.httpMethod == "POST")
            #expect(matching.first.flatMap(requestModel) == testCase.model, "\(testCase.id)")
        }
    }

    @Test("Every OpenAI-compatible adapter streams SSE deltas through its vendor endpoint and finishes")
    func streamRoutesToVendorEndpoint() async throws {
        let token = "tok-\(UUID().uuidString)"
        for testCase in openAICompatibleCases(token: token) {
            var text = ""
            var finished = 0
            for try await chunk in testCase.provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()) {
                text += chunk.deltaText ?? ""
                if chunk.isFinished { finished += 1 }
            }
            #expect(text == "stream", "\(testCase.id)")
            #expect(finished == 1, "\(testCase.id)")
            let matching = VerificationCloudStub.requests(token: token).filter {
                $0.url?.absoluteString == testCase.url && $0.value(forHTTPHeaderField: "Accept") == "text/event-stream"
            }
            #expect(matching.count == 1, "\(testCase.id)")
        }
    }

    @Test("GoogleVertexProvider generates and streams over the Express route with x-goog-api-key")
    func vertexGenerateAndStream() async throws {
        let token = "tok-\(UUID().uuidString)"
        let vertex = GoogleVertexProvider(apiKey: token, model: "gemini-test", urlSession: verificationSession())
        #expect(vertex.id == "vertex.gemini-test")
        #expect(vertex.capabilities.isOnDevice == false)
        #expect(vertex.capabilities.supportsToolCalling)

        let response = try await vertex.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
        #expect(response.text == "vertex-ok")
        #expect(response.finishReason == "STOP")

        var text = ""
        var sawFinish = false
        for try await chunk in vertex.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()) {
            text += chunk.deltaText ?? ""
            sawFinish = sawFinish || chunk.isFinished
        }
        #expect(text == "vertex-ok")
        #expect(sawFinish)

        let captured = VerificationCloudStub.requests(token: token)
        #expect(captured.count == 2)
        for request in captured {
            #expect(request.url?.absoluteString.hasPrefix("https://aiplatform.googleapis.com/v1/publishers/google/models/gemini-test") == true)
            #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == token)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        }
    }

    @Test("ZeroCloudMode blocks generate and stream on every cloud adapter before any request is sent")
    func zeroCloudBlocksAllAdapters() async {
        let token = "tok-\(UUID().uuidString)"
        var providers = openAICompatibleCases(token: token).map(\.provider)
        providers.append(GoogleVertexProvider(apiKey: token, urlSession: verificationSession()))
        let blocked = providers
        await ZeroCloudMode.withEnabled {
            for provider in blocked {
                do {
                    _ = try await provider.generate(prompt: [.user("hi")], tools: [], options: GenerationOptions())
                    Issue.record("\(provider.id) generate was not blocked")
                } catch let error as GraphError {
                    guard case .zeroCloudViolation = error else { Issue.record("\(provider.id): \(error)"); continue }
                } catch {
                    Issue.record("\(provider.id): unexpected \(error)")
                }
                do {
                    for try await _ in provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()) {
                        Issue.record("\(provider.id) stream yielded a chunk under ZeroCloudMode")
                    }
                    Issue.record("\(provider.id) stream was not blocked")
                } catch let error as GraphError {
                    guard case .zeroCloudViolation = error else { Issue.record("\(provider.id): \(error)"); continue }
                } catch {
                    Issue.record("\(provider.id): unexpected \(error)")
                }
            }
        }
        #expect(VerificationCloudStub.requests(token: token).isEmpty)
    }

    @Test("Cancelling a cloud stream consumer terminates the stream without hanging")
    func streamCancellation() async {
        let provider = GroqProvider(apiKey: "tok-\(UUID().uuidString)", urlSession: verificationSession())
        let task = Task { () -> Int in
            var count = 0
            for try await _ in provider.stream(prompt: [.user("hi")], tools: [], options: GenerationOptions()) { count += 1 }
            return count
        }
        task.cancel()
        let result = await task.result
        // A cancelled consumer either observes nothing or a truncated prefix; it must never exceed the full stream.
        if case .success(let count) = result { #expect(count <= 3) }
    }
}
