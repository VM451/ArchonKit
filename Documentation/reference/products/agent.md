# ArchonAgent

`ArchonAgent` executes typed, stateful graphs and coordinates model providers,
tools, memory, context, search, sandbox, and host actions through explicit
boundaries.

## Core pieces

- `AgentState` is the Codable/Sendable state carried through a graph.
- `GraphBuilder` validates and compiles nodes and static, conditional, or branch
  edges; invalid graphs fail at compile time with `GraphError.invalidGraph`.
- `Graph` streams lifecycle events or returns a final state. Nodes can call
  `context.emit(ModelResponseChunk(...))` to forward incremental model output
  as `GraphEvent.modelResponseChunk`; `resumeStream` preserves the same event
  contract after an approval or recovery boundary.
- `StateCheckpointer` persists thread history, supports latest-state recovery,
  deletion, and forks.
- `GraphInterrupt` supports approval or pause points.
- Tool registries, model policies, tracing, token accounting, and evaluation
  harnesses remain independently configurable.
- `ToolEffectLedger` atomically reserves call IDs, records successful
  idempotent tool receipts, and replays completed effects instead of executing
  them twice.

`AgentViewModel` is `@MainActor`-isolated for SwiftUI safety. Its `start` and
`resume` methods return awaitable `Task<Void, Never>` handles, so a host can
bind deterministic lifecycle tests or cancellation to actual execution rather
than timing sleeps. Completed streamed text is committed as an assistant
`ChatMessage`.

The graph does not download models. `ModelPolicy` and the routing layer select
an explicitly permitted provider; `localOnly` never silently chooses a cloud
provider and can explicitly prefer Apple's Foundation Models runtime when the
device reports it available. `ArchonAgent` includes the MLX/Hugging Face
dependencies needed by `MLXLocalProvider` so the bundled local path is ready
without another provider package. Use the consuming app for credentials,
side-effect approval, and host-specific non-MLX model adapters.

Custom `ToolEffectLedger` conformances must implement the reserve/record/release
protocol. `record` is valid only after a successful reservation; release a
reservation when execution is skipped or fails before producing a receipt.

## Cloud API providers

`ArchonAI` resolves API-key providers through one factory (`ArchonAIModel`
cases plus `ArchonAI.*` shortcuts). Most vendors are thin adapters over the
shared OpenAI-compatible transport (`OpenAIProvider` request/response/SSE
handling), so behavior is uniform and only the endpoint, auth style, and
default model differ:

| Provider | Case | Endpoint / auth notes |
| --- | --- | --- |
| OpenAI | `.openAI` | `api.openai.com/v1`, Bearer |
| Anthropic | `.claude` | Native Messages API, `x-api-key` |
| Google Gemini (AI Studio) | `.gemini` | `generativelanguage.googleapis.com`, `x-goog-api-key` |
| Google Vertex AI (Express) | `.vertex` | Global publishers collection, `x-goog-api-key`; no project/service-account auth |
| Azure OpenAI | `.azure` | Deployment-scoped resource URL + `api-version`, `api-key` header; no Entra ID |
| Amazon Bedrock | `.bedrock` | Regional `bedrock-runtime.{region}.amazonaws.com/v1`, Bedrock API key; no SigV4/Converse |
| Together AI | `.together` | `api.together.xyz/v1`, Bearer |
| Groq | `.groq` | `api.groq.com/openai/v1`, Bearer (inference cloud, not xAI Grok) |
| Cerebras | `.cerebras` | `api.cerebras.ai/v1`, Bearer |
| SambaNova | `.sambaNova` | `api.sambanova.ai/v1`, Bearer |
| DeepInfra Turbo / Base | `.deepInfraTurbo` / `.deepInfra` | Shared `api.deepinfra.com/v1/openai`; tiers differ by model ID |
| Nebius AI Studio | `.nebius` | `api.studio.nebius.com/v1`, Bearer |
| Baseten Model APIs | `.baseten` | Shared `inference.baseten.co/v1`; per-deployment Truss URLs need a custom endpoint |
| Crusoe | `.crusoe` | `api.intelligence.crusoecloud.com/v1`, Bearer |
| Parasail | `.parasail` | `api.saas.parasail.io/v1`, Bearer |
| Scaleway | `.scaleway` | `api.scaleway.ai/v1`, Bearer secret key |
| Novita | `.novita` | `api.novita.ai/v3/openai`, Bearer |
| CoreWeave | `.coreWeave` | Host-supplied deployment URL (no shared default) |
| Cloudflare Workers AI | `.cloudflare` | Account-scoped `.../accounts/{id}/ai/v1`, Bearer API token |
| Mistral / OpenRouter / xAI | `.mistral` / `.openrouter` / custom | Pre-existing OpenAI-compatible adapters |

