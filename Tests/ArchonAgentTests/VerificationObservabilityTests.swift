import Testing
import Foundation
@testable import ArchonAgent

private struct VOState: AgentState {
    var count: Int = 0
    var label: String = ""
}

@Suite("Verification: observability, token accounting, and replay")
struct VerificationObservabilityTests {

    // MARK: - Spans and traces

    @Test("SpanKind and SpanStatus raw values are stable wire identifiers")
    func spanEnumsRawValues() throws {
        let kinds: [SpanKind] = [.graph, .node, .tool, .llm, .subgraph, .checkpointer, .interrupt]
        #expect(kinds.map(\.rawValue) == ["graph", "node", "tool", "llm", "subgraph", "checkpointer", "interrupt"])
        let statuses: [SpanStatus] = [.pending, .running, .completed, .failed, .interrupted]
        #expect(statuses.map(\.rawValue) == ["pending", "running", "completed", "failed", "interrupted"])
        #expect(SpanKind(rawValue: "bogus") == nil)
        #expect(try JSONDecoder().decode([SpanKind].self, from: JSONEncoder().encode(kinds)) == kinds)
        #expect(try JSONDecoder().decode([SpanStatus].self, from: JSONEncoder().encode(statuses)) == statuses)
    }

    @Test("TraceSpan stores every field and complete() stamps end time, duration, and only the provided optionals")
    func traceSpanComplete() {
        let start = Date(timeIntervalSinceNow: -2)
        var span = TraceSpan(id: "s1", parentSpanId: "p", name: "call", kind: .llm, status: .pending, startTime: start,
                             attributes: ["k": "v"], inputStateSnapshot: "in", outputStateSnapshot: "old-out", errorMessage: nil)
        #expect(span.id == "s1")
        #expect(span.parentSpanId == "p")
        #expect(span.name == "call")
        #expect(span.kind == .llm)
        #expect(span.status == .pending)
        #expect(span.startTime == start)
        #expect(span.endTime == nil)
        #expect(span.duration == nil)
        #expect(span.attributes == ["k": "v"])
        #expect(span.inputStateSnapshot == "in")
        #expect(span.tokenUsage == nil)
        #expect(span.estimatedCostUSD == nil)

        span.complete()
        #expect(span.status == .completed)
        #expect(span.outputStateSnapshot == "old-out")
        #expect(span.errorMessage == nil)
        let duration = span.duration ?? -1
        #expect(duration >= 2 && duration < 60)
        #expect(span.endTime.map { $0.timeIntervalSince(start) } == span.duration)

        span.complete(status: .failed, output: "out", tokens: TokenUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3), costUSD: 0.25, error: "boom")
        #expect(span.status == .failed)
        #expect(span.outputStateSnapshot == "out")
        #expect(span.tokenUsage?.totalTokens == 3)
        #expect(span.estimatedCostUSD == 0.25)
        #expect(span.errorMessage == "boom")

