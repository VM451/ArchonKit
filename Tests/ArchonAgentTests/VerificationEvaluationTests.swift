import Testing
import Foundation
@testable import ArchonAgent

private struct VEState: AgentState {
    var answer: String = ""
    var hops: Int = 0
}

/// External I/O mock: the judge LLM. Returns a scripted verdict and records the prompt it was given.
private final class VEJudge: LLMProvider, @unchecked Sendable {
    let id = "ve.judge"
    let capabilities = ModelCapabilities.cloudStandard
    private let verdict: Result<String, GraphError>
    private let lock = NSLock()
    private var prompts: [[ChatMessage]] = []

    init(_ verdict: Result<String, GraphError>) { self.verdict = verdict }
    var seenPrompts: [[ChatMessage]] { lock.withLock { prompts } }

    func generate(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) async throws -> ModelResponse {
        lock.withLock { prompts.append(prompt) }
        return ModelResponse(text: try verdict.get(), toolCalls: [], finishReason: "stop")
    }

    func stream(prompt: [ChatMessage], tools: [ToolDefinition], options: GenerationOptions) -> AsyncThrowingStream<ModelResponseChunk, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private struct VEThrowingMetric: EvalMetric {
    typealias State = VEState
    let name = "Throwing"
    func evaluate(scenario: EvalScenario<VEState>, finalState: VEState, trace: RunTrace) async throws -> EvalScore {
        throw GraphError.graphHalted(reason: "metric exploded")
    }
}

private func veGraph(answer: String, delay: Duration? = nil, fail: Bool = false) throws -> Graph<VEState> {
    let builder = GraphBuilder<VEState>()
    builder.addNode("answer") { state in
        if let delay { try await Task.sleep(for: delay) }
        if fail { throw GraphError.graphHalted(reason: "node failed") }
        var next = state
        next.answer = answer
        next.hops += 1
        return next
    }
    builder.setEntryPoint("answer")
    builder.addEdge(from: "answer", to: EndNode.id)
    return try builder.compile()
}

private func veTrace(tools: [String] = [], duration: TimeInterval? = nil, cost: Double = 0, tokens: Int = 0) -> RunTrace {
    RunTrace(threadId: "t", runId: "r", entryPoint: "e", totalDuration: duration,
             spans: tools.map { TraceSpan(name: $0, kind: .tool) } + [TraceSpan(name: "llm-call", kind: .llm)],
             totalTokens: TokenUsage(promptTokens: tokens, completionTokens: 0, totalTokens: tokens), totalCostUSD: cost)
}

@Suite("Verification: evaluation harness, metrics, and A/B experiments")
struct VerificationEvaluationTests {

    @Test("EvalScore clamps to 0...1 and factories set pass/fail")
    func evalScore() throws {
        #expect(EvalScore(metricName: "m", score: 1.7, isPassing: true).score == 1.0)
        #expect(EvalScore(metricName: "m", score: -3, isPassing: false).score == 0.0)
        #expect(EvalScore(metricName: "m", score: 0.4, isPassing: true).reason == "")
        let pass = EvalScore.pass(metric: "m")
        #expect(pass == EvalScore(metricName: "m", score: 1.0, isPassing: true, reason: "Passed"))
        let fail = EvalScore.fail(metric: "m", reason: "why")
        #expect(fail == EvalScore(metricName: "m", score: 0.0, isPassing: false, reason: "why"))
        #expect(EvalScore.fail(metric: "m", score: 0.5, reason: "partial").score == 0.5)
        #expect(try JSONDecoder().decode(EvalScore.self, from: JSONEncoder().encode(fail)) == fail)
    }