Keys are host-supplied and never stored; every cloud call honors
`ZeroCloudMode`. Default models are reasonable at authoring time and the host
overrides any of them via `model`. Live inference against vendor endpoints
stays a consuming-app gate — package tests prove endpoints, auth headers,
and factory wiring with stubbed transport only.

## Local model servers

Ollama and LM Studio are explicit localhost integrations over ArchonKit-owned
provider types — not in-process runtimes, catalog entries, or adaptive
routing candidates (see D-005):

| Server | Case | Endpoint / auth notes |
| --- | --- | --- |
| Ollama | `.ollama` | `localhost:11434` + `/api/chat`, native Ollama API, no key |
| LM Studio | `.lmStudio` | `localhost:1234/v1/chat/completions`, OpenAI-compatible, no key unless the server sets one |

`ArchonAI.lmStudio(model:)` targets the server's default root with the model
loaded in LM Studio; a custom `baseURL` covers changed ports or LAN hosts.
`LMStudioProvider` shares the `OpenAIProvider` transport with
`localServerName` set, so `ZeroCloudMode` keeps permitting loopback endpoints
while failing closed on anything else before a request is built. Server
lifecycle, weights, keys, sandbox entitlements, and ATS allowances stay
host-owned. The macOS setup path is covered in [Serve a macOS app from a
local LM Studio server](../../how-to/lm-studio-local-server.md); live local
inference stays a consuming-app gate.

## Adaptive local model selection

`AdaptiveModelCatalog` is the family-neutral input to
`OnDeviceProvider.adaptive(...)`. For user-facing model selection, populate it
from the MLX-only catalog boundary. It accepts validated MLX Hugging Face
sources and imported MLX directories; lower-level Core AI candidates remain
explicit host integrations. A candidate carries its runtime contract,
peak-memory estimate, context, device/platform constraints, optional measured
quality/speed/prompt-speed/energy/thermal metadata, download size, and license.

The selector applies hard platform, runtime, context, minimum-RAM, Core AI,
and generic peak-memory gates before ranking eligible candidates. Missing
benchmark metadata is not invented. Automatic runtime selection keeps MLX
dynamic weights separate from Core AI exports; Core AI requires an explicit
preference or a compatible Core AI-only catalog.

The bundled catalog is a small Gemma compatibility seed and retains the
existing Gemma convenience API; it is not a complete model-family allow-list.
Applications should refresh descriptors from
`ArchonModels` catalog providers (or use `AdaptiveModelCatalog.load(from:)`)
and pass a new `AdaptiveModelCatalog` to `OnDeviceProvider` or
`ArchonAI.adaptive(...)` when new model releases are approved. Raw GGUF,
SafeTensors, and Transformers weights remain
conversion-required and are not made runnable by catalog metadata alone.

For a dynamic Hugging Face catalog used for user-facing browsing, wrap it in
`OfficialModelCatalog` and request `runtime: .mlx`, `format: .mlx`, and a task
such as `textGeneration` before constructing the adaptive catalog. This asks
the Hub for MLX-tagged first-party packages instead of relying on its popular
raw checkpoint list.
`AdaptiveModelCatalog.load(from:)` applies this MLX boundary automatically for
AI-agent catalog loading, but explicit `OfficialModelCatalog` wrapping remains
the required choice when sharing the catalog with a user-facing UI.

See [Supported models and model-family policy](../supported-models.md) for
catalog wiring, runtime/artifact support, and the AI-agent guidance.

## Multi-agent handoffs

