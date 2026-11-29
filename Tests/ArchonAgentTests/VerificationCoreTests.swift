import Testing
import Foundation
@testable import ArchonAgent

private struct VCState: AgentState {
    var count: Int = 0
    var message: String = ""
    var items: [String] = []
    var scores: [String: Int] = [:]
}

private struct VCDoublingNode: AgentNode {
    typealias State = VCState
    let id = "double"
    let description = "doubles the count"
    func execute(state: VCState, context: ExecutionContext) async throws -> NodeResult<VCState> {
        .mutate { $0.count *= 2 }
    }
}

private struct VCLengthReducer: StateReducer {
    typealias State = VCState
    typealias Update = String
    func reduce(state: inout VCState, update: String) { state.count += update.count }
}

private func applyReducer<R: StateReducer>(_ reducer: R, to state: R.State, update: R.Update) -> R.State {
    var copy = state
    reducer.reduce(state: &copy, update: update)
    return copy
}

private func runNode<N: AgentNode>(_ node: N, state: N.State, context: ExecutionContext) async throws -> (String, String, NodeResult<N.State>) {
    (node.id, node.description, try await node.execute(state: state, context: context))
}

@Suite("Verification: ArchonAgent core graph surface")
struct VerificationCoreTests {

    // MARK: - AgentState / AnySendable / DictionaryState

    @Test("AgentState.init() requirement yields the default state through a generic")
    func agentStateDefaultInit() {
        func make<S: AgentState>(_: S.Type) -> S { S() }
        #expect(make(VCState.self) == VCState(count: 0, message: "", items: [], scores: [:]))
        #expect(make(DictionaryState.self).storage.isEmpty)
        #expect(make(EmptyState.self) == EmptyState())
    }

    @Test("AnySendable exposes its value and round-trips every JSON shape")
    func anySendableRoundTrip() throws {
        #expect(AnySendable(42).value as? Int == 42)
        #expect(AnySendable("x").value as? String == "x")

        let json = Data(#"{"b":true,"i":7,"d":1.5,"s":"str","a":[1,"two"],"o":{"k":false}}"#.utf8)
        let decoded = try JSONDecoder().decode([String: AnySendable].self, from: json)
        #expect(decoded["b"]?.value as? Bool == true)
        #expect(decoded["i"]?.value as? Int == 7)
        #expect(decoded["d"]?.value as? Double == 1.5)
        #expect(decoded["s"]?.value as? String == "str")
        let array = try #require(decoded["a"]?.value as? [AnySendable])
        #expect(array.count == 2)
        #expect(array[0].value as? Int == 1)
        #expect(array[1].value as? String == "two")
        let object = try #require(decoded["o"]?.value as? [String: AnySendable])
        #expect(object["k"]?.value as? Bool == false)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let reencoded = try encoder.encode(decoded)
        #expect(String(decoding: reencoded, as: UTF8.self) == #"{"a":[1,"two"],"b":true,"d":1.5,"i":7,"o":{"k":false},"s":"str"}"#)
        #expect(try JSONDecoder().decode([String: AnySendable].self, from: reencoded) == decoded)
    }

    @Test("AnySendable rejects JSON null and encodes arbitrary Codable payloads")
    func anySendableInvalidAndCustom() throws {
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(AnySendable.self, from: Data("null".utf8))
        }
        let wrapped = AnySendable(VCState(count: 3, message: "m", items: ["a"], scores: ["k": 1]))
        let data = try JSONEncoder().encode(wrapped)
        #expect(try JSONDecoder().decode(VCState.self, from: data) == VCState(count: 3, message: "m", items: ["a"], scores: ["k": 1]))
        #expect(AnySendable(1) != AnySendable(2))
        #expect(AnySendable(1) == AnySendable(1))
    }

