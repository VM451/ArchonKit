import Foundation
import Testing

@testable import ArchonAgent

private struct GCCoreState: AgentState {
    var log: [String] = []
    var total: Int = 0
    var answer: String = ""
}

private struct GCChildState: AgentState {
    var input: Int = 0
    var doubled: Int = 0
}

/// External I/O mock: the LLM behind the judge and the supervisor. Returns scripted text and records prompts.
private final class GCScriptedLLM: LLMProvider, @unchecked Sendable {
    let id = "gc.scripted"
    let capabilities = ModelCapabilities.cloudStandard
    private let text: String
    private let lock = NSLock()
    private var prompts: [[ChatMessage]] = []

    init(_ text: String) { self.text = text }
    var seenPrompts: [[ChatMessage]] { lock.withLock { prompts } }

    func generate(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) async throws -> ModelResponse {
        lock.withLock { prompts.append(prompt) }
        return ModelResponse(text: text)
    }

    func stream(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) -> AsyncThrowingStream<ModelResponseChunk, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// External boundary mock: a model runtime whose preparation the benchmark runner measures.
private actor GCBenchmarkAdapter: ModelPreparationBenchmarkAdapter {
    nonisolated let runtimeName = "gc-runtime"
    nonisolated let artifactIdentifier = "gc-artifact"
    private(set) var prepares = 0
    private(set) var unloads = 0
    private let failOnPrepare: Int?

    init(failOnPrepare: Int? = nil) { self.failOnPrepare = failOnPrepare }

    func prepare() async throws {
        prepares += 1
        if prepares == failOnPrepare { throw GraphError.graphHalted(reason: "prepare failed") }
    }

    func unload() async { unloads += 1 }
}

private func gcWorkerGraph(_ label: String) throws -> Graph<GCCoreState> {
    let builder = GraphBuilder<GCCoreState>()
    builder.addNode("work") { state in
        var next = state
        next.log.append(label)
        return next
    }
    builder.setEntryPoint("work")
    builder.addEdge(from: "work", to: EndNode.id)
    return try builder.compile()
}

private func gcTrace() -> RunTrace {
    RunTrace(threadId: "t", runId: "r", entryPoint: "e", totalDuration: nil,
             spans: [TraceSpan(name: "llm-call", kind: .llm)],
             totalTokens: TokenUsage(promptTokens: 0, completionTokens: 0, totalTokens: 0), totalCostUSD: 0)
}

@Suite("Gap closure: core graph, evaluation, multi-agent, persistence and effect ledger")
struct GapClosureCoreTests {

    // MARK: Evaluation

    @Test("LLMAsJudgeEvaluator fails closed when the judge output has no usable SCORE (regression: it used to pass with 1.0)")
    func judgeFailsClosedWithoutScore() async throws {
        let scenario = EvalScenario(name: "capital", inputState: GCCoreState(), rubricCriteria: "Must name Paris")
        let state = GCCoreState(answer: "Paris")
        let unusable = [
            "The answer looks fine to me.",          // no marker at all
            "",                                      // empty verdict
            "SCORE: excellent\nREASON: great",       // marker without a number
            "SCORE:",                                // marker at end of output
            "SCORE: 7\nREASON: seven out of ten",    // outside the documented 0...1 range
            "SCORE: -0.5",                           // negative
            "SCORE: nan"                             // not a finite number
        ]
        for verdict in unusable {
            let judge = GCScriptedLLM(verdict)
            let score = try await LLMAsJudgeEvaluator<GCCoreState>(judgeProvider: judge).evaluate(scenario: scenario, finalState: state, trace: gcTrace())
            #expect(score.isPassing == false, "verdict \(verdict.debugDescription) must not pass")
            #expect(score.score == 0.0, "verdict \(verdict.debugDescription)")
            #expect(score.metricName == "LLMAsJudge")
            #expect(score.reason == "Judge output did not contain a parsable 'SCORE: <0.0-1.0>'. Output: \(verdict)")
            #expect(judge.seenPrompts.count == 1)
        }
    }

