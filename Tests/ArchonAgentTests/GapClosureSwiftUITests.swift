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
