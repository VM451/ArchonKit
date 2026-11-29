import Foundation
import Testing
import ArchonContext

/// Verification coverage for ArchonContext value types: trust, fragments,
/// budgets, snapshots, errors, and token estimators.
struct ContextModelVerificationTests {
    // MARK: ContextTrust

    @Test("ContextTrust exposes exactly three stable raw values")
    func trustRawValues() throws {
        #expect(ContextTrust.allCases == [.trusted, .untrusted, .unknown])
        #expect(ContextTrust.trusted.rawValue == "trusted")
        #expect(ContextTrust.untrusted.rawValue == "untrusted")
        #expect(ContextTrust.unknown.rawValue == "unknown")
        #expect(ContextTrust(rawValue: "untrusted") == .untrusted)
        #expect(ContextTrust(rawValue: "TRUSTED") == nil)
        #expect(ContextTrust(rawValue: "") == nil)

        for trust in ContextTrust.allCases {
            let data = try JSONEncoder().encode([trust])
            #expect(String(decoding: data, as: UTF8.self) == "[\"\(trust.rawValue)\"]")
            #expect(try JSONDecoder().decode([ContextTrust].self, from: data) == [trust])
        }
    }

    // MARK: ContextFragment

    @Test("ContextFragment defaults: unique UUID id, zero priority, empty metadata, nil provenance, unknown trust")
    func fragmentDefaults() {
        let first = ContextFragment(source: "s", content: "c")
        let second = ContextFragment(source: "s", content: "c")
        #expect(UUID(uuidString: first.id) != nil)
        #expect(first.id != second.id)
        #expect(first != second)
        #expect(first.priority == 0)
        #expect(first.metadata.isEmpty)
        #expect(first.provenance == nil)
        #expect(first.trust == .unknown)
        #expect(first.source == "s")
        #expect(first.content == "c")
    }

    @Test("ContextFragment stores every explicit field and Identifiable.id matches")
    func fragmentExplicitFields() {
        let fragment = ContextFragment(
            id: "frag-1",
            source: "memory",
            content: "héllo 世界",
            priority: -7,
            metadata: ["k": "v"],
            provenance: "memory://42",
            trust: .untrusted
        )
        #expect(fragment.id == "frag-1")
        #expect(fragment.source == "memory")
        #expect(fragment.content == "héllo 世界")
        #expect(fragment.priority == -7)
        #expect(fragment.metadata == ["k": "v"])
        #expect(fragment.provenance == "memory://42")
        #expect(fragment.trust == .untrusted)
        let identifiable: any Identifiable = fragment
        #expect((identifiable.id as? String) == "frag-1")
    }