    @Test("LLMAsJudgeEvaluator still honours parsable scores at the range and threshold boundaries")
    func judgeParsesBoundaryScores() async throws {
        let scenario = EvalScenario(name: "capital", inputState: GCCoreState(), rubricCriteria: "Must name Paris")
        let cases: [(String, Double, Bool)] = [
            ("SCORE: 1.0\nREASON: perfect", 1.0, true),
            ("SCORE: 0\nREASON: wrong", 0.0, false),
            ("Verdict follows. SCORE: 0.7", 0.7, true),
            ("score: 0.85", 0.85, true),
            ("SCORE:0.699", 0.699, false)
        ]
        for (verdict, expected, passes) in cases {
            let score = try await LLMAsJudgeEvaluator<GCCoreState>(judgeProvider: GCScriptedLLM(verdict)).evaluate(scenario: scenario, finalState: GCCoreState(), trace: gcTrace())
            #expect(score == EvalScore(metricName: "LLMAsJudge", score: expected, isPassing: passes, reason: verdict))
        }
        #expect(LLMAsJudgeEvaluator<GCCoreState>.parseScore(from: "SCORE: 0.25 then SCORE: 0.9") == 0.25)
        #expect(LLMAsJudgeEvaluator<GCCoreState>.parseScore(from: "no marker") == nil)
    }

    @Test("EvalMetric existentials dispatch name and evaluate to the concrete metric and expose its State")
    func evalMetricExistential() async throws {
        func stateType<M: EvalMetric>(of metric: M) -> M.State.Type { M.State.self }
        #expect(stateType(of: ContainsEvaluator<GCCoreState>()) == GCCoreState.self)

        let metrics: [any EvalMetric<GCCoreState>] = [
            ContainsEvaluator<GCCoreState>(),
            LLMAsJudgeEvaluator<GCCoreState>(judgeProvider: GCScriptedLLM("no score here"))
        ]
        #expect(metrics.map(\.name) == ["ContainsSubstring", "LLMAsJudge"])
        let scenario = EvalScenario(name: "s", inputState: GCCoreState(), expectedOutputSubstrings: ["Paris"], rubricCriteria: "Must name Paris")
        var verdicts: [Bool] = []
        for metric in metrics {
            verdicts.append(try await metric.evaluate(scenario: scenario, finalState: GCCoreState(answer: "Paris"), trace: gcTrace()).isPassing)
        }
        #expect(verdicts == [true, false])
    }

    @Test("ModelPreparationBenchmarkReport derives min, median and max from unsorted samples")
    func benchmarkReportStatistics() throws {
        let odd = ModelPreparationBenchmarkReport(runtimeName: "rt", artifactIdentifier: "a", warmupIterations: 1, iterations: 3, sampleSeconds: [3, 1, 2])
        #expect(odd.sampleSeconds == [3, 1, 2])
        #expect(odd.minimumSeconds == 1)
        #expect(odd.medianSeconds == 2)
        #expect(odd.maximumSeconds == 3)
        #expect(odd.runtimeName == "rt")
        #expect(odd.artifactIdentifier == "a")
        #expect(odd.warmupIterations == 1)
        #expect(odd.iterations == 3)

        let even = ModelPreparationBenchmarkReport(runtimeName: "rt", artifactIdentifier: "a", warmupIterations: 0, iterations: 4, sampleSeconds: [4, 1, 3, 2])
        #expect(even.medianSeconds == 2.5)

        let empty = ModelPreparationBenchmarkReport(runtimeName: "rt", artifactIdentifier: "a", warmupIterations: 0, iterations: 0, sampleSeconds: [])
        #expect(empty.minimumSeconds == 0 && empty.medianSeconds == 0 && empty.maximumSeconds == 0)

        let decoded = try JSONDecoder().decode(ModelPreparationBenchmarkReport.self, from: JSONEncoder().encode(odd))
        #expect(decoded == odd)
        #expect(decoded != even)

        #expect(ModelPreparationBenchmarkError.noSamples.errorDescription == "The model preparation benchmark produced no samples.")
        #expect(ModelPreparationBenchmarkError.noSamples == .noSamples)
    }