    @Test("EvalScenario stores every field and EvalDataset filters by tag")
    func scenarioAndDataset() {
        let scenario = EvalScenario(id: "s1", name: "n", description: "d", inputState: VEState(answer: "in"),
                                    expectedOutputSubstrings: ["a"], expectedToolCalls: ["t"], prohibitedToolCalls: ["p"],
                                    rubricCriteria: "r", maxCostBudgetUSD: 1.5, maxLatencySeconds: 2.5, tags: ["smoke"], metadata: ["k": "v"])
        #expect(scenario.id == "s1")
        #expect(scenario.name == "n")
        #expect(scenario.description == "d")
        #expect(scenario.inputState == VEState(answer: "in"))
        #expect(scenario.expectedOutputSubstrings == ["a"])
        #expect(scenario.expectedToolCalls == ["t"])
        #expect(scenario.prohibitedToolCalls == ["p"])
        #expect(scenario.rubricCriteria == "r")
        #expect(scenario.maxCostBudgetUSD == 1.5)
        #expect(scenario.maxLatencySeconds == 2.5)
        #expect(scenario.tags == ["smoke"])
        #expect(scenario.metadata == ["k": "v"])

        let plain = EvalScenario(name: "plain", inputState: VEState())
        #expect(plain.description.isEmpty && plain.tags.isEmpty && plain.metadata.isEmpty)
        #expect(plain.rubricCriteria == nil && plain.maxCostBudgetUSD == nil && plain.maxLatencySeconds == nil)
        #expect(plain.id != EvalScenario(name: "plain", inputState: VEState()).id)

        let dataset = EvalDataset(name: "ds", scenarios: [scenario, plain])
        #expect(dataset.name == "ds")
        #expect(dataset.scenarios.map(\.name) == ["n", "plain"])
        let smoke = dataset.filtered(byTag: "smoke")
        #expect(smoke.name == "ds [smoke]")
        #expect(smoke.scenarios.map(\.id) == ["s1"])
        #expect(dataset.filtered(byTag: "absent").scenarios.isEmpty)
    }

    @Test("ContainsEvaluator scores the matched fraction case-insensitively")
    func containsEvaluator() async throws {
        let metric = ContainsEvaluator<VEState>()
        #expect(metric.name == "ContainsSubstring")
        let state = VEState(answer: "Paris is the capital")
        let none = try await metric.evaluate(scenario: EvalScenario(name: "s", inputState: VEState()), finalState: state, trace: veTrace())
        #expect(none == .pass(metric: "ContainsSubstring", reason: "No substrings specified."))
        let all = try await metric.evaluate(scenario: EvalScenario(name: "s", inputState: VEState(), expectedOutputSubstrings: ["PARIS", "capital"]), finalState: state, trace: veTrace())
        #expect(all == .pass(metric: "ContainsSubstring", reason: "All 2 expected substrings matched."))
        let partial = try await metric.evaluate(scenario: EvalScenario(name: "s", inputState: VEState(), expectedOutputSubstrings: ["paris", "berlin", "rome", "capital"]), finalState: state, trace: veTrace())
        #expect(partial == .fail(metric: "ContainsSubstring", score: 0.5, reason: "Missing substrings: [berlin, rome]"))
    }

    @Test("ToolCallSequenceEvaluator fails on prohibited tools first and scores missing expected tools")
    func toolCallSequenceEvaluator() async throws {
        let metric = ToolCallSequenceEvaluator<VEState>()
        #expect(metric.name == "ToolCallSequence")
        let trace = veTrace(tools: ["search", "read"])
        func run(expected: [String] = [], prohibited: [String] = []) async throws -> EvalScore {
            try await metric.evaluate(scenario: EvalScenario(name: "s", inputState: VEState(), expectedToolCalls: expected, prohibitedToolCalls: prohibited), finalState: VEState(), trace: trace)
        }
        #expect(try await run() == .pass(metric: "ToolCallSequence", reason: "No expected tool calls specified."))
        #expect(try await run(expected: ["search", "read"]) == .pass(metric: "ToolCallSequence", reason: "All expected tools invoked: [search, read]"))
        #expect(try await run(expected: ["search", "write"]) == .fail(metric: "ToolCallSequence", score: 0.5, reason: "Missing expected tool calls: [write]"))
        #expect(try await run(expected: ["search"], prohibited: ["read"]) == .fail(metric: "ToolCallSequence", score: 0, reason: "Prohibited tool 'read' was invoked."))
        // Non-tool spans with a prohibited name must not count as tool invocations.
        #expect(try await run(prohibited: ["llm-call"]).isPassing)
    }

