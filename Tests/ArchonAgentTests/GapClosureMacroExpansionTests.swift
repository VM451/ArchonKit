#if os(macOS) && canImport(ArchonAgentMacros)
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

import ArchonAgentMacros

/// Expands source through the real macro implementations with swift-syntax's expansion engine.
/// Any difference between actual and expected expansion, or any unexpected diagnostic, is a test failure.
private func gcAssertExpansion(
    _ source: String,
    expands expected: String,
    sourceLocation: Testing.SourceLocation = #_sourceLocation
) {
    assertMacroExpansion(
        source,
        expandedSource: expected,
        macroSpecs: [
            "Tool": MacroSpec(type: ToolMacro.self),
            "ArchonGraph": MacroSpec(type: ArchonGraphMacro.self),
            "AgentNode": MacroSpec(type: AgentNodeMacro.self)
        ],
        failureHandler: { failure in
            Issue.record(Comment(rawValue: failure.message), sourceLocation: sourceLocation)
        }
    )
}

/// The three macros are annotation-only today: they are accepted wherever their roles allow and add no
/// declarations. These tests pin that contract through the real expansion entry points, so a future
/// implementation that starts generating code has to update them deliberately.
@Suite("Gap closure: ArchonAgentMacros expansion")
struct GapClosureMacroExpansionTests {

    @Test("#Tool expands to no declarations, with and without a description")
    func toolMacroExpansion() {
        gcAssertExpansion(
            """
            struct Kit {
                #Tool(description: "Looks things up")
                let kept = 1
                #Tool
            }
            """,
            expands: """
            struct Kit {
                let kept = 1
            }
            """
        )
    }

    @Test("@ArchonGraph removes only the attribute and synthesizes no members")
    func archonGraphMacroExpansion() {
        gcAssertExpansion(
            """
            @ArchonGraph
            struct Flow {
                var label = "x"
                func run() -> Int { 1 }
            }
            """,
            expands: """
            struct Flow {
                var label = "x"
                func run() -> Int { 1 }
            }
            """
        )
        gcAssertExpansion(
            """
            @ArchonGraph
            final class Empty {
            }
            """,
            expands: """
            final class Empty {
            }
            """
        )
    }

    @Test("@AgentNode removes only the attribute and adds no peer declarations")
    func agentNodeMacroExpansion() {
        gcAssertExpansion(
            """
            struct Flow {
                @AgentNode(id: "double", description: "doubles")
                func double(_ value: Int) -> Int { value * 2 }

                @AgentNode
                func identity(_ value: Int) -> Int { value }
            }
            """,
            expands: """
            struct Flow {
                func double(_ value: Int) -> Int { value * 2 }
                func identity(_ value: Int) -> Int { value }
            }
            """
        )
    }

    @Test("all three macros compose on one type without changing its declarations")
    func macrosCompose() {
        gcAssertExpansion(
            """
            @ArchonGraph
            struct Flow {
                #Tool(description: "t")
                @AgentNode(id: "n")
                func step() {}
            }
            """,
            expands: """
            struct Flow {
                func step() {}
            }
            """
        )
    }

    @Test("each implementation's expansion entry point returns an empty declaration list")
    func expansionEntryPointsReturnNothing() throws {
        let context = BasicMacroExpansionContext()
        let freestanding = try #require(ExprSyntax("#Tool(description: \"d\")").as(MacroExpansionExprSyntax.self))
        #expect(try ToolMacro.expansion(of: freestanding, in: context).isEmpty)

        let attribute: AttributeSyntax = "@ArchonGraph"
        let structDecl = try #require(DeclSyntax("struct Flow { var a = 1 }").as(StructDeclSyntax.self))
        #expect(try ArchonGraphMacro.expansion(of: attribute, providingMembersOf: structDecl, conformingTo: [], in: context).isEmpty)

        let nodeAttribute: AttributeSyntax = "@AgentNode(id: \"n\")"
        let function: DeclSyntax = "func step() {}"
        #expect(try AgentNodeMacro.expansion(of: nodeAttribute, providingPeersOf: function, in: context).isEmpty)
    }
}
#endif