    @Test("ModelPreparationBenchmarkRunner prepares and unloads the adapter once per warmup and sample, and unloads after a failure")
    func benchmarkRunnerLifecycle() async throws {
        let adapter = GCBenchmarkAdapter()
        let erased: any ModelPreparationBenchmarkAdapter = adapter
        #expect(erased.runtimeName == "gc-runtime")
        #expect(erased.artifactIdentifier == "gc-artifact")

        let report = try await ModelPreparationBenchmarkRunner().run(adapter: erased, configuration: ModelPreparationBenchmarkConfiguration(iterations: 3, warmupIterations: 2))
        #expect(report.runtimeName == "gc-runtime")
        #expect(report.artifactIdentifier == "gc-artifact")
        #expect(report.sampleSeconds.count == 3)
        #expect(report.sampleSeconds.allSatisfy { $0 >= 0 })
        #expect(report.minimumSeconds <= report.medianSeconds && report.medianSeconds <= report.maximumSeconds)
        #expect(await adapter.prepares == 5)
        #expect(await adapter.unloads == 5)

        // The protocol requirements are callable directly through the existential.
        try await erased.prepare()
        await erased.unload()
        #expect(await adapter.prepares == 6)
        #expect(await adapter.unloads == 6)

        let failing = GCBenchmarkAdapter(failOnPrepare: 2)
        await #expect(throws: GraphError.graphHalted(reason: "prepare failed")) {
            _ = try await ModelPreparationBenchmarkRunner().run(adapter: failing, configuration: ModelPreparationBenchmarkConfiguration(iterations: 3, warmupIterations: 1))
        }
        // One warmup succeeded and was unloaded; the failing sample was unloaded too and no further sample ran.
        #expect(await failing.prepares == 2)
        #expect(await failing.unloads == 2)
    }

    // MARK: Core protocols

    @Test("AgentNode existentials expose id, description and execute of SubgraphNode and ParallelNode")
    func agentNodeExistentials() async throws {
        func stateType<N: AgentNode>(of node: N) -> N.State.Type { N.State.self }

        let childBuilder = GraphBuilder<GCChildState>()
        childBuilder.addNode("double") { state in
            var next = state
            next.doubled = state.input * 2
            return next
        }
        childBuilder.setEntryPoint("double")
        childBuilder.addEdge(from: "double", to: EndNode.id)
        let child = try childBuilder.compile()

        let subgraph = SubgraphNode<GCCoreState, GCChildState>(
            id: "sub", childGraph: child,
            stateToChild: { GCChildState(input: $0.total) },
            childToState: { parent, childState in parent.total = childState.doubled; parent.log.append("sub") }
        )
        #expect(subgraph.id == "sub")
        #expect(subgraph.description == "sub")
        #expect(stateType(of: subgraph) == GCCoreState.self)
        let described = SubgraphNode<GCCoreState, GCChildState>(id: "sub2", description: "Doubles", childGraph: child, stateToChild: { _ in GCChildState() }, childToState: { _, _ in })
        #expect(described.description == "Doubles")

        let context = ExecutionContext(threadId: "parent-thread", currentNodeId: "sub")
        guard case .state(let afterSub) = try await subgraph.execute(state: GCCoreState(total: 21), context: context) else {
            Issue.record("SubgraphNode must return .state"); return
        }
        #expect(afterSub == GCCoreState(log: ["sub"], total: 42))

        let parallel = ParallelNode<GCCoreState>(
            id: "fan",
            branches: [
                { state, _ in var next = state; next.total += 1; return next },
                { state, _ in var next = state; next.total += 10; return next },
                { state, context in var next = state; next.total += 100; next.log.append(context.threadId); return next }
            ],
            reducer: { state, results in
                state.total = results.map(\.total).reduce(0, +)
                state.log = results.flatMap(\.log).sorted()
            }
        )
        #expect(parallel.id == "fan")
        #expect(parallel.description == "fan")
        #expect(ParallelNode<GCCoreState>(id: "fan", description: "Fan out", branches: [], reducer: { _, _ in }).description == "Fan out")
        guard case .state(let afterFan) = try await parallel.execute(state: GCCoreState(total: 5), context: context) else {
            Issue.record("ParallelNode must return .state"); return
        }
        // Every branch saw the same input (5), so the reduced total is 6 + 15 + 105.
        #expect(afterFan == GCCoreState(log: ["parent-thread"], total: 126))

        let failingParallel = ParallelNode<GCCoreState>(
            id: "fail",
            branches: [{ state, _ in state }, { _, _ in throw GraphError.graphHalted(reason: "branch failed") }],
            reducer: { _, _ in Issue.record("reducer must not run when a branch throws") }
        )
        await #expect(throws: GraphError.graphHalted(reason: "branch failed")) {
            _ = try await failingParallel.execute(state: GCCoreState(), context: context)
        }
        // With no branches the reducer receives an empty result list.
        guard case .state(let untouched) = try await ParallelNode<GCCoreState>(id: "none", branches: [], reducer: { state, results in state.total = results.count }).execute(state: GCCoreState(total: 9), context: context) else {
            Issue.record("ParallelNode must return .state"); return
        }
        #expect(untouched.total == 0)