    @Test("LatencyEvaluator and CostBudgetEvaluator treat the threshold as inclusive")
    func latencyAndCostEvaluators() async throws {
        let latency = LatencyEvaluator<VEState>()
        let cost = CostBudgetEvaluator<VEState>()
        #expect(latency.name == "LatencySLA")
        #expect(cost.name == "CostBudget")
        let open = EvalScenario(name: "s", inputState: VEState())
        let bounded = EvalScenario(name: "s", inputState: VEState(), maxCostBudgetUSD: 0.5, maxLatencySeconds: 2)

        #expect(try await latency.evaluate(scenario: open, finalState: VEState(), trace: veTrace(duration: 99)) == .pass(metric: "LatencySLA", reason: "No latency threshold specified."))
        #expect(try await latency.evaluate(scenario: bounded, finalState: VEState(), trace: veTrace(duration: 2)) == .pass(metric: "LatencySLA", reason: "Duration 2.000s <= SLA 2.0s."))
        #expect(try await latency.evaluate(scenario: bounded, finalState: VEState(), trace: veTrace(duration: 2.5)) == .fail(metric: "LatencySLA", reason: "Duration 2.500s exceeded SLA limit 2.0s."))
        #expect(try await latency.evaluate(scenario: bounded, finalState: VEState(), trace: veTrace(duration: nil)).isPassing)

        #expect(try await cost.evaluate(scenario: open, finalState: VEState(), trace: veTrace(cost: 99)) == .pass(metric: "CostBudget", reason: "No cost budget specified."))
        #expect(try await cost.evaluate(scenario: bounded, finalState: VEState(), trace: veTrace(cost: 0.5)) == .pass(metric: "CostBudget", reason: "Cost $0.50000 <= Budget $0.50000."))
        #expect(try await cost.evaluate(scenario: bounded, finalState: VEState(), trace: veTrace(cost: 0.75)) == .fail(metric: "CostBudget", reason: "Cost $0.75000 exceeded Budget $0.50000."))
    }

    @Test("ToolOrderEvaluator requires an ordered subsequence and TokenBudgetEvaluator clamps negative budgets")
    func toolOrderAndTokenBudget() async throws {
        let scenario = EvalScenario(name: "s", inputState: VEState())
        let trace = veTrace(tools: ["a", "x", "b", "c"], tokens: 100)
        let ordered = ToolOrderEvaluator<VEState>(expectedOrder: ["a", "b", "c"])
        #expect(ordered.name == "ToolOrder")
        #expect(ordered.expectedOrder == ["a", "b", "c"])
        #expect(try await ordered.evaluate(scenario: scenario, finalState: VEState(), trace: trace) == .pass(metric: "ToolOrder", reason: "Tool order matched: [a, b, c]"))
        #expect(try await ToolOrderEvaluator<VEState>(expectedOrder: ["b", "a"]).evaluate(scenario: scenario, finalState: VEState(), trace: trace)
                == .fail(metric: "ToolOrder", score: 0.5, reason: "Tool order violated at 'a'. Invoked: [a, x, b, c]"))
        // Boundary: the last expected tool is searched for after the final invoked tool was consumed.
        #expect(try await ToolOrderEvaluator<VEState>(expectedOrder: ["c", "c"]).evaluate(scenario: scenario, finalState: VEState(), trace: trace).score == 0.5)
        #expect(try await ToolOrderEvaluator<VEState>(expectedOrder: []).evaluate(scenario: scenario, finalState: VEState(), trace: trace) == .pass(metric: "ToolOrder", reason: "No tool order specified."))
        #expect(try await ToolOrderEvaluator<VEState>(expectedOrder: ["a"]).evaluate(scenario: scenario, finalState: VEState(), trace: veTrace()).isPassing == false)