`SwarmOrchestrator` routes typed `HandoffRequest` values to registered agent
graphs. `HandoffPolicy` constrains allowed targets (`nil` permits any
registered agent), maximum chain depth, and whether a reason is required.
Chain depth is tracked through `.handoff.<target>` suffixes on the thread
identifier, so depth survives restarts and stays observable in traces.
Failures are typed `HandoffError` values (`unknownTarget`, `notAllowed`,
`chainTooDeep`, `missingReason`, `cancelled`); cancellation is checked before
and after the target graph runs. `HandoffNode` performs a handoff inside a
graph, and `AgentAsToolNode` exposes a child graph as a
`ToolDispatcher`-compatible tool with bounded output.

## Guardrails

On-device, deterministic guardrail building blocks. `AgentGuardrail` checks
state plus `RunTrace` and returns `allow` or `deny(reason:)`; `GuardrailChain`
evaluates in fixed registration order with first-deny-wins semantics and
throws typed `GuardrailError.denied` on enforcement. Built-ins:
`OutputLengthGuardrail` (bounded characters), `ToolAllowlistGuardrail` (wraps
`ToolAuthorizationPolicy` plus an optional registry for exact dispatcher
parity), and `ProhibitedPatternGuardrail` (bounded literal patterns).
`GuardrailNode` enforces a chain before and after a child closure.

## Realtime interactive sessions

`RealtimeSession` is the full-duplex voice + vision orchestration behind
Gemini Live / GPT-Live style dynamics: simultaneous microphone PCM, text,
and camera/screen frames on one timeline; energy-based VAD turn-taking
(`VoiceActivityDetector` + `RealtimeTurnPolicy`); barge-in that cancels the
in-flight response and yields the floor, guarded by a turn epoch so stale
tasks never emit afterward; live partial/final transcription events;
spoken replies through the `SpeechSynthesizer` seam; and a newest-N visual
frame buffer. Speech recognition and synthesis stay behind vendor-neutral
seams with bundled Apple adapters (`AppleSpeechRecognizer` on-device
`SFSpeechRecognizer`, `AppleSpeechSynthesizer` with immediate-stop
barge-in). `ChatMessage.attachments` carries visual frames to vision-capable
providers — mapped to OpenAI `image_url` parts and Gemini `inline_data`
parts — while non-vision providers get an honest descriptor and no pixels.
Microphone/camera/screen capture, permissions, entitlements, and realtime
model transports (OpenAI Realtime, Gemini Live, LiveKit-backed) remain
host-owned; see the [realtime how-to](../../how-to/realtime-voice-agent.md).

## Untrusted-content provenance

`ChatMessage` carries optional `MessageProvenance`. Tool results produced by
web search, web contents, deep research, sandbox DOM inspection, and imported
MCP tools are marked `.untrustedExternal` by `ToolDispatcher`; ordinary tool
results remain `.tool`. When `ToolDispatcher` receives conversation history,
side-effecting tools fail closed if that history contains untrusted external
content unless the exact `ToolCall` carries host-controlled `userApproved`.
Read-only tools are not further restricted. Untrusted output produced earlier
in the same dispatch batch is included in later approval decisions even before
the host persists it. Legacy `<reference_data>` envelopes also trigger the
gate so callers migrating from text-only marking do not become less safe.

This is a tool-boundary control, not a claim that prompt injection can be
perfectly detected. Hosts should pass the visible model conversation into
`ToolDispatcher.dispatch(toolCalls:conversationHistory:)` and set
`userApproved` only after rendering the exact call in their own approval UI.
`userApproved` is ephemeral and intentionally excluded from `ToolCall` coding:
a serialized or model-shaped payload cannot smuggle approval back into the
dispatcher.

## Local evaluation seams

`ToolOrderEvaluator` (ordered tool subsequence) and `TokenBudgetEvaluator`
(`RunTrace` totals) extend the dependency-free metric set alongside
`ContainsEvaluator`, `ToolCallSequenceEvaluator`, `LatencyEvaluator`, and
`CostBudgetEvaluator`. `AgentEvalRunner.run(graph:dataset:tracer:options:)`
adds `EvalRunOptions` with per-scenario timeouts (recorded as typed
`ScenarioTimeout` failures), fail-fast short-circuiting, and seeded
deterministic scenario ordering. `EvalReport.jsonData()` serializes with
stable key and scenario order.