        let nodes: [any AgentNode<GCCoreState>] = [subgraph, parallel]
        #expect(nodes.map(\.id) == ["sub", "fan"])
        #expect(nodes.map(\.description) == ["sub", "fan"])
        var totals: [Int] = []
        for node in nodes {
            if case .state(let next) = try await node.execute(state: GCCoreState(total: 1), context: context) { totals.append(next.total) }
        }
        #expect(totals == [2, 114])
    }

    @Test("StateReducer existentials reduce through the concrete reducer and expose State and Update")
    func stateReducerExistential() {
        func types<R: StateReducer>(of reducer: R) -> (R.State.Type, R.Update.Type) { (R.State.self, R.Update.self) }
        let add = AnyReducer<GCCoreState, Int> { state, update in state.total += update }
        #expect(types(of: add).0 == GCCoreState.self)
        #expect(types(of: add).1 == Int.self)

        let reducers: [any StateReducer<GCCoreState, Int>] = [
            add,
            AnyReducer<GCCoreState, Int> { state, update in state.log.append("saw \(update)") }
        ]
        var state = GCCoreState(total: 1)
        for reducer in reducers { reducer.reduce(state: &state, update: 4) }
        #expect(state == GCCoreState(log: ["saw 4"], total: 5))
    }

    @Test("AgentGuardrail existentials expose id and check of the built-in guardrails")
    func guardrailExistential() async throws {
        func stateType<G: AgentGuardrail>(of guardrail: G) -> G.State.Type { G.State.self }
        let length = OutputLengthGuardrail<GCCoreState>(maxCharacters: 5, textExtractor: { $0.answer })
        #expect(stateType(of: length) == GCCoreState.self)

        let guardrails: [any AgentGuardrail<GCCoreState>] = [
            length,
            ProhibitedPatternGuardrail<GCCoreState>(patterns: ["secret"], textExtractor: { $0.answer })
        ]
        #expect(guardrails.map(\.id) == ["output-length", "prohibited-pattern"])
        var short: [GuardrailDecision] = []
        var long: [GuardrailDecision] = []
        for guardrail in guardrails {
            short.append(try await guardrail.check(state: GCCoreState(answer: "ok"), trace: gcTrace()))
            long.append(try await guardrail.check(state: GCCoreState(answer: "my secret"), trace: gcTrace()))
        }
        #expect(short == [.allow, .allow])
        #expect(long.allSatisfy { if case .deny = $0 { return true } else { return false } })
    }

    @Test("EdgeType values are produced by the AgentEdge initializers and drive routing")
    func edgeTypeValues() async throws {
        let direct: EdgeType = AgentEdge<GCCoreState>(from: "a", to: "b").type
        guard case .direct(let target) = direct else { Issue.record("expected .direct"); return }
        #expect(target == "b")

        let branch: EdgeType = AgentEdge<GCCoreState>(from: "a", path: { $0.answer }, mapping: ["x": "nodeX"], defaultTarget: "fallback").type
        guard case .branch(let mapping, let defaultTarget) = branch else { Issue.record("expected .branch"); return }
        #expect(mapping == ["x": "nodeX"])
        #expect(defaultTarget == "fallback")
    }

    @Test("Graph.stream emits a typed GraphEvent sequence from start to completion")
    func graphEventSequence() async throws {
        let graph = try gcWorkerGraph("ran")
        var events: [GraphEvent<GCCoreState>] = []
        for try await event in graph.stream(initialState: GCCoreState(), threadId: "gc-events") { events.append(event) }

        var kinds: [String] = []
        for event in events {
            switch event {
            case .started(let threadId, let runId):
                #expect(threadId == "gc-events")
                #expect(!runId.isEmpty)
                kinds.append("started")
            case .nodeStarted(let nodeId, let state, let step):
                #expect(nodeId == "work" && state.log.isEmpty && step == 0)
                kinds.append("nodeStarted")
            case .nodeCompleted(let nodeId, let state, let duration, _):
                #expect(nodeId == "work" && state.log == ["ran"] && duration >= 0)
                kinds.append("nodeCompleted")
            case .edgeEvaluated(let from, let to):
                #expect(from == "work" && to == EndNode.id)
                kinds.append("edgeEvaluated")
            case .completed(let finalState, let totalSteps):
                #expect(finalState.log == ["ran"] && totalSteps == 1)
                kinds.append("completed")
            case .modelResponseChunk, .interrupted, .checkpointSaved:
                Issue.record("unexpected event for a checkpoint-free, model-free graph")
            }
        }
        #expect(kinds == ["started", "nodeStarted", "nodeCompleted", "edgeEvaluated", "completed"])
    }

    @Test("AnySendable encodes and decodes every supported JSON shape and rejects unsupported values")
    func anySendableCodable() throws {
        let json = #"{"a":true,"b":3,"c":1.5,"d":"text","e":[1,"two",false],"f":{"nested":[{"k":"v"}]}}"#
        let decoded = try JSONDecoder().decode(AnySendable.self, from: Data(json.utf8))
        let dict = try #require(decoded.value as? [String: AnySendable])
        #expect(dict["a"]?.value as? Bool == true)
        #expect(dict["b"]?.value as? Int == 3)
        #expect(dict["c"]?.value as? Double == 1.5)
        #expect(dict["d"]?.value as? String == "text")
        #expect((dict["e"]?.value as? [AnySendable])?.count == 3)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let reencoded = try encoder.encode(decoded)
        #expect(String(decoding: reencoded, as: UTF8.self) == json)
        #expect(try JSONDecoder().decode(AnySendable.self, from: reencoded) == decoded)

        // JSON null is not a supported value.
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(AnySendable.self, from: Data("null".utf8))
        }
        // A Codable payload that is not a JSON scalar/array/object wrapper still encodes through its own conformance.
        let date = Date(timeIntervalSinceReferenceDate: 60)
        #expect(String(decoding: try JSONEncoder().encode(AnySendable(date)), as: UTF8.self) == "60")
    }

    // MARK: Multi-agent

    @Test("SupervisorAgent indexes workers by name, prompts with every role, and falls back when the model names nobody")
    func supervisorWorkers() async throws {
        let research = AgentWorker(name: "research", roleDescription: "Finds sources", graph: try gcWorkerGraph("research"))
        let writer = AgentWorker(name: "writer", roleDescription: "Writes prose", graph: try gcWorkerGraph("writer"))
        #expect(research.roleDescription == "Finds sources")
        #expect(try await research.graph.invoke().log == ["research"])

        let llm = GCScriptedLLM(" writer\n")
        let supervisor = SupervisorAgent(workers: [research, writer], provider: llm)
        #expect(Set(supervisor.workers.keys) == ["research", "writer"])
        #expect(supervisor.workers["writer"]?.roleDescription == "Writes prose")
        #expect(supervisor.provider.id == "gc.scripted")

        let chosen = try await supervisor.selectWorker(taskDescription: "Draft the intro")
        #expect(chosen.name == "writer")
        #expect(try await chosen.graph.invoke().log == ["writer"])
        let prompt = try #require(llm.seenPrompts.first)
        #expect(prompt.first?.content.contains("- research: Finds sources") == true)
        #expect(prompt.first?.content.contains("- writer: Writes prose") == true)
        #expect(prompt.last?.content == "Draft the intro")

        // A later worker with a duplicate name replaces the earlier one.
        let replaced = SupervisorAgent(workers: [research, AgentWorker(name: "research", roleDescription: "Replacement", graph: try gcWorkerGraph("r2"))], provider: llm)
        #expect(replaced.workers.count == 1)
        #expect(replaced.workers["research"]?.roleDescription == "Replacement")
    }

    // MARK: Persistence

    @Test("SQLiteCheckpointer forks a checkpoint into a new thread, rejects unknown checkpoints, and deletes per thread")
    func sqliteForkAndDelete() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("gc-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let checkpointer = SQLiteCheckpointer(databasePath: path)
        let first = CheckpointRecord(checkpointId: "c1", threadId: "origin", nodeId: "n1", stepIndex: 0, state: GCCoreState(total: 1), metadata: ["k": "v"])
        let second = CheckpointRecord(checkpointId: "c2", threadId: "origin", nodeId: "n2", stepIndex: 1, state: GCCoreState(total: 2), isInterrupted: true, interruptMessage: "wait")
        try await checkpointer.save(record: first)
        try await checkpointer.save(record: second)
        try await checkpointer.save(record: CheckpointRecord(checkpointId: "o1", threadId: "other", nodeId: "n", stepIndex: 0, state: GCCoreState(total: 9)))

        let forked = try await checkpointer.fork(threadId: "origin", fromCheckpointId: "c2", newThreadId: "branch")
        #expect(forked.threadId == "branch")
        #expect(forked.nodeId == "n2")
        #expect(forked.stepIndex == 0)
        #expect(forked.isInterrupted == false)
        #expect(forked.interruptMessage == nil)
        #expect(forked.checkpointId != "c2")
        #expect(try forked.decodeState(as: GCCoreState.self) == GCCoreState(total: 2))

        let branchLatest: TypedCheckpoint<GCCoreState> = try #require(try await checkpointer.getLatest(threadId: "branch", as: GCCoreState.self))
        #expect(branchLatest.checkpointId == forked.checkpointId)
        #expect(branchLatest.state == GCCoreState(total: 2))
        #expect(branchLatest.isInterrupted == false)

        await #expect(throws: GraphError.graphHalted(reason: "Checkpoint 'missing' not found in SQLite.")) {
            _ = try await checkpointer.fork(threadId: "origin", fromCheckpointId: "missing", newThreadId: "x")
        }
        // A checkpoint id from another thread is not visible to this thread.
        await #expect(throws: GraphError.graphHalted(reason: "Checkpoint 'o1' not found in SQLite.")) {
            _ = try await checkpointer.fork(threadId: "origin", fromCheckpointId: "o1", newThreadId: "x")
        }
        #expect(try await checkpointer.getHistory(threadId: "x").isEmpty)

        let engine = TimeTravelEngine(checkpointer: checkpointer)
        #expect(try await engine.fetchHistory(threadId: "origin").map(\.checkpointId).sorted() == ["c1", "c2"])

        try await checkpointer.deleteThread(threadId: "origin")
        #expect(try await engine.fetchHistory(threadId: "origin").isEmpty)
        #expect(try await checkpointer.getLatest(threadId: "origin", as: GCCoreState.self) == nil)
        // Other threads, including the fork, survive.
        #expect(try await checkpointer.getHistory(threadId: "branch").count == 1)
        #expect(try await checkpointer.getHistory(threadId: "other").map(\.checkpointId) == ["o1"])
        // Deleting an unknown thread is a no-op.
        try await checkpointer.deleteThread(threadId: "never-existed")
        #expect(try await checkpointer.getHistory(threadId: "other").count == 1)
    }

    // MARK: Tool effect ledger

    @Test("ToolEffectLedger existentials reserve, record, replay and release exactly once")
    func effectLedgerLifecycle() async throws {
        let ledger: any ToolEffectLedger = InMemoryToolEffectLedger()

        let firstReservation: ToolEffectReservation = try await ledger.reserve(callID: "call-1", toolName: "mail")
        guard case .execute = firstReservation else { Issue.record("first reservation must execute"); return }
        guard case .inFlight = try await ledger.reserve(callID: "call-1", toolName: "mail") else { Issue.record("duplicate reservation must be in flight"); return }

        // Releasing abandons the reservation so the call can be retried.
        try await ledger.release(callID: "call-1")
        guard case .execute = try await ledger.reserve(callID: "call-1", toolName: "mail") else { Issue.record("released call must be executable again"); return }

        let receipt = ToolEffectReceipt(callID: "call-1", toolName: "mail", output: "sent", recordedAt: Date(timeIntervalSince1970: 100))
        try await ledger.record(receipt)
        guard case .replay(let replayed) = try await ledger.reserve(callID: "call-1", toolName: "mail") else { Issue.record("recorded call must replay"); return }
        #expect(replayed == receipt)
        // Releasing a recorded call does not erase its receipt.
        try await ledger.release(callID: "call-1")
        guard case .replay = try await ledger.reserve(callID: "call-1", toolName: "mail") else { Issue.record("receipt must survive release"); return }

        await #expect(throws: ToolEffectLedgerError.unreservedCall("never-reserved")) {
            try await ledger.record(ToolEffectReceipt(callID: "never-reserved", toolName: "mail", output: "x"))
        }
        await #expect(throws: ToolEffectLedgerError.callIDCollision(callID: "call-1")) {
            _ = try await ledger.reserve(callID: "call-1", toolName: "calendar")
        }
    }
}