    @Test("DictionaryState storage initializer, subscript, and Codable round trip")
    func dictionaryStateStorage() throws {
        var state = DictionaryState(storage: ["a": "1"])
        #expect(state.storage == ["a": "1"])
        #expect(state["a"] == "1")
        #expect(state["missing"] == nil)
        state["b"] = "2"
        state["a"] = nil
        #expect(state.storage == ["b": "2"])
        let decoded = try JSONDecoder().decode(DictionaryState.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)
    }

    // MARK: - Nodes

    @Test("ClosureNode defaults description to id and runs each initializer flavor")
    func closureNodeFlavors() async throws {
        let context = ExecutionContext(threadId: "t", runId: "r")
        let full = ClosureNode<VCState>(id: "full") { state, ctx in
            .dictionary(["thread": ctx.threadId, "count": String(state.count)])
        }
        #expect(full.id == "full")
        #expect(full.description == "full")
        guard case .dictionary(let dict) = try await full.execute(state: VCState(count: 4), context: context) else {
            Issue.record("expected dictionary result"); return
        }
        #expect(dict == ["thread": "t", "count": "4"])

        let mutating = ClosureNode<VCState>(id: "mut", description: "Mutator", mutationAction: { state in
            state.count += 10
        })
        #expect(mutating.description == "Mutator")
        guard case .state(let mutated) = try await mutating.execute(state: VCState(count: 1), context: context) else {
            Issue.record("expected state result"); return
        }
        #expect(mutated.count == 11)
    }

    @Test("Custom AgentNode conformance is driven through the protocol and NodeResult.mutate")
    func customAgentNodeProtocol() async throws {
        let (id, description, result) = try await runNode(VCDoublingNode(), state: VCState(count: 21), context: ExecutionContext())
        #expect(id == "double")
        #expect(description == "doubles the count")
        guard case .mutate(let block) = result else { Issue.record("expected mutate result"); return }
        var state = VCState(count: 21)
        block(&state)
        #expect(state.count == 42)

        let builder = GraphBuilder<VCState>()
        builder.addNode(VCDoublingNode())
        builder.setEntryPoint("double")
        builder.addEdge(from: "double", to: EndNode.id)
        #expect(try await builder.compile().invoke(initialState: VCState(count: 5)).count == 10)
    }

    // MARK: - Edges

