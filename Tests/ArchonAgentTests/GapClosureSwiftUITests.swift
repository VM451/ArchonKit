import Foundation
import SwiftUI
import Testing

@testable import ArchonAgent

private struct GCViewState: AgentState {
    var count = 0
}

@Suite("Gap closure: SwiftUI agent views")
struct GapClosureSwiftUITests {

    @MainActor
    @Test("InterruptApprovalBanner and TimeTravelInspectorView keep their inputs, wire their callbacks, and render")
    func approvalBannerAndInspector() throws {
        let interrupt = GraphInterrupt(message: "Send the email?", actionName: "mail.send")
        var approved = 0, rejected = 0
        let banner = InterruptApprovalBanner(interrupt: interrupt, onApprove: { approved += 1 }, onReject: { rejected += 1 })
        #expect(banner.interrupt.message == "Send the email?")
        #expect(banner.interrupt.actionName == "mail.send")
        banner.onApprove()
        banner.onReject()
        banner.onReject()
        #expect(approved == 1)
        #expect(rejected == 2)
        let bannerRenderer = ImageRenderer(content: banner.body.frame(width: 320))
        let bannerImage = try #require(bannerRenderer.cgImage)
        #expect(bannerImage.width > 0 && bannerImage.height > 0)

        let records = [
            CheckpointRecord(checkpointId: "cp-1", threadId: "t", nodeId: "plan", stepIndex: 1, state: GCViewState(count: 1)),
            CheckpointRecord(checkpointId: "cp-2", threadId: "t", nodeId: "act", stepIndex: 2, state: GCViewState(count: 2))
        ]
        var selected: [String] = []
        let inspector = TimeTravelInspectorView(checkpoints: records, onSelect: { selected.append($0.checkpointId) })
        #expect(inspector.checkpoints.map(\.checkpointId) == ["cp-1", "cp-2"])
        inspector.onSelect(records[1])
        #expect(selected == ["cp-2"])
        let inspectorRenderer = ImageRenderer(content: inspector.body.frame(width: 320, height: 240))
        let inspectorImage = try #require(inspectorRenderer.cgImage)
        #expect(inspectorImage.width > 0 && inspectorImage.height > 0)
    }

    @MainActor
    @Test("AgentChatView binds to the view model it was given and renders idle and interrupted states")
    func agentChatViewRenders() throws {
        let builder = GraphBuilder<GCViewState>()
        builder.addNode("bump") { state in
            var next = state
            next.count += 1
            return next
        }
        builder.setEntryPoint("bump")
        builder.addEdge(from: "bump", to: EndNode.id)
        let model = AgentViewModel(graph: try builder.compile(), threadId: "gc-chat")
        let view = AgentChatView(viewModel: model)
        #expect(view.viewModel === model)

        model.messages = [.user("hi"), .assistant("hello")]
        let idle = try #require(ImageRenderer(content: view.body.frame(width: 320, height: 480)).cgImage)
        #expect(idle.width > 0 && idle.height > 0)

        model.pendingInterrupt = GraphInterrupt(message: "Proceed?")
        model.isExecuting = true
        let interrupted = try #require(ImageRenderer(content: view.body.frame(width: 320, height: 480)).cgImage)
        #expect(interrupted.width > 0 && interrupted.height > 0)
        #expect(view.viewModel.pendingInterrupt?.message == "Proceed?")
    }
}

#if canImport(SwiftData)
import SwiftData

@Suite("Gap closure: SwiftData checkpointer model plumbing")
struct GapClosureSwiftDataTests {

    @Test("CheckpointEntity publishes every stored field in its SwiftData schema and round-trips through a container")
    func checkpointEntitySchema() throws {
        let schema = Schema([CheckpointEntity.self])
        let entity = try #require(schema.entitiesByName["CheckpointEntity"])
        #expect(Set(entity.storedProperties.map(\.name)) == [
            "id", "checkpointId", "threadId", "runId", "nodeId", "stepIndex", "timestamp",
            "stateData", "isInterrupted", "interruptMessage", "metadataJSON"
        ])
        #expect(entity.uniquenessConstraints.contains(["id"]) || entity.attributesByName["id"]?.isUnique == true)
        #expect(CheckpointEntity.schemaMetadata.count == 11)

        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let row = CheckpointEntity(
            id: "t:cp-1", checkpointId: "cp-1", threadId: "t", runId: "r", nodeId: "plan", stepIndex: 3,
            timestamp: stamp, stateData: Data([1, 2, 3]), isInterrupted: true, interruptMessage: "wait", metadataJSON: #"{"k":"v"}"#
        )
        context.insert(row)
        try context.save()
        #expect(row.persistentBackingData.persistentModelID == row.persistentModelID)

        let fetched = try #require(try ModelContext(container).fetch(FetchDescriptor<CheckpointEntity>()).first)
        #expect(fetched.id == "t:cp-1")
        #expect(fetched.checkpointId == "cp-1")
        #expect(fetched.threadId == "t")
        #expect(fetched.runId == "r")
        #expect(fetched.nodeId == "plan")
        #expect(fetched.stepIndex == 3)
        #expect(fetched.timestamp == stamp)
        #expect(fetched.stateData == Data([1, 2, 3]))
        #expect(fetched.isInterrupted)
        #expect(fetched.interruptMessage == "wait")
        #expect(fetched.metadataJSON == #"{"k":"v"}"#)
    }

    @Test("SwiftDataCheckpointer built from a caller-owned container stores its rows in that container")
    func checkpointerUsesGivenContainer() async throws {
        let schema = Schema([CheckpointEntity.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let checkpointer = SwiftDataCheckpointer(modelContainer: container)
        #expect(checkpointer.modelContainer === container)
        #expect(checkpointer.modelExecutor.modelContext.container === container)

        try await checkpointer.save(record: CheckpointRecord(checkpointId: "cp-9", threadId: "gc-sd", nodeId: "n", stepIndex: 9, state: GCViewState(count: 9)))
        let rows = try ModelContext(container).fetch(FetchDescriptor<CheckpointEntity>())
        #expect(rows.map(\.checkpointId) == ["cp-9"])
        #expect(rows.first?.threadId == "gc-sd")
        #expect(rows.first?.stepIndex == 9)
        let latest = try #require(try await checkpointer.getLatest(threadId: "gc-sd", as: GCViewState.self))
        #expect(latest.checkpointId == "cp-9")
        #expect(latest.state.count == 9)
    }
}
#endif