        let defaults = TraceSpan(name: "n", kind: .node)
        #expect(defaults.status == .running)
        #expect(defaults.parentSpanId == nil)
        #expect(defaults.id != TraceSpan(name: "n", kind: .node).id)
    }

    @Test("RunTrace.finalize aggregates span tokens and cost and renders DAG, Mermaid, and JSON")
    func runTraceFinalizeAndRender() throws {
        let start = Date(timeIntervalSinceNow: -1)
        let root = TraceSpan(id: "root", name: "graph", kind: .graph, status: .completed, duration: 1.5,
                             tokenUsage: TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15), estimatedCostUSD: 0.01)
        let child = TraceSpan(id: "child", parentSpanId: "root", name: "tool", kind: .tool, status: .failed, duration: 0.25,
                              tokenUsage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2), estimatedCostUSD: 0.02, errorMessage: "bad")
        let untimed = TraceSpan(id: "open", parentSpanId: "root", name: "pending", kind: .node, status: .running)
        var trace = RunTrace(id: "trace", threadId: "th", runId: "run", entryPoint: "start", startTime: start,
                             spans: [root, child, untimed], metadata: ["env": "test"])
        #expect(trace.id == "trace")
        #expect(trace.threadId == "th")
        #expect(trace.runId == "run")
        #expect(trace.entryPoint == "start")
        #expect(trace.startTime == start)
        #expect(trace.status == .running)
        #expect(trace.endTime == nil)
        #expect(trace.totalDuration == nil)
        #expect(trace.metadata == ["env": "test"])
        #expect(trace.totalTokens == TokenUsage())

        trace.finalize(status: .interrupted)
        #expect(trace.status == .interrupted)
        #expect(trace.totalTokens == TokenUsage(promptTokens: 11, completionTokens: 6, totalTokens: 17))
        #expect(abs(trace.totalCostUSD - 0.03) < 1e-12)
        #expect((trace.totalDuration ?? 0) >= 1)
        #expect(trace.endTime != nil)

        let dag = trace.renderDAG().components(separatedBy: "\n")
        #expect(dag[0] == "Execution Trace: [th] (Run: run)")
        #expect(dag[1].hasPrefix("Status: INTERRUPTED | Duration: "))
        #expect(dag[1].hasSuffix("s | Tokens: 17 | Cost: $0.03000"))
        #expect(dag[3] == "└── [graph] graph (completed, 1.500s | 15 tokens | $0.01000)")
        #expect(dag[4] == "    ├── [tool] tool (failed, 0.250s | 2 tokens | $0.02000) [ERROR: bad]")
        #expect(dag[5] == "    └── [node] pending (running, ...)")
        #expect(dag.count == 6)

        #expect(trace.renderMermaid() == """
        flowchart TD
            root["graph<br/>(graph: 1.50s)"]
            child["tool<br/>(tool: 0.25s)"]
            root --> child
            open["pending<br/>(node: ...)"]
            root --> open
        """)

        let json = try trace.exportJSON()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(RunTrace.self, from: Data(json.utf8))
        #expect(decoded.spans.map(\.id) == ["root", "child", "open"])
        #expect(decoded.totalTokens == trace.totalTokens)
        #expect(decoded.status == .interrupted)
        #expect(decoded.metadata == ["env": "test"])

        var empty = RunTrace(threadId: "t", runId: "r", entryPoint: "e")
        empty.finalize()
        #expect(empty.status == .completed)
        #expect(empty.totalCostUSD == 0)
        #expect(empty.renderMermaid() == "flowchart TD")
    }

    @Test("ExecutionTracer lifecycle: active lookup, span attribution, completion, and reset")
    func executionTracerLifecycle() async {
        let tracer = ExecutionTracer()
        let started = await tracer.startRun(threadId: "th", runId: "run-1", entryPoint: "entry", metadata: ["m": "1"])
        #expect(started.status == .running)
        #expect(await tracer.getTrace(runId: "run-1")?.entryPoint == "entry")
        #expect(await tracer.getTrace(runId: "unknown") == nil)
        #expect(await tracer.allCompletedTraces().isEmpty)

        let span = await tracer.startSpan(runId: "run-1", name: "node-a", kind: .node, parentSpanId: nil, inputSnapshot: "in", attributes: ["a": "b"])
        #expect(span.status == .running)
        #expect(span.inputStateSnapshot == "in")
        #expect(span.attributes == ["a": "b"])
        // Spans are attached to the trace only once ended.
        #expect(await tracer.getTrace(runId: "run-1")?.spans.isEmpty == true)

        let ended = await tracer.endSpan(spanId: span.id, runId: "run-1", status: .completed, outputSnapshot: "out",
                                         tokens: TokenUsage(promptTokens: 2, completionTokens: 3, totalTokens: 5), costUSD: 0.5)
        #expect(ended?.outputStateSnapshot == "out")
        #expect(ended?.status == .completed)
        #expect(await tracer.endSpan(spanId: span.id, runId: "run-1") == nil, "a span can only be ended once")
        #expect(await tracer.endSpan(spanId: "never-started", runId: "run-1") == nil)
        #expect(await tracer.getTrace(runId: "run-1")?.spans.map(\.name) == ["node-a"])

        let finished = await tracer.endRun(runId: "run-1", status: .failed)
        #expect(finished?.status == .failed)
        #expect(finished?.totalTokens.totalTokens == 5)
        #expect(finished?.totalCostUSD == 0.5)
        #expect(await tracer.endRun(runId: "run-1") == nil, "a run can only be ended once")
        #expect(await tracer.endRun(runId: "unknown") == nil)
        #expect(await tracer.getTrace(runId: "run-1")?.status == .failed)
        #expect(await tracer.allCompletedTraces().map(\.runId) == ["run-1"])

        await tracer.startRun(threadId: "th", runId: "run-2", entryPoint: "entry")
        await tracer.reset()
        #expect(await tracer.allCompletedTraces().isEmpty)
        #expect(await tracer.getTrace(runId: "run-1") == nil)
        #expect(await tracer.getTrace(runId: "run-2") == nil)
    }

    @Test("ExecutionTracer keeps every span when many tasks record concurrently")
    func executionTracerConcurrency() async {
        let tracer = ExecutionTracer()
        await tracer.startRun(threadId: "th", runId: "run", entryPoint: "e")
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<100 {
                group.addTask {
                    let span = await tracer.startSpan(runId: "run", name: "s\(index)", kind: .tool)
                    await tracer.endSpan(spanId: span.id, runId: "run", tokens: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2), costUSD: 0.001)
                }
            }
        }
        let trace = await tracer.endRun(runId: "run")
        #expect(trace?.spans.count == 100)
        #expect(Set(trace?.spans.map(\.name) ?? []).count == 100)
        #expect(trace?.totalTokens.totalTokens == 200)
        #expect(abs((trace?.totalCostUSD ?? 0) - 0.1) < 1e-9)
    }

    // MARK: - Token accounting

    @Test("ModelPricing computes cost from per-million rates with cached-token discount and clamping")
    func modelPricingCost() {
        let pricing = ModelPricing(modelId: "m", inputCostPer1M: 2.0, outputCostPer1M: 8.0, cachedInputCostPer1M: 0.5)
        #expect(pricing.inputCostPer1M == 2.0)
        #expect(pricing.outputCostPer1M == 8.0)
        #expect(pricing.cachedInputCostPer1M == 0.5)
        #expect(pricing.calculateCost(promptTokens: 1_000_000, completionTokens: 500_000) == 6.0)
        #expect(pricing.calculateCost(promptTokens: 1_000_000, completionTokens: 0, cachedTokens: 400_000) == 1.4)
        #expect(pricing.calculateCost(promptTokens: 0, completionTokens: 0) == 0)
        // More cached than prompt tokens must not produce a negative uncached charge.
        #expect(pricing.calculateCost(promptTokens: 10, completionTokens: 0, cachedTokens: 1_000_000) == 0.5)
        #expect(ModelPricing(modelId: "d", inputCostPer1M: 1, outputCostPer1M: 1).cachedInputCostPer1M == 0)
    }

    @Test("ModelPricing.resolve maps model families to the built-in price tiers")
    func modelPricingResolve() {
        #expect(ModelPricing.resolve(for: "Gemini-2.0-Flash") == .geminiFlash)
        #expect(ModelPricing.resolve(for: "gemini-1.5-pro") == .geminiPro)
        #expect(ModelPricing.resolve(for: "claude-3-haiku") == .claudeHaiku)
        #expect(ModelPricing.resolve(for: "claude-sonnet-4") == .claudeSonnet)
        #expect(ModelPricing.resolve(for: "gpt-4o-mini") == .gpt4oMini)
        #expect(ModelPricing.resolve(for: "gpt-4o") == .gpt4o)
        #expect(ModelPricing.resolve(for: "apple.afm") == .appleFoundation)
        #expect(ModelPricing.resolve(for: "ollama.llama3") == .ollamaLocal)
        #expect(ModelPricing.ollamaLocal.inputCostPer1M == 0)
        #expect(ModelPricing.ollamaLocal.outputCostPer1M == 0)
        #expect(ModelPricing.gpt4oMini.inputCostPer1M < ModelPricing.gpt4o.inputCostPer1M)
        #expect(ModelPricing.claudeHaiku.outputCostPer1M < ModelPricing.claudeSonnet.outputCostPer1M)
        #expect(ModelPricing.geminiPro.inputCostPer1M > ModelPricing.geminiFlash.inputCostPer1M)
        let fallback = ModelPricing.resolve(for: "unknown-model")
        #expect(fallback == ModelPricing(modelId: "unknown-model", inputCostPer1M: 0.50, outputCostPer1M: 1.50))
    }

    @Test("CostCalculator prices usage with the resolved tier")
    func costCalculator() {
        _ = CostCalculator()
        let usage = TokenUsage(promptTokens: 2_000_000, completionTokens: 1_000_000, totalTokens: 3_000_000)
        #expect(CostCalculator.calculate(usage: usage, modelId: "unknown-model") == 2.5)
        #expect(CostCalculator.calculate(usage: usage, modelId: "ollama.llama3") == 0)
        let expected = ModelPricing.gpt4o.calculateCost(promptTokens: 2_000_000, completionTokens: 1_000_000, cachedTokens: 500_000)
        #expect(CostCalculator.calculate(usage: usage, modelId: "gpt-4o", cachedTokens: 500_000) == expected)
    }

    @Test("ProviderCostBreakdown accumulates calls and TokenLedger attributes usage per provider, node, and tool")
    func ledgerAttribution() async throws {
        var breakdown = ProviderCostBreakdown(providerId: "p")
        #expect(breakdown.id == "p")
        #expect(breakdown.totalCalls == 0)
        breakdown.record(usage: TokenUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3), costUSD: 0.5)
        breakdown.record(usage: TokenUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30), costUSD: 1.5)
        #expect(breakdown == ProviderCostBreakdown(providerId: "p", totalCalls: 2, promptTokens: 11, completionTokens: 22, totalTokens: 33, totalCostUSD: 2.0))
        #expect(try JSONDecoder().decode(ProviderCostBreakdown.self, from: JSONEncoder().encode(breakdown)) == breakdown)

        let ledger = TokenLedger()
        let usage = TokenUsage(promptTokens: 1_000_000, completionTokens: 1_000_000, totalTokens: 2_000_000)
        let cost = await ledger.record(providerId: "custom", usage: usage, modelId: "unknown-model", nodeId: "n1", toolName: "t1")
        #expect(cost == 2.0)
        _ = await ledger.record(providerId: "custom", usage: usage, modelId: "unknown-model", nodeId: "n1")
        _ = await ledger.record(providerId: "local", usage: usage, modelId: "ollama.llama3")
        #expect(await ledger.totalCostUSD() == 4.0)
        let all = await ledger.allBreakdowns().sorted { $0.providerId < $1.providerId }
        #expect(all.map(\.providerId) == ["custom", "local"])
        #expect(all[0].totalCalls == 2)
        #expect(all[0].totalTokens == 4_000_000)
        #expect(all[1].totalCostUSD == 0)
        #expect(await ledger.usage(forNode: "n1").totalTokens == 4_000_000)
        #expect(await ledger.usage(forTool: "t1").totalTokens == 2_000_000)
        #expect(await ledger.usage(forNode: "absent") == TokenUsage())

        await ledger.reset()
        #expect(await ledger.allBreakdowns().isEmpty)
        #expect(await ledger.totalCostUSD() == 0)
        #expect(await ledger.usage(forNode: "n1") == TokenUsage())
        #expect(await ledger.usage(forTool: "t1") == TokenUsage())
    }

    // MARK: - Trace debugger

    @Test("StepInspector reports added, removed, and changed keys in sorted order")
    func stepInspectorDiff() throws {
        _ = StepInspector()
        let diff = StepInspector().diff(fromState: ["a": "1", "b": "2", "same": "x"], toState: ["a": "9", "c": "3", "same": "x"],
                                        fromStep: 1, toStep: 2, fromNode: "n1", toNode: "n2")
        #expect(diff.fromStep == 1)
        #expect(diff.toStep == 2)
        #expect(diff.fromNodeId == "n1")
        #expect(diff.toNodeId == "n2")
        #expect(diff.changedKeys == ["a", "b", "c"])
        #expect(diff.stateDiffSummary == "~ [a]: \"1\" -> \"9\"\n- [b]: \"2\"\n+ [c]: \"3\"")
        #expect(diff == StepDiff(fromStep: 1, toStep: 2, fromNodeId: "n1", toNodeId: "n2", changedKeys: ["a", "b", "c"], stateDiffSummary: diff.stateDiffSummary))
        #expect(try JSONDecoder().decode(StepDiff.self, from: JSONEncoder().encode(diff)) == diff)

        let none = StepInspector().diff(fromState: ["a": "1"], toState: ["a": "1"], fromStep: 0, toStep: 1, fromNode: "x", toNode: "y")
        #expect(none.changedKeys.isEmpty)
        #expect(none.stateDiffSummary.isEmpty)
    }

    @Test("ReplayEngine orders history, reconstructs historical state, diffs steps, and forks")
    func replayEngine() async throws {
        let checkpointer = InMemoryCheckpointer()
        // Saved out of order to prove loadHistory sorts by step index.
        try await checkpointer.save(record: CheckpointRecord(threadId: "th", nodeId: "b", stepIndex: 2, state: VOState(count: 2, label: "two")))
        try await checkpointer.save(record: CheckpointRecord(threadId: "th", nodeId: "a", stepIndex: 1, state: VOState(count: 1, label: "one")))
        try await checkpointer.save(record: CheckpointRecord(threadId: "th", nodeId: "c", stepIndex: 3, state: VOState(count: 2, label: "three")))
        let engine = ReplayEngine(checkpointer: checkpointer)

        #expect(try await engine.loadHistory(threadId: "th").map(\.stepIndex) == [1, 2, 3])
        #expect(try await engine.loadHistory(threadId: "none").isEmpty)
        #expect(try await engine.reconstructState(threadId: "th", stepIndex: 2, as: VOState.self) == VOState(count: 2, label: "two"))
        await #expect(throws: GraphError.graphHalted(reason: "No checkpoint found at step 9 for thread 'th'.")) {
            _ = try await engine.reconstructState(threadId: "th", stepIndex: 9, as: VOState.self)
        }

        let diffs = try await engine.generateStepDiffs(threadId: "th")
        #expect(diffs.count == 2)
        #expect(diffs[0].changedKeys == ["count", "label"])
        #expect(diffs[0].fromNodeId == "a" && diffs[0].toNodeId == "b")
        #expect(diffs[1].changedKeys == ["label"])
        #expect(diffs[1].stateDiffSummary == "~ [label]: \"two\" -> \"three\"")
        #expect(try await engine.generateStepDiffs(threadId: "none").isEmpty)

        let fork = try await engine.fork(threadId: "th", atStepIndex: 2, newThreadId: "fork")
        #expect(fork.newThreadId == "fork")
        #expect(fork.checkpoint.threadId == "fork")
        #expect(try fork.checkpoint.decodeState(as: VOState.self) == VOState(count: 2, label: "two"))
        #expect(try await checkpointer.getLatest(threadId: "fork", as: VOState.self)?.state.label == "two")
        #expect(try await engine.loadHistory(threadId: "th").count == 3, "forking must not mutate the source thread")
        await #expect(throws: GraphError.graphHalted(reason: "Step 7 not found in thread 'th'.")) {
            _ = try await engine.fork(threadId: "th", atStepIndex: 7)
        }
    }
}