    @Test("AgentEdge initializers record type and resolve targets")
    func agentEdgeResolution() async throws {
        let context = ExecutionContext(threadId: "thread-9", metadata: ["route": "ctx"])
        let direct = AgentEdge<VCState>(from: "a", to: "b")
        #expect(direct.from == "a")
        #expect(direct.type == .direct(target: "b"))
        #expect(try await direct.resolveNext(state: VCState(), context: context) == "b")

        let conditional = AgentEdge<VCState>(from: "a", condition: { $0.count > 0 ? "pos" : "zero" })
        #expect(conditional.type == .conditional)
        #expect(try await conditional.resolveNext(state: VCState(count: 1), context: context) == "pos")
        #expect(try await conditional.resolveNext(state: VCState(), context: context) == "zero")

        let withContext = AgentEdge<VCState>(from: "a", conditionWithContext: { _, ctx in ctx.metadata["route"] ?? "none" })
        #expect(withContext.type == .conditional)
        #expect(try await withContext.resolveNext(state: VCState(), context: context) == "ctx")

        let branch = AgentEdge<VCState>(from: "router", path: { $0.message }, mapping: ["x": "nodeX"], defaultTarget: "fallback")
        #expect(branch.type == .branch(mapping: ["x": "nodeX"], defaultTarget: "fallback"))
        #expect(branch.type != .branch(mapping: ["x": "nodeX"], defaultTarget: nil))
        #expect(try await branch.resolveNext(state: VCState(message: "x"), context: context) == "nodeX")
        #expect(try await branch.resolveNext(state: VCState(message: "?"), context: context) == "fallback")

        let strict = AgentEdge<VCState>(from: "router", path: { $0.message }, mapping: ["x": "nodeX"])
        await #expect(throws: GraphError.unresolvedBranch(from: "router", key: "nope")) {
            _ = try await strict.resolveNext(state: VCState(message: "nope"), context: context)
        }
    }

    @Test("GraphBuilder conditional edge with context routes on execution metadata")
    func conditionalEdgeWithContext() async throws {
        let builder = GraphBuilder<VCState>()
        builder.addNode("start") { state in state }
        builder.addNode("left", mutationAction: { $0.message = "left" })
        builder.addNode("right", mutationAction: { $0.message = "right" })
        builder.setEntryPoint("start")
        builder.addConditionalEdge(from: "start", conditionWithContext: { _, ctx in ctx.metadata["side"] == "L" ? "left" : "right" })
        builder.addEdge(from: "left", to: EndNode.id)
        builder.addEdge(from: "right", to: EndNode.id)
        let graph = try builder.compile()
        #expect(try await graph.invoke(metadata: ["side": "L"]).message == "left")
        #expect(try await graph.invoke(metadata: ["side": "R"]).message == "right")
    }

    // MARK: - ExecutionContext

    @Test("ExecutionContext stores fields, advances steps, and copies metadata immutably")
    func executionContextLifecycle() {
        let stamp = Date(timeIntervalSince1970: 1_000)
        let context = ExecutionContext(threadId: "t1", runId: "r1", currentNodeId: "n1", stepIndex: 3, timestamp: stamp, metadata: ["a": "1"])
        #expect(context.threadId == "t1")
        #expect(context.runId == "r1")
        #expect(context.currentNodeId == "n1")
        #expect(context.stepIndex == 3)
        #expect(context.timestamp == stamp)
        #expect(context.metadata == ["a": "1"])

        let next = context.advancing(to: "n2")
        #expect(next.currentNodeId == "n2")
        #expect(next.stepIndex == 4)
        #expect(next.threadId == "t1")
        #expect(next.runId == "r1")
        #expect(next.metadata == ["a": "1"])
        #expect(next.timestamp >= stamp)

        let tagged = context.setting(key: "b", value: "2").setting(key: "a", value: "9")
        #expect(tagged.metadata == ["a": "9", "b": "2"])
        #expect(tagged.timestamp == stamp)
        #expect(tagged.stepIndex == 3)
        #expect(context.metadata == ["a": "1"])

        let defaults = ExecutionContext()
        #expect(defaults.currentNodeId == StartNode.id)
        #expect(defaults.stepIndex == 0)
        #expect(defaults.metadata.isEmpty)
        #expect(defaults.threadId != ExecutionContext().threadId)
    }

    @Test("ExecutionContext.emit forwards node id and step to the emitter and is a no-op without one")
    func executionContextEmit() {
        final class Box: @unchecked Sendable {
            let lock = NSLock(); var seen: [(String, Int, String?)] = []
        }
        let box = Box()
        let context = ExecutionContext(currentNodeId: "llm", stepIndex: 2) { node, step, chunk in
            box.lock.lock(); box.seen.append((node, step, chunk.deltaText)); box.lock.unlock()
        }
        context.emit(ModelResponseChunk(deltaText: "hi"))
        context.advancing(to: "next").emit(ModelResponseChunk(deltaText: "there"))
        ExecutionContext().emit(ModelResponseChunk(deltaText: "ignored"))
        #expect(box.seen.count == 2)
        #expect(box.seen.first?.0 == "llm")
        #expect(box.seen.first?.1 == 2)
        #expect(box.seen.first?.2 == "hi")
        #expect(box.seen.last?.0 == "next")
        #expect(box.seen.last?.1 == 3)
    }

    // MARK: - Reducers / dispatcher

    @Test("StateReducer protocol dispatches custom and built-in reducers generically")
    func stateReducerProtocol() {
        #expect(applyReducer(VCLengthReducer(), to: VCState(count: 1), update: "abcd").count == 5)
        #expect(applyReducer(AnyReducer<VCState, Int> { $0.count -= $1 }, to: VCState(count: 5), update: 2).count == 3)
        let appendUpdate: AppendReducer<VCState, String>.Update = ["b", "c"]
        #expect(applyReducer(AppendReducer(keyPath: \VCState.items), to: VCState(items: ["a"]), update: appendUpdate).items == ["a", "b", "c"])
        let overwriteUpdate: OverwriteReducer<VCState, String>.Update = "new"
        #expect(applyReducer(OverwriteReducer(keyPath: \VCState.message), to: VCState(message: "old"), update: overwriteUpdate).message == "new")
        let mergeUpdate: MergeDictionaryReducer<VCState, String, Int>.Update = ["a": 9, "b": 2]
        #expect(applyReducer(MergeDictionaryReducer(keyPath: \VCState.scores), to: VCState(scores: ["a": 1]), update: mergeUpdate).scores == ["a": 9, "b": 2])
        let addUpdate: NumericAddReducer<VCState, Int>.Update = -4
        #expect(applyReducer(NumericAddReducer(keyPath: \VCState.count), to: VCState(count: 4), update: addUpdate).count == 0)
        #expect(applyReducer(AppendReducer(keyPath: \VCState.items), to: VCState(items: ["a"]), update: []).items == ["a"])
    }

    @Test("NodeDispatcher applies every NodeResult kind and ignores unregistered dictionary keys")
    func nodeDispatcherResults() async throws {
        let dispatcher = NodeDispatcher<VCState>()
        await dispatcher.registerReducer(forKey: "msg") { state, value in state.message = value }
        let context = ExecutionContext()
        let start = VCState(count: 1)

        let (full, duration) = try await dispatcher.dispatch(node: ClosureNode<VCState>(id: "s") { _, _ in .state(VCState(count: 99)) }, state: start, context: context)
        #expect(full.count == 99)
        #expect(duration >= 0)
        let (mutated, _) = try await dispatcher.dispatch(node: VCDoublingNode(), state: VCState(count: 8), context: context)
        #expect(mutated.count == 16)
        let (reduced, _) = try await dispatcher.dispatch(node: ClosureNode<VCState>(id: "d") { _, _ in .dictionary(["msg": "hello", "unknown": "dropped"]) }, state: start, context: context)
        #expect(reduced == VCState(count: 1, message: "hello"))
        let (same, _) = try await dispatcher.dispatch(node: ClosureNode<VCState>(id: "u") { _, _ in .unchanged }, state: start, context: context)
        #expect(same == start)

        struct Boom: Error {}
        await #expect(throws: Boom.self) {
            _ = try await dispatcher.dispatch(node: ClosureNode<VCState>(id: "x") { _, _ in throw Boom() }, state: start, context: context)
        }
    }

    // MARK: - Graph

    @Test("Graph designated initializer exposes configuration and executes with a custom dispatcher")
    func graphDesignatedInit() async throws {
        let dispatcher = NodeDispatcher<VCState>()
        await dispatcher.registerReducer(forKey: "note") { state, value in state.message = value }
        let checkpointer = InMemoryCheckpointer()
        let nodes: [String: any AgentNode<VCState>] = [
            "emit": ClosureNode<VCState>(id: "emit") { _, _ in .dictionary(["note": "from-dispatcher"]) }
        ]
        let graph = Graph<VCState>(
            entryPoint: "emit",
            nodes: nodes,
            edges: ["emit": AgentEdge(from: "emit", to: EndNode.id)],
            maxRecursionDepth: 7,
            checkpointer: checkpointer,
            dispatcher: dispatcher
        )
        #expect(graph.entryPoint == "emit")
        #expect(graph.maxRecursionDepth == 7)
        #expect(graph.checkpointer != nil)
        #expect(try await graph.invoke(threadId: "designated").message == "from-dispatcher")
        #expect(try await checkpointer.getHistory(threadId: "designated").isEmpty == false)

        let bare = Graph<VCState>(entryPoint: "missing", nodes: [:], edges: [:])
        #expect(bare.maxRecursionDepth == 50)
        #expect(bare.checkpointer == nil)
        await #expect(throws: GraphError.nodeNotFound(nodeId: "missing")) {
            _ = try await bare.invoke()
        }
    }

    @Test("Graph stream reports edge evaluation and checkpoint events in order")
    func graphStreamEdgeAndCheckpointEvents() async throws {
        let checkpointer = InMemoryCheckpointer()
        let builder = GraphBuilder<VCState>()
        builder.addNode("one", mutationAction: { $0.count += 1 })
        builder.addNode("two", mutationAction: { $0.count += 1 })
        builder.setEntryPoint("one")
        builder.addEdge(from: "one", to: "two")
        builder.addEdge(from: "two", to: EndNode.id)
        let graph = try builder.compile(checkpointer: checkpointer)

        var edges: [String] = []
        var checkpointNodes: [String] = []
        var checkpointIds: [String] = []
        var completedSteps: Int?
        for try await event in graph.stream(threadId: "events") {
            switch event {
            case .edgeEvaluated(let from, let to): edges.append("\(from)->\(to)")
            case .checkpointSaved(let checkpointId, let nodeId):
                checkpointIds.append(checkpointId); checkpointNodes.append(nodeId)
            case .completed(let state, let steps):
                #expect(state.count == 2); completedSteps = steps
            default: break
            }
        }
        #expect(edges == ["one->two", "two->\(EndNode.id)"])
        #expect(checkpointNodes.contains("one"))
        #expect(checkpointNodes.contains("two"))
        #expect(completedSteps == 2)
        let stored = try await checkpointer.getHistory(threadId: "events").map(\.checkpointId)
        #expect(Set(checkpointIds).isSubset(of: Set(stored)))
        #expect(Set(checkpointIds).count == checkpointIds.count)
    }

    @Test("resumeStream pinned to a checkpoint id resumes when fresh and fails closed when stale")
    func resumeStreamPinned() async throws {
        let checkpointer = InMemoryCheckpointer()
        let builder = GraphBuilder<VCState>()
        builder.addNode("gate") { (state: VCState, _: ExecutionContext) async throws -> NodeResult<VCState> in
            if state.count == 0 { throw GraphInterrupt.approvalRequired(message: "approve?") }
            return .unchanged
        }
        builder.addNode("finish", mutationAction: { $0.message = "done" })
        builder.setEntryPoint("gate")
        builder.addEdge(from: "gate", to: "finish")
        builder.addEdge(from: "finish", to: EndNode.id)
        let graph = try builder.compile(checkpointer: checkpointer)

        await #expect(throws: GraphError.interrupted(message: "approve?", threadId: "pin")) {
            _ = try await graph.invoke(threadId: "pin")
        }
        let latest = try #require(try await checkpointer.getLatest(threadId: "pin", as: VCState.self))
        #expect(latest.isInterrupted)

        await #expect(throws: GraphError.staleCheckpoint(expected: "not-the-latest", latest: latest.checkpointId)) {
            _ = try await graph.resumeStream(threadId: "pin", fromCheckpointId: "not-the-latest")
        }
        await #expect(throws: GraphError.graphHalted(reason: "No checkpoint found for thread 'absent'.")) {
            _ = try await graph.resumeStream(threadId: "absent", fromCheckpointId: latest.checkpointId)
        }

        let stream = try await graph.resumeStream(threadId: "pin", fromCheckpointId: latest.checkpointId, with: VCState(count: 1), approval: true)
        var final: VCState?
        for try await event in stream {
            if case .completed(let state, _) = event { final = state }
        }
        #expect(final?.message == "done")
        #expect(final?.count == 1)

        let uncheckpointed = try builder.compile()
        await #expect(throws: GraphError.graphHalted(reason: "Cannot resume graph without an active checkpointer.")) {
            _ = try await uncheckpointed.resumeStream(threadId: "pin", fromCheckpointId: latest.checkpointId)
        }
    }

    // MARK: - Interrupts

    @Test("GraphInterrupt factories, Codable round trip, and ResumePayload defaults")
    func interruptValues() throws {
        let approval = GraphInterrupt.approvalRequired(message: "delete?", actionName: "rm", payload: ["path": "/tmp/x"])
        #expect(approval.message == "delete?")
        #expect(approval.actionName == "rm")
        #expect(approval.payload == ["path": "/tmp/x"])
        #expect(approval.isApprovalRequired)
        let clarification = GraphInterrupt.clarification(question: "which?")
        #expect(clarification.actionName == nil)
        #expect(clarification.payload.isEmpty)
        #expect(clarification.isApprovalRequired == false)
        #expect(try JSONDecoder().decode(GraphInterrupt.self, from: JSONEncoder().encode(approval)) == approval)

        let defaults = ResumePayload<VCState>()
        #expect(defaults.isApproved)
        #expect(defaults.updatedState == nil)
        #expect(defaults.feedback == nil)
        let rejected = ResumePayload(isApproved: false, updatedState: VCState(count: 2), feedback: "no")
        #expect(rejected.isApproved == false)
        #expect(rejected.updatedState?.count == 2)
        #expect(rejected.feedback == "no")
    }

    @Test("InterruptManager isolates threads and survives concurrent registration")
    func interruptManagerConcurrency() async {
        let manager = InterruptManager()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<50 {
                group.addTask { await manager.register(threadId: "t\(index)", interrupt: .clarification(question: "q\(index)")) }
            }
        }
        for index in 0..<50 {
            #expect(await manager.getPending(threadId: "t\(index)")?.message == "q\(index)")
        }
        await manager.clear(threadId: "t7")
        #expect(await manager.getPending(threadId: "t7") == nil)
        #expect(await manager.getPending(threadId: "t8") != nil)
        await manager.clear(threadId: "never-registered")
        #expect(await manager.getPending(threadId: "never-registered") == nil)
    }

    @Test("GraphError descriptions name the failing node, limit, and reason")
    func graphErrorDescriptions() {
        #expect(GraphError.nodeNotFound(nodeId: "n").errorDescription == "Graph node 'n' was not found in the compiled graph.")
        #expect(GraphError.entryPointNotSet.errorDescription?.contains("setEntryPoint") == true)
        #expect(GraphError.recursionLimitExceeded(limit: 3, currentNodeId: "loop").errorDescription?.contains("limit of 3 steps at node 'loop'") == true)
        #expect(GraphError.missingCondition(nodeId: "c").errorDescription?.contains("'c'") == true)
        #expect(GraphError.unresolvedBranch(from: "r", key: "k").errorDescription?.contains("key 'k'") == true)
        #expect(GraphError.invalidGraph(["a.", "b."]).errorDescription == "The graph is invalid: a. b.")
        #expect(GraphError.graphHalted(reason: "why").errorDescription == "Graph execution halted: why")
        #expect(GraphError.interrupted(message: "m", threadId: "t").errorDescription == "Graph execution interrupted on thread 't': m")
        #expect(GraphError.stateDeserializationFailed("bad").errorDescription?.hasSuffix("bad") == true)
        #expect(GraphError.staleCheckpoint(expected: "e", latest: "l").errorDescription?.contains("'e' is stale") == true)
        #expect(GraphError.zeroCloudViolation("x").errorDescription == "ZeroCloudMode Violation: Network request blocked: x")
        #expect(GraphError.toolExecutionFailed(toolName: "calc", errorDescription: "div0").errorDescription == "Tool 'calc' execution failed: div0")
    }
}