        let budget = TokenBudgetEvaluator<VEState>(maxTokens: 100)
        #expect(budget.name == "TokenBudget")
        #expect(budget.maxTokens == 100)
        #expect(try await budget.evaluate(scenario: scenario, finalState: VEState(), trace: trace) == .pass(metric: "TokenBudget", reason: "Tokens 100 <= budget 100."))
        #expect(try await TokenBudgetEvaluator<VEState>(maxTokens: 99).evaluate(scenario: scenario, finalState: VEState(), trace: trace) == .fail(metric: "TokenBudget", reason: "Tokens 100 exceeded budget 99."))
        #expect(TokenBudgetEvaluator<VEState>(maxTokens: -5).maxTokens == 0)
    }

    @Test("LLMAsJudgeEvaluator parses SCORE, applies the 0.7 pass bar, and sends rubric plus state to the judge")
    func llmAsJudge() async throws {
        let rubricScenario = EvalScenario(name: "capital", inputState: VEState(), rubricCriteria: "Must name Paris")
        let state = VEState(answer: "Paris")

        let good = VEJudge(.success("SCORE: 0.9\nREASON: correct"))
        let goodMetric = LLMAsJudgeEvaluator<VEState>(judgeProvider: good)
        #expect(goodMetric.name == "LLMAsJudge")
        #expect(goodMetric.judgeProvider.id == "ve.judge")
        let goodScore = try await goodMetric.evaluate(scenario: rubricScenario, finalState: state, trace: veTrace(tools: ["search"]))
        #expect(goodScore == EvalScore(metricName: "LLMAsJudge", score: 0.9, isPassing: true, reason: "SCORE: 0.9\nREASON: correct"))
        let prompt = try #require(good.seenPrompts.first)
        #expect(prompt.count == 2)
        #expect(prompt[0].role == .system)
        #expect(prompt[1].content.contains("Scenario: capital"))
        #expect(prompt[1].content.contains("Rubric: Must name Paris"))
        #expect(prompt[1].content.contains(#""answer":"Paris""#))
        #expect(prompt[1].content.contains("search (tool) -> llm-call (llm)"))

        let bar = try await LLMAsJudgeEvaluator<VEState>(judgeProvider: VEJudge(.success("SCORE: 0.7"))).evaluate(scenario: rubricScenario, finalState: state, trace: veTrace())
        #expect(bar.isPassing && bar.score == 0.7)
        let low = try await LLMAsJudgeEvaluator<VEState>(judgeProvider: VEJudge(.success("SCORE: 0.69 REASON: weak"))).evaluate(scenario: rubricScenario, finalState: state, trace: veTrace())
        #expect(low.isPassing == false && low.score == 0.69)

        for text in ["REASON: no score", "SCORE: not-a-number", "SCORE: 1.01", "SCORE: -0.1"] {
            let invalid = try await LLMAsJudgeEvaluator<VEState>(judgeProvider: VEJudge(.success(text))).evaluate(scenario: rubricScenario, finalState: state, trace: veTrace())
            #expect(invalid == EvalScore(metricName: "LLMAsJudge", score: 0, isPassing: false, reason: text))
        }

        // Without a rubric the judge must not be consulted at all.
        let unused = VEJudge(.success("SCORE: 0.0"))
        for scenario in [EvalScenario(name: "s", inputState: VEState()), EvalScenario(name: "s", inputState: VEState(), rubricCriteria: "")] {
            #expect(try await LLMAsJudgeEvaluator<VEState>(judgeProvider: unused).evaluate(scenario: scenario, finalState: state, trace: veTrace()) == .pass(metric: "LLMAsJudge", reason: "No rubric criteria provided."))
        }
        #expect(unused.seenPrompts.isEmpty)

        await #expect(throws: GraphError.graphHalted(reason: "judge down")) {
            _ = try await LLMAsJudgeEvaluator<VEState>(judgeProvider: VEJudge(.failure(.graphHalted(reason: "judge down")))).evaluate(scenario: rubricScenario, finalState: state, trace: veTrace())
        }
    }

    @Test("AgentEvalRunner runs a real graph over a dataset and EvalReport aggregates results")
    func runnerAndReport() async throws {
        let dataset = EvalDataset(name: "geo", scenarios: [
            EvalScenario(id: "ok", name: "match", inputState: VEState(), expectedOutputSubstrings: ["paris"]),
            EvalScenario(id: "bad", name: "mismatch", inputState: VEState(), expectedOutputSubstrings: ["berlin"])
        ])
        let runner = AgentEvalRunner<VEState>()
        #expect(runner.metrics.map(\.name) == ["ContainsSubstring", "ToolCallSequence", "LatencySLA", "CostBudget"])
        let report = try await runner.run(graph: try veGraph(answer: "Paris"), dataset: dataset)

        #expect(report.datasetName == "geo")
        #expect(report.totalScenarios == 2)
        #expect(report.passedScenarios == 1)
        #expect(report.passRatePercentage == 50)
        #expect(report.averageScore == 7.0 / 8.0)
        #expect(report.totalTokens == TokenUsage())
        #expect(report.totalCostUSD == 0)
        #expect(report.averageDuration >= 0)
        #expect(abs(report.timestamp.timeIntervalSinceNow) < 60)

        let first = report.scenarioResults[0]
        #expect(first.scenarioId == "ok")
        #expect(first.scenarioName == "match")
        #expect(first.finalState == VEState(answer: "Paris", hops: 1))
        #expect(first.isPassing)
        #expect(first.trace.threadId == "eval-ok")
        #expect(first.trace.status == .completed)
        #expect(first.trace.spans.map(\.kind) == [.graph])
        #expect(first.duration == first.trace.totalDuration)
        #expect(first.costUSD == 0)
        #expect(report.scenarioResults[1].isPassing == false)

        let summary = report.formattedSummary()
        #expect(summary.contains("ARCHON AGENT EVALUATION REPORT: geo"))
        #expect(summary.contains("Pass Rate: 50.0% (1/2) | Avg Score: 0.88"))
        #expect(summary.contains("❌ FAIL | [mismatch]"))
        #expect(summary.contains("   - ContainsSubstring: FAIL (score: 0.00) Missing substrings: [berlin]"))

        let json = try JSONSerialization.jsonObject(with: report.jsonData()) as? [String: Any]
        #expect(json?["datasetName"] as? String == "geo")
        #expect(json?["passedScenarios"] as? Int == 1)
        // jsonData orders scenarios by id for stable output.
        #expect((json?["scenarioResults"] as? [[String: Any]])?.compactMap { $0["scenarioId"] as? String } == ["bad", "ok"])

        let empty = EvalReport<VEState>(datasetName: "none", scenarioResults: [])
        #expect(empty.totalScenarios == 0 && empty.passRatePercentage == 0 && empty.averageScore == 0 && empty.averageDuration == 0)

        let manual = ScenarioEvalResult(scenarioId: "m", scenarioName: "manual", finalState: VEState(),
                                        trace: veTrace(duration: 1.25, cost: 0.2, tokens: 9), scores: [.pass(metric: "a"), .fail(metric: "b", reason: "x")])
        #expect(manual.isPassing == false)
        #expect(manual.duration == 1.25)
        #expect(manual.costUSD == 0.2)
        let manualReport = EvalReport(datasetName: "m", scenarioResults: [manual])
        #expect(manualReport.totalTokens.totalTokens == 9)
        #expect(manualReport.totalCostUSD == 0.2)
        #expect(manualReport.averageDuration == 1.25)
        #expect(manualReport.averageScore == 0.5)
    }

    @Test("AgentEvalRunner records graph failures and metric errors as failing scores instead of throwing")
    func runnerFailurePaths() async throws {
        let dataset = EvalDataset(name: "f", scenarios: [EvalScenario(id: "s", name: "s", inputState: VEState(answer: "seed"))])
        let report = try await AgentEvalRunner<VEState>(metrics: [VEThrowingMetric(), ContainsEvaluator()]).run(graph: try veGraph(answer: "x", fail: true), dataset: dataset)
        let result = report.scenarioResults[0]
        #expect(result.finalState == VEState(answer: "seed"), "a failed graph leaves the scenario input as final state")
        #expect(result.trace.status == .failed)
        #expect(result.trace.spans.first?.status == .failed)
        #expect(result.trace.spans.first?.errorMessage?.isEmpty == false)
        #expect(result.scores[0].metricName == "Throwing")
        #expect(result.scores[0].isPassing == false)
        #expect(result.scores[0].reason.hasPrefix("Evaluation error: "))
        #expect(result.scores[1].isPassing)
        #expect(report.passedScenarios == 0)
    }

    @Test("EvalRunOptions: timeout produces a ScenarioTimeout failure, failFast stops early, seed ordering is deterministic")
    func runOptions() async throws {
        let defaults = EvalRunOptions()
        #expect(defaults.perScenarioTimeout == nil && defaults.failFast == false && defaults.seed == nil)
        let custom = EvalRunOptions(perScenarioTimeout: .milliseconds(50), failFast: true, seed: 7)
        #expect(custom.perScenarioTimeout == .milliseconds(50) && custom.failFast && custom.seed == 7)
        #expect(EvalRunError.scenarioTimeout(scenarioId: "s").errorDescription == "Evaluation scenario timed out: s")

        let scenarios = (0..<8).map { EvalScenario(id: "s\($0)", name: "n\($0)", inputState: VEState(), expectedOutputSubstrings: ["paris"]) }
        let dataset = EvalDataset(name: "d", scenarios: scenarios)
        let runner = AgentEvalRunner<VEState>(metrics: [ContainsEvaluator()])

        let slow = try await runner.run(graph: try veGraph(answer: "Paris", delay: .seconds(5)), dataset: dataset, options: custom)
        #expect(slow.scenarioResults.count == 1, "failFast stops after the first failing scenario")
        #expect(slow.scenarioResults[0].scores.first == .fail(metric: "ScenarioTimeout", reason: "Evaluation scenario timed out: \(slow.scenarioResults[0].scenarioId)"))
        #expect(slow.scenarioResults[0].trace.status == .failed)

        let fast = try await runner.run(graph: try veGraph(answer: "Paris"), dataset: dataset, options: EvalRunOptions(perScenarioTimeout: .seconds(30), failFast: true))
        #expect(fast.scenarioResults.map(\.scenarioId) == scenarios.map(\.id), "no seed keeps dataset order")
        #expect(fast.passedScenarios == 8)

        let ids = scenarios.map(\.id)
        let seeded = AgentEvalRunner<VEState>.orderedScenarios(scenarios, seed: 42).map(\.id)
        #expect(seeded == AgentEvalRunner<VEState>.orderedScenarios(scenarios, seed: 42).map(\.id))
        #expect(seeded.sorted() == ids.sorted())
        #expect(seeded != ids)
        #expect(AgentEvalRunner<VEState>.orderedScenarios(scenarios, seed: nil).map(\.id) == ids)
        #expect(AgentEvalRunner<VEState>.orderedScenarios([], seed: 1).isEmpty)
        let seededRun = try await runner.run(graph: try veGraph(answer: "Paris"), dataset: dataset, options: EvalRunOptions(seed: 42))
        #expect(seededRun.scenarioResults.map(\.scenarioId) == seeded)
    }

    @Test("A cancelled evaluation run throws CancellationError before starting the next scenario")
    func runCancellation() async throws {
        let dataset = EvalDataset(name: "d", scenarios: [EvalScenario(name: "s", inputState: VEState())])
        let graph = try veGraph(answer: "x")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await AgentEvalRunner<VEState>().run(graph: graph, dataset: dataset, options: EvalRunOptions())
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test("AgentABExperiment compares two real graphs and picks the higher-scoring variant")
    func abExperiment() async throws {
        let dataset = EvalDataset(name: "geo", scenarios: [
            EvalScenario(id: "1", name: "one", inputState: VEState(), expectedOutputSubstrings: ["paris"]),
            EvalScenario(id: "2", name: "two", inputState: VEState(), expectedOutputSubstrings: ["paris"])
        ])
        let experiment = AgentABExperiment<VEState>(name: "exp", variantAName: "wrong", variantBName: "right", runner: AgentEvalRunner(metrics: [ContainsEvaluator()]))
        #expect(experiment.name == "exp")
        #expect(experiment.variantAName == "wrong")
        #expect(experiment.variantBName == "right")
        #expect(experiment.runner.metrics.count == 1)
        let defaults = AgentABExperiment<VEState>(name: "d")
        #expect(defaults.variantAName == "Variant A" && defaults.variantBName == "Variant B")
        #expect(defaults.runner.metrics.count == 4)

        let comparison = try await experiment.compare(graphA: try veGraph(answer: "Berlin"), graphB: try veGraph(answer: "Paris"), dataset: dataset)
        #expect(comparison.experimentName == "exp")
        #expect(comparison.variantAName == "wrong")
        #expect(comparison.variantBName == "right")
        #expect(comparison.winningVariant == "right")
        #expect(comparison.winRateA == 0)
        #expect(comparison.winRateB == 100)
        #expect(comparison.reportA.passedScenarios == 0)
        #expect(comparison.reportB.passedScenarios == 2)
        let text = comparison.formattedReport()
        #expect(text.contains("A/B EXPERIMENT REPORT: exp"))
        #expect(text.contains("Winner: 🏆 right"))
        #expect(text.contains("Head-to-Head Win Rate     | 0.0%                  | 100.0%"))
    }

    @Test("ABExperimentComparison computes deltas, tie-breaks on latency, and tolerates unequal or empty reports")
    func abComparisonMath() {
        func report(_ name: String, score: Double, duration: TimeInterval, cost: Double, count: Int = 1) -> EvalReport<VEState> {
            EvalReport(datasetName: name, scenarioResults: (0..<count).map {
                ScenarioEvalResult(scenarioId: "\($0)", scenarioName: "s", finalState: VEState(), trace: veTrace(duration: duration, cost: cost),
                                   scores: [EvalScore(metricName: "m", score: score, isPassing: score >= 0.5)])
            })
        }
        let delta = ABExperimentComparison(experimentName: "e", variantAName: "A", variantBName: "B",
                                           reportA: report("a", score: 0.8, duration: 2, cost: 1), reportB: report("b", score: 0.8, duration: 3, cost: 0.5))
        #expect(delta.latencyDeltaPercent == 50)
        #expect(delta.costDeltaPercent == -50)
        #expect(delta.winRateA == 0 && delta.winRateB == 0, "equal scores are a draw for both variants")
        #expect(delta.winningVariant == "A", "equal quality falls back to the faster variant")
        let slowerA = ABExperimentComparison(experimentName: "e", variantAName: "A", variantBName: "B",
                                             reportA: report("a", score: 0.8, duration: 3, cost: 1), reportB: report("b", score: 0.8, duration: 2, cost: 1))
        #expect(slowerA.winningVariant == "B")

        let uneven = ABExperimentComparison(experimentName: "e", variantAName: "A", variantBName: "B",
                                            reportA: report("a", score: 1, duration: 1, cost: 1, count: 3), reportB: report("b", score: 0, duration: 1, cost: 1, count: 1))
        #expect(uneven.winRateA == 100, "win rate is computed over the paired prefix only")
        #expect(uneven.winningVariant == "A")

        let empty = ABExperimentComparison(experimentName: "e", variantAName: "A", variantBName: "B",
                                           reportA: report("a", score: 0, duration: 0, cost: 0, count: 0), reportB: report("b", score: 0, duration: 0, cost: 0, count: 0))
        #expect(empty.winRateA == 0 && empty.winRateB == 0)
        #expect(empty.latencyDeltaPercent.isFinite && empty.costDeltaPercent.isFinite)
        #expect(empty.winningVariant == "A")
    }
}