    @Test("ContextFragment Codable round-trips every field")
    func fragmentRoundTrip() throws {
        let fragment = ContextFragment(
            id: "frag-2",
            source: "app",
            content: "line1\nline2 👨‍👩‍👧",
            priority: Int.max,
            metadata: ["a": "1", "b": "2"],
            provenance: "app://screen",
            trust: .trusted
        )
        let data = try JSONEncoder().encode(fragment)
        let decoded = try JSONDecoder().decode(ContextFragment.self, from: data)
        #expect(decoded == fragment)

        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["id", "source", "content", "priority", "metadata", "provenance", "trust"])
    }

    @Test("ContextFragment decoding defaults missing optional keys for legacy payloads")
    func fragmentLegacyDecoding() throws {
        let json = #"{"id":"legacy","source":"memory","content":"old","priority":3}"#
        let decoded = try JSONDecoder().decode(ContextFragment.self, from: Data(json.utf8))
        #expect(decoded.id == "legacy")
        #expect(decoded.priority == 3)
        #expect(decoded.metadata == [:])
        #expect(decoded.provenance == nil)
        #expect(decoded.trust == .unknown)

        let explicitNulls = #"{"id":"n","source":"s","content":"c","priority":0,"metadata":null,"provenance":null,"trust":null}"#
        let nulls = try JSONDecoder().decode(ContextFragment.self, from: Data(explicitNulls.utf8))
        #expect(nulls.metadata == [:])
        #expect(nulls.provenance == nil)
        #expect(nulls.trust == .unknown)
    }

    @Test("ContextFragment decoding rejects missing required keys and invalid values")
    func fragmentInvalidDecoding() {
        let invalidPayloads = [
            #"{"source":"s","content":"c","priority":0}"#,
            #"{"id":"x","content":"c","priority":0}"#,
            #"{"id":"x","source":"s","priority":0}"#,
            #"{"id":"x","source":"s","content":"c"}"#,
            #"{"id":"x","source":"s","content":"c","priority":"high"}"#,
            #"{"id":"x","source":"s","content":"c","priority":0,"trust":"maybe"}"#,
            #"{"id":"x","source":"s","content":"c","priority":0,"metadata":{"k":1}}"#
        ]
        for payload in invalidPayloads {
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(ContextFragment.self, from: Data(payload.utf8))
            }
        }
    }

    // MARK: ContextBudget and ContextBuilderError

    @Test("ContextBudget accepts nil and zero limits and stores them verbatim")
    func budgetValidValues() throws {
        let unbounded = try ContextBudget()
        #expect(unbounded.maxUTF8Bytes == nil)
        #expect(unbounded.maxFragments == nil)
        #expect(unbounded.maxTokens == nil)

        let zero = try ContextBudget(maxUTF8Bytes: 0, maxFragments: 0, maxTokens: 0)
        #expect(zero.maxUTF8Bytes == 0)
        #expect(zero.maxFragments == 0)
        #expect(zero.maxTokens == 0)

        let large = try ContextBudget(maxUTF8Bytes: Int.max, maxFragments: Int.max, maxTokens: Int.max)
        #expect(large.maxUTF8Bytes == Int.max)
        #expect(try ContextBudget(maxFragments: 2) == ContextBudget(maxFragments: 2))
        #expect(try ContextBudget(maxFragments: 2) != ContextBudget(maxFragments: 3))
        #expect(try ContextBudget(maxTokens: 2) != ContextBudget(maxUTF8Bytes: 2))
    }

    @Test("ContextBudget rejects each negative limit independently, including Int.min")
    func budgetRejectsNegatives() {
        #expect(throws: ContextBuilderError.invalidBudget) { try ContextBudget(maxFragments: -1) }
        #expect(throws: ContextBuilderError.invalidBudget) { try ContextBudget(maxUTF8Bytes: Int.min) }
        #expect(throws: ContextBuilderError.invalidBudget) { try ContextBudget(maxTokens: Int.min) }
        #expect(throws: ContextBuilderError.invalidBudget) {
            try ContextBudget(maxUTF8Bytes: 10, maxFragments: -1, maxTokens: 10)
        }
    }

    @Test("ContextBuilderError has a localized description")
    func builderErrorDescription() {
        let error: any Error = ContextBuilderError.invalidBudget
        #expect(ContextBuilderError.invalidBudget.errorDescription == "Context budgets must use non-negative limits.")
        #expect(error.localizedDescription == "Context budgets must use non-negative limits.")
    }

    // MARK: ContextSnapshot

    @Test("ContextSnapshot orders by descending priority, then id, then source")
    func snapshotOrdering() {
        let snapshot = ContextSnapshot(fragments: [
            ContextFragment(id: "b", source: "x", content: "1", priority: 0),
            ContextFragment(id: "a", source: "z", content: "2", priority: 0),
            ContextFragment(id: "a", source: "y", content: "3", priority: 0),
            ContextFragment(id: "neg", source: "n", content: "4", priority: -5),
            ContextFragment(id: "top", source: "t", content: "5", priority: Int.max),
            ContextFragment(id: "bottom", source: "b", content: "6", priority: Int.min)
        ])
        #expect(snapshot.fragments.map(\.content) == ["5", "3", "2", "1", "4", "6"])
    }

    @Test("ContextSnapshot ordering is independent of input order, even for duplicate id and source")
    func snapshotOrderingIsTotal() {
        let fragments = [
            ContextFragment(id: "dup", source: "s", content: "beta", priority: 1),
            ContextFragment(id: "dup", source: "s", content: "alpha", priority: 1),
            ContextFragment(id: "dup", source: "s", content: "alpha", priority: 1, provenance: "p://2"),
            ContextFragment(id: "dup", source: "s", content: "alpha", priority: 1, provenance: "p://1"),
            ContextFragment(id: "other", source: "s", content: "gamma", priority: 1)
        ]
        let expected = ContextSnapshot(fragments: fragments).fragments
        #expect(expected.map(\.content) == ["alpha", "alpha", "alpha", "beta", "gamma"])
        #expect(expected.map(\.provenance) == [nil, "p://1", "p://2", nil, nil])
        for permutation in [fragments.reversed(), Array(fragments.dropFirst(2) + fragments.prefix(2)), fragments.shuffled()] {
            #expect(ContextSnapshot(fragments: Array(permutation)).fragments == expected)
        }
    }

    @Test("ContextSnapshot assembledText uses exact header and separator format")
    func assembledTextFormat() {
        let snapshot = ContextSnapshot(fragments: [
            ContextFragment(id: "1", source: "app", content: "now", priority: 2),
            ContextFragment(id: "2", source: "memory", content: "", priority: 1)
        ])
        #expect(snapshot.assembledText == "[app]\nnow\n\n[memory]\n")
        #expect(ContextSnapshot(fragments: []).assembledText == "")
        #expect(ContextSnapshot(fragments: []).fragments.isEmpty)
    }

    @Test("ContextSnapshot stores createdAt and round-trips through Codable")
    func snapshotCodable() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = ContextSnapshot(
            fragments: [
                ContextFragment(id: "a", source: "a", content: "x", priority: 1, metadata: ["m": "n"], provenance: "p", trust: .trusted)
            ],
            createdAt: date
        )
        #expect(snapshot.createdAt == date)
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(ContextSnapshot.self, from: data)
        #expect(decoded == snapshot)
        #expect(decoded.createdAt == date)

        let before = Date()
        let defaulted = ContextSnapshot(fragments: [])
        #expect(defaulted.createdAt >= before)
        #expect(defaulted.createdAt <= Date())
    }

    @Test("ContextSnapshot decoding rejects payloads missing fragments or createdAt")
    func snapshotInvalidDecoding() {
        for payload in [#"{"fragments":[]}"#, #"{"createdAt":0}"#, #"{"fragments":{},"createdAt":0}"#] {
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(ContextSnapshot.self, from: Data(payload.utf8))
            }
        }
    }

    // MARK: Token estimators

    @Test("UTF8ContextTokenEstimator rounds UTF-8 byte counts up to 4-byte tokens")
    func utf8Estimator() {
        let estimator = UTF8ContextTokenEstimator()
        #expect(estimator.estimateTokens("") == 0)
        #expect(estimator.estimateTokens("a") == 1)
        #expect(estimator.estimateTokens("abcd") == 1)
        #expect(estimator.estimateTokens("abcde") == 2)
        #expect(estimator.estimateTokens("é") == 1)        // 2 bytes
        #expect(estimator.estimateTokens("世界") == 2)      // 6 bytes
        #expect(estimator.estimateTokens("👨‍👩‍👧") == 5)    // 18 bytes
        #expect(estimator.estimateTokens(String(repeating: "a", count: 4_000)) == 1_000)
    }

    @Test("ModelFamilyTokenProfile raw values and divisors are pinned for every family")
    func familyDivisorTable() {
        let expected: [(ModelFamilyTokenProfile, String, Int)] = [
            (.appleFoundation, "appleFoundation", 4),
            (.gemma, "gemma", 3),
            (.llama, "llama", 4),
            (.mistral, "mistral", 4),
            (.claude, "claude", 3),
            (.gpt, "gpt", 4),
            (.utf8Fallback, "utf8Fallback", 4)
        ]
        #expect(ModelFamilyTokenProfile.allCases == expected.map(\.0))
        for (family, raw, divisor) in expected {
            #expect(family.rawValue == raw)
            #expect(ModelFamilyTokenProfile(rawValue: raw) == family)
            #expect(FamilyAwareTokenEstimator.divisor(for: family) == divisor)
            let estimator = FamilyAwareTokenEstimator(family: family)
            #expect(estimator.family == family)
            #expect(estimator.charsPerToken == divisor)
            #expect(estimator.estimateTokens(String(repeating: "a", count: 12)) == 12 / divisor)
            #expect(estimator.estimateTokens(String(repeating: "a", count: 13)) == 12 / divisor + 1)
            #expect(estimator.estimateTokens("") == 0)
        }
    }

    @Test("FamilyAwareTokenEstimator override replaces the family divisor and counts UTF-8 bytes")
    func familyOverride() {
        let estimator = FamilyAwareTokenEstimator(family: .gemma, charsPerToken: 10)
        #expect(estimator.family == .gemma)
        #expect(estimator.charsPerToken == 10)
        #expect(estimator.estimateTokens(String(repeating: "a", count: 10)) == 1)
        #expect(estimator.estimateTokens(String(repeating: "a", count: 11)) == 2)
        #expect(FamilyAwareTokenEstimator(family: .claude, charsPerToken: 1).estimateTokens("世界") == 6)
        #expect(FamilyAwareTokenEstimator(family: .llama, charsPerToken: Int.min).charsPerToken == 1)
        let huge = FamilyAwareTokenEstimator(family: .llama, charsPerToken: 1_000_000)
        #expect(huge.estimateTokens("a") == 1)
    }
}
