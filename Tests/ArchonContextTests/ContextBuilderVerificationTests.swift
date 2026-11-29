import Foundation
import Testing
import ArchonContext

/// Verification coverage for `ContextBuilder` registry, budgets, ordering,
/// lifecycle, concurrency, and cancellation.
struct ContextBuilderVerificationTests {
    // MARK: Registry lifecycle

    @Test("Empty builder produces an empty snapshot")
    func emptyBuilder() async throws {
        let snapshot = try await ContextBuilder().snapshot()
        #expect(snapshot.fragments.isEmpty)
        #expect(snapshot.assembledText.isEmpty)
    }

    @Test("Duplicate contributor ids at init keep the last contributor")
    func duplicateInitIDs() async throws {
        let builder = ContextBuilder(contributors: [
            StaticContributor(id: "dup", fragment: makeFragment("first", content: "first")),
            StaticContributor(id: "dup", fragment: makeFragment("second", content: "second"))
        ])
        let snapshot = try await builder.snapshot()
        #expect(snapshot.fragments.map(\.content) == ["second"])
    }

    @Test("register adds new contributors and replaces an existing id")
    func registerAddsAndReplaces() async throws {
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("a", content: "original"))
        ])
        await builder.register(makeContributor(makeFragment("b", content: "added")))
        #expect(try await builder.snapshot().fragments.map(\.content) == ["original", "added"])

        await builder.register(StaticContributor(id: "a", fragment: makeFragment("a", content: "replaced")))
        #expect(try await builder.snapshot().fragments.map(\.content) == ["replaced", "added"])
    }

    @Test("removeContributor removes by id and ignores unknown ids")
    func removeContributor() async throws {
        let counter = CallCounter()
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("keep", content: "k")),
            CountingContributor(id: "drop", counter: counter)
        ])
        await builder.removeContributor(id: "drop")
        await builder.removeContributor(id: "never-registered")
        await builder.removeContributor(id: "")
        let snapshot = try await builder.snapshot()
        #expect(snapshot.fragments.map(\.id) == ["keep"])
        #expect(await counter.count == 0)
    }

    @Test("Whitespace-only and empty ids are rejected at init and register; padded ids are kept verbatim")
    func blankIdentifierVariants() async throws {
        let builder = ContextBuilder(contributors: [
            StaticContributor(id: "", fragment: makeFragment("empty", content: "never")),
            StaticContributor(id: "\n\t ", fragment: makeFragment("ws", content: "never"))
        ])
        await builder.register(StaticContributor(id: "\u{3000}", fragment: makeFragment("ideographic", content: "never")))
        await builder.register(StaticContributor(id: " padded ", fragment: makeFragment("padded", content: "kept")))
        let snapshot = try await builder.snapshot()
        #expect(snapshot.fragments.map(\.content) == ["kept"])
        await builder.removeContributor(id: "padded")
        #expect(try await builder.snapshot().fragments.count == 1)
        await builder.removeContributor(id: " padded ")
        #expect(try await builder.snapshot().fragments.isEmpty)
    }

    @Test("Each snapshot invokes every registered contributor exactly once")
    func contributorInvocationCount() async throws {
        let counter = CallCounter()
        let builder = ContextBuilder(contributors: [CountingContributor(id: "c", counter: counter)])
        _ = try await builder.snapshot()
        _ = try await builder.snapshot(budget: try ContextBudget(maxFragments: 0))
        _ = try await builder.summarizedSnapshot()
        #expect(await counter.count == 3)
    }

    @Test("Repeated snapshots are deterministic and never mutate contributor data")
    func snapshotsDoNotMutate() async throws {
        let original = makeFragment("a", content: String(repeating: "x", count: 50), metadata: ["k": "v"])
        let builder = ContextBuilder(contributors: [makeContributor(original)])
        let truncated = try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: 10))
        #expect(truncated.fragments.first?.content.count == 6)
        let full = try await builder.snapshot()
        let again = try await builder.snapshot()
        #expect(full.fragments == [original])
        #expect(again.fragments == full.fragments)
    }

    // MARK: Ordering determinism

    @Test("Snapshot order does not depend on contributor completion order when fragments share id and source")
    func completionOrderIndependence() async throws {
        func run(slow: String) async throws -> [String] {
            let builder = ContextBuilder(contributors: [
                StaticContributor(
                    id: "c1",
                    fragment: ContextFragment(id: "dup", source: "shared", content: "from-c1"),
                    delay: slow == "c1" ? .milliseconds(150) : .zero
                ),
                StaticContributor(
                    id: "c2",
                    fragment: ContextFragment(id: "dup", source: "shared", content: "from-c2"),
                    delay: slow == "c2" ? .milliseconds(150) : .zero
                )
            ])
            return try await builder.snapshot().fragments.map(\.content)
        }
        let c1Slow = try await run(slow: "c1")
        let c2Slow = try await run(slow: "c2")
        #expect(c1Slow == c2Slow)
        #expect(c1Slow == ["from-c1", "from-c2"])
    }

    // MARK: Budgets

    @Test("An all-nil budget returns fragments untouched")
    func unboundedBudget() async throws {
        let fragments = [
            makeFragment("a", content: String(repeating: "a", count: 10_000), priority: 2, metadata: ["archon.truncated": "false"]),
            makeFragment("b", content: "b", priority: 1, provenance: "p", trust: .untrusted)
        ]
        let builder = ContextBuilder(contributors: fragments.map { makeContributor($0) })
        #expect(try await builder.snapshot(budget: try ContextBudget()).fragments == fragments)
        #expect(try await builder.snapshot(budget: nil).fragments == fragments)
    }

    @Test("maxFragments keeps the highest-priority fragments whole")
    func maxFragmentsBoundaries() async throws {
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("low", content: "l", priority: 1)),
            makeContributor(makeFragment("mid", content: "m", priority: 2)),
            makeContributor(makeFragment("high", content: "h", priority: 3))
        ])
        #expect(try await builder.snapshot(budget: try ContextBudget(maxFragments: 0)).fragments.isEmpty)
        let two = try await builder.snapshot(budget: try ContextBudget(maxFragments: 2))
        #expect(two.fragments.map(\.id) == ["high", "mid"])
        #expect(two.fragments.allSatisfy { $0.metadata["archon.truncated"] == nil })
        #expect(try await builder.snapshot(budget: try ContextBudget(maxFragments: 3)).fragments.count == 3)
        #expect(try await builder.snapshot(budget: try ContextBudget(maxFragments: Int.max)).fragments.count == 3)
    }

    @Test("Byte budget accounts for headers and separators at every boundary")
    func byteBudgetBoundaries() async throws {
        // "[a]\nhello" = 9 bytes; "\n\n[b]\nworld" = 11 bytes; total 20.
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("a", content: "hello", priority: 2)),
            makeContributor(makeFragment("b", content: "world", priority: 1))
        ])
        func text(_ bytes: Int) async throws -> (String, [String?]) {
            let snapshot = try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: bytes))
            #expect(snapshot.assembledText.utf8.count <= bytes)
            return (snapshot.assembledText, snapshot.fragments.map { $0.metadata["archon.truncated"] })
        }
        #expect(try await text(Int.max) == ("[a]\nhello\n\n[b]\nworld", [nil, nil]))
        #expect(try await text(20) == ("[a]\nhello\n\n[b]\nworld", [nil, nil]))
        #expect(try await text(19) == ("[a]\nhello\n\n[b]\nworl", [nil, "true"]))
        // Exactly the second header fits: an empty, truncated fragment is kept.
        #expect(try await text(15) == ("[a]\nhello\n\n[b]\n", [nil, "true"]))
        #expect(try await text(14) == ("[a]\nhello", [nil]))
        #expect(try await text(9) == ("[a]\nhello", [nil]))
        #expect(try await text(8) == ("[a]\nhell", ["true"]))
        #expect(try await text(4) == ("[a]\n", ["true"]))
        #expect(try await text(3) == ("", []))
    }

    @Test("Byte truncation never splits a grapheme cluster")
    func byteBudgetGraphemes() async throws {
        let family = "👨‍👩‍👧" // 18 UTF-8 bytes, one Character
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("e", content: family + "x"))
        ])
        func content(_ bytes: Int) async throws -> String? {
            try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: bytes)).fragments.first?.content
        }
        #expect(try await content(4 + 17) == "")
        #expect(try await content(4 + 18) == family)
        #expect(try await content(4 + 19) == family + "x")

        let combining = ContextBuilder(contributors: [
            makeContributor(makeFragment("c", content: "e\u{301}e\u{301}"))
        ])
        let kept = try await combining.snapshot(budget: try ContextBudget(maxUTF8Bytes: 4 + 5)).fragments.first
        #expect(kept?.content == "e\u{301}")
        #expect(kept?.metadata["archon.truncated"] == "true")
    }

    @Test("Zero token budget yields an empty snapshot")
    func zeroTokenBudget() async throws {
        let builder = ContextBuilder(contributors: [makeContributor(makeFragment("a", content: "hello"))])
        #expect(try await builder.snapshot(budget: try ContextBudget(maxTokens: 0)).fragments.isEmpty)
    }

    @Test("Injected token estimator drives truncation exactly")
    func injectedEstimator() async throws {
        let builder = ContextBuilder(
            contributors: [makeContributor(makeFragment("a", content: "abcdefghij"))],
            tokenEstimator: CharacterCountEstimator()
        )
        let snapshot = try await builder.snapshot(budget: try ContextBudget(maxTokens: 10))
        #expect(snapshot.assembledText == "[a]\nabcdef")
        #expect(snapshot.fragments.first?.metadata["archon.truncated"] == "true")
        let whole = try await builder.snapshot(budget: try ContextBudget(maxTokens: 14))
        #expect(whole.assembledText == "[a]\nabcdefghij")
        #expect(whole.fragments.first?.metadata["archon.truncated"] == nil)
    }

    @Test("Token budgets account for every included fragment")
    func multiFragmentTokenBudget() async throws {
        let builder = ContextBuilder(
            contributors: [
                makeContributor(makeFragment("a", content: "aaaa", priority: 2)),
                makeContributor(makeFragment("b", content: "bbbb", priority: 1))
            ],
            tokenEstimator: CharacterCountEstimator()
        )
        // "[a]\naaaa" = 8, "\n\n[b]\nbbbb" = 10.
        #expect(try await builder.snapshot(budget: try ContextBudget(maxTokens: 18)).assembledText == "[a]\naaaa\n\n[b]\nbbbb")
        #expect(try await builder.snapshot(budget: try ContextBudget(maxTokens: 16)).assembledText == "[a]\naaaa\n\n[b]\nbb")
        #expect(try await builder.snapshot(budget: try ContextBudget(maxTokens: 13)).assembledText == "[a]\naaaa")
    }

    @Test("Combined byte and token budgets apply the tighter limit")
    func combinedBudgets() async throws {
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("a", content: String(repeating: "a", count: 40)))
        ])
        let byteBound = try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: 12, maxTokens: 5))
        #expect(byteBound.fragments.first?.content.count == 8)
        let tokenBound = try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: 100, maxTokens: 3))
        #expect(tokenBound.fragments.first?.content.count == 8)
        #expect(UTF8ContextTokenEstimator().estimateTokens(tokenBound.assembledText) <= 3)
        let fragmentBound = try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: 100, maxFragments: 0, maxTokens: 100))
        #expect(fragmentBound.fragments.isEmpty)
    }

    @Test("Truncation merges the flag into existing metadata and preserves provenance and trust")
    func truncationMetadataMerge() async throws {
        let original = makeFragment(
            "a",
            content: "0123456789",
            metadata: ["archon.truncated": "false", "k": "v"],
            provenance: "memory://1",
            trust: .untrusted
        )
        let builder = ContextBuilder(contributors: [makeContributor(original)])
        let whole = try #require(try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: 100)).fragments.first)
        #expect(whole.metadata == ["archon.truncated": "false", "k": "v"])
        let cut = try #require(try await builder.snapshot(budget: try ContextBudget(maxUTF8Bytes: 6)).fragments.first)
        #expect(cut.content == "01")
        #expect(cut.metadata == ["archon.truncated": "true", "k": "v"])
        #expect(cut.id == "a")
        #expect(cut.source == "a")
        #expect(cut.priority == 0)
        #expect(cut.provenance == "memory://1")
        #expect(cut.trust == .untrusted)
    }

    // MARK: Concurrency and failure

    @Test("Concurrent registration, removal, and snapshots are serialized by the actor")
    func concurrentMutation() async throws {
        let builder = ContextBuilder()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<64 {
                group.addTask {
                    await builder.register(makeContributor(makeFragment(String(format: "c%02d", index), content: "\(index)")))
                }
            }
        }
        let full = try await builder.snapshot()
        #expect(full.fragments.map(\.id) == (0..<64).map { String(format: "c%02d", $0) })

        try await withThrowingTaskGroup(of: Int.self) { group in
            for index in 0..<32 {
                group.addTask {
                    await builder.removeContributor(id: String(format: "c%02d", index * 2))
                    return -1
                }
                group.addTask {
                    let snapshot = try await builder.snapshot()
                    #expect(snapshot.fragments.map(\.id) == snapshot.fragments.map(\.id).sorted())
                    return snapshot.fragments.count
                }
            }
            for try await count in group where count >= 0 {
                #expect((32...64).contains(count))
            }
        }
        #expect(try await builder.snapshot().fragments.count == 32)
    }

    @Test("A failing contributor fails the snapshot promptly and cancels slow siblings")
    func failurePromptlyCancelsSiblings() async throws {
        let builder = ContextBuilder(contributors: [
            makeContributor(makeFragment("slow", content: "never"), delay: .seconds(60)),
            FailingContributor(id: "bad", delay: .milliseconds(20))
        ])
        let start = ContinuousClock.now
        await #expect(throws: FailingContributor.Failure(id: "bad")) {
            try await builder.snapshot()
        }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test("A task cancelled before snapshot never invokes contributors")
    func preCancelledSnapshot() async throws {
        let counter = CallCounter()
        let builder = ContextBuilder(contributors: [CountingContributor(id: "c", counter: counter)])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await builder.snapshot()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await counter.count == 0)
    }

    @Test("Cancelling mid-flight stops a running contributor with CancellationError")
    func midFlightCancellation() async throws {
        let counter = CallCounter()
        let builder = ContextBuilder(contributors: [CountingContributor(id: "c", counter: counter, delay: .seconds(60))])
        let start = ContinuousClock.now
        let task = Task { try await builder.snapshot() }
        await counter.waitUntilStarted()
        #expect(await counter.count == 1)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(10))
    }
}
