import ArchonCore
import ArchonMemory
import ArchonMemoryProxima
import Foundation
import Testing

// Verification suite for the ArchonMemoryProxima public API. See
// Documentation/verification/ArchonMemoryProxima.md for the coverage matrix.
// The only test doubles are `VerificationSource`/`FailingSource`, which stand
// in for the external durable store behind `VectorIndexRebuildSource`; the
// adapter itself always runs against the real ProximaKit HNSW index.

private struct VerificationSource: VectorIndexRebuildSource {
    let records: [VectorIndexRecord]
    func indexRecords() async throws -> [VectorIndexRecord] { records }
}

private struct FailingSource: VectorIndexRebuildSource {
    let error: ArchonMemoryError
    func indexRecords() async throws -> [VectorIndexRecord] { throw error }
}

private struct VerificationRNG {
    var state: UInt64
    mutating func next() -> Float {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Float(state % 1_000_000) / 1_000_000.0 - 0.5
    }
}

private func randomRecords(_ count: Int, dimension: Int, seed: UInt64) -> [VectorIndexRecord] {
    var rng = VerificationRNG(state: seed)
    return (0..<count).map { _ in
        VectorIndexRecord(id: UUID(), vector: (0..<dimension).map { _ in rng.next() })
    }
}

private func id(_ suffix: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
}

private func temporarySnapshotURL(_ label: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("proxima-verify-\(label)-\(UUID().uuidString)")
        .appendingPathExtension("json")
}

private let smallConfiguration = ProximaVectorIndexConfiguration(
    maximumConnections: 4,
    constructionSearchWidth: 16,
    querySearchWidth: 16,
    levelSeed: 11
)

private func makeIndex(dimension: Int = 2) throws -> ProximaVectorIndexAdapter {
    try ProximaVectorIndexAdapter(dimension: dimension, configuration: smallConfiguration)
}

/// Every ID the adapter reports as present must also be reachable by search.
private func assertCountMatchesSearchable(
    _ index: ProximaVectorIndexAdapter,
    probes: [VectorIndexRecord],
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    var reachable = 0
    for probe in probes {
        let hits = try await index.search(
            VectorIndexQuery(vector: probe.vector, limit: 1, allowedIDs: [probe.id])
        )
        if hits.first?.id == probe.id { reachable += 1 }
    }
    #expect(await index.count == reachable, sourceLocation: sourceLocation)
}

private func outcome(_ body: () async throws -> Void) async -> Error? {
    do {
        try await body()
        return nil
    } catch {
        return error
    }
}

@Suite("Proxima Verification: value types")
struct ProximaValueTypeVerificationTests {
    @Test("Configuration defaults match the documented standard")
    func configurationDefaults() {
        let standard = ProximaVectorIndexConfiguration.standard
        #expect(standard.maximumConnections == 16)
        #expect(standard.constructionSearchWidth == 200)
        #expect(standard.querySearchWidth == 50)
        #expect(standard.levelSeed == nil)
        #expect(ProximaVectorIndexConfiguration() == standard)
        let custom = ProximaVectorIndexConfiguration(
            maximumConnections: 3, constructionSearchWidth: 4, querySearchWidth: 5, levelSeed: 6
        )
        #expect(custom.maximumConnections == 3)
        #expect(custom.constructionSearchWidth == 4)
        #expect(custom.querySearchWidth == 5)
        #expect(custom.levelSeed == 6)
        #expect(custom != standard)
        #expect(Set([custom, custom, standard]).count == 2)
    }

    @Test("Configuration decodes from stable JSON keys and round-trips a nil seed")
    func configurationCodableKeys() throws {
        let json = Data("""
        {"maximumConnections":8,"constructionSearchWidth":32,"querySearchWidth":24,"levelSeed":99}
        """.utf8)
        let decoded = try JSONDecoder().decode(ProximaVectorIndexConfiguration.self, from: json)
        #expect(decoded == ProximaVectorIndexConfiguration(
            maximumConnections: 8, constructionSearchWidth: 32, querySearchWidth: 24, levelSeed: 99
        ))
        let unseeded = try JSONDecoder().decode(
            ProximaVectorIndexConfiguration.self,
            from: JSONEncoder().encode(ProximaVectorIndexConfiguration.standard)
        )
        #expect(unseeded.levelSeed == nil)
        #expect(unseeded == .standard)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(
                ProximaVectorIndexConfiguration.self, from: Data(#"{"maximumConnections":8}"#.utf8)
            )
        }
    }

    @Test("Resource ceiling defaults, clamping, mutation, and Codable")
    func resourceCeiling() throws {
        let standard = ProximaResourceCeiling.standard
        #expect(standard.maxRecords == 20_000)
        #expect(standard.maxSnapshotBytes == 16_777_216)
        #expect(ProximaResourceCeiling() == standard)
        let clamped = ProximaResourceCeiling(maxRecords: -1, maxSnapshotBytes: Int.min)
        #expect(clamped.maxRecords == 0)
        #expect(clamped.maxSnapshotBytes == 0)
        var mutable = ProximaResourceCeiling(maxRecords: 5, maxSnapshotBytes: 10)
        mutable.maxRecords = 7
        mutable.maxSnapshotBytes = 11
        #expect(mutable == ProximaResourceCeiling(maxRecords: 7, maxSnapshotBytes: 11))
        #expect(mutable != standard)
        #expect(Set([mutable, mutable, standard]).count == 2)
        let decoded = try JSONDecoder().decode(
            ProximaResourceCeiling.self, from: JSONEncoder().encode(mutable)
        )
        #expect(decoded == mutable)
    }

    @Test("Migration report stores fields and round-trips Codable")
    func migrationReport() throws {
        let report = ProximaMigrationReport(indexed: 3, skipped: 2, bytes: 128)
        #expect(report.indexed == 3)
        #expect(report.skipped == 2)
        #expect(report.bytes == 128)
        #expect(report != ProximaMigrationReport(indexed: 3, skipped: 2, bytes: 129))
        #expect(Set([report, report]).count == 1)
        let decoded = try JSONDecoder().decode(
            ProximaMigrationReport.self, from: JSONEncoder().encode(report)
        )
        #expect(decoded == report)
    }

    @Test("Snapshot stores fields, compares by value, and round-trips Codable")
    func snapshotValue() throws {
        let records = [VectorIndexRecord(id: id(1), vector: [1, 0])]
        let snapshot = ProximaVectorIndexSnapshot(
            dimension: 2, configuration: smallConfiguration, records: records
        )
        #expect(snapshot.dimension == 2)
        #expect(snapshot.configuration == smallConfiguration)
        #expect(snapshot.records == records)
        #expect(snapshot != ProximaVectorIndexSnapshot(
            dimension: 3, configuration: smallConfiguration, records: records
        ))
        let decoded = try JSONDecoder().decode(
            ProximaVectorIndexSnapshot.self, from: JSONEncoder().encode(snapshot)
        )
        #expect(decoded == snapshot)
    }

    @Test("Every error case has an exact, stable description")
    func errorDescriptions() {
        let cases: [(ProximaVectorIndexError, String)] = [
            (.invalidDimension(-2), "Proxima vector index dimension must be positive: -2."),
            (.invalidConfiguration("bad"), "Invalid Proxima vector index configuration: bad."),
            (.busy, "The Proxima vector index is rebuilding; retry the mutation later."),
            (.candidateFailure("boom"), "The Proxima vector index failed: boom."),
            (.persistenceFailure("disk"), "Proxima vector index persistence failed: disk."),
            (
                .recordLimitExceeded(maximum: 10, actual: 11),
                "Proxima vector index record count 11 exceeds the ceiling of 10; refusing to rebuild."
            ),
            (
                .snapshotBudgetExceeded(maximumBytes: 64, actualBytes: 65),
                "Proxima vector index snapshot of 65 bytes exceeds the budget of 64 bytes; refusing to write."
            ),
        ]
        for (error, expected) in cases {
            #expect(error.errorDescription == expected)
            #expect((error as Error).localizedDescription == expected)
            #expect(error.failureReason == nil)
            #expect(error.recoverySuggestion == nil)
            #expect(error.helpAnchor == nil)
            #expect((error as Error).isCancellation == false)
        }
        #expect(ProximaVectorIndexError.invalidDimension(1) != .invalidDimension(2))
        #expect(
            ProximaVectorIndexError.recordLimitExceeded(maximum: 1, actual: 2)
                != .recordLimitExceeded(maximum: 2, actual: 1)
        )
        #expect(
            ProximaVectorIndexError.snapshotBudgetExceeded(maximumBytes: 1, actualBytes: 2)
                != .snapshotBudgetExceeded(maximumBytes: 2, actualBytes: 1)
        )
        #expect(ProximaVectorIndexError.candidateFailure("a") != .persistenceFailure("a"))
    }
}

@Suite("Proxima Verification: initialization")
struct ProximaInitVerificationTests {
    @Test("Init exposes nonisolated dimension and configuration")
    func exposesConfiguration() throws {
        let index = try ProximaVectorIndexAdapter(dimension: 7, configuration: smallConfiguration)
        #expect(index.dimension == 7)
        #expect(index.configuration == smallConfiguration)
        let defaulted = try ProximaVectorIndexAdapter(dimension: 1)
        #expect(defaulted.configuration == .standard)
        #expect(defaulted.dimension == 1)
    }

    @Test("Init reports the exact configuration violation")
    func configurationMessages() {
        func message(_ configuration: ProximaVectorIndexConfiguration) -> ProximaVectorIndexError? {
            do {
                _ = try ProximaVectorIndexAdapter(dimension: 2, configuration: configuration)
                return nil
            } catch let error as ProximaVectorIndexError {
                return error
            } catch {
                return .candidateFailure("unexpected \(error)")
            }
        }
        #expect(message(.init(maximumConnections: Int.min)) ==
            .invalidConfiguration("maximumConnections must be at least 2"))
        #expect(message(.init(maximumConnections: Int.max / 2 + 1)) ==
            .invalidConfiguration("maximumConnections is too large"))
        #expect(message(.init(constructionSearchWidth: -1)) ==
            .invalidConfiguration("constructionSearchWidth must be positive"))
        #expect(message(.init(querySearchWidth: -1)) ==
            .invalidConfiguration("querySearchWidth must be positive"))
        // Dimension is validated before configuration.
        #expect(throws: ProximaVectorIndexError.invalidDimension(0)) {
            try ProximaVectorIndexAdapter(dimension: 0, configuration: .init(maximumConnections: 0))
        }
    }

    @Test("A fresh adapter is empty and searchable")
    func freshAdapterIsEmpty() async throws {
        let index = try makeIndex()
        #expect(await index.count == 0)
        #expect(try await index.search(VectorIndexQuery(vector: [1, 0], limit: 10)).isEmpty)
    }

    @Test("Adapter is usable through the vendor-neutral VectorIndex existential")
    func existentialConformance() async throws {
        let index: any ArchonMemory.VectorIndex = try makeIndex()
        #expect(index.dimension == 2)
        try await index.rebuild([VectorIndexRecord(id: id(1), vector: [1, 0])])
        try await index.upsert(id: id(2), vector: [0, 1])
        #expect(await index.count == 2)
        let hits = try await index.search(VectorIndexQuery(vector: [0, 1], limit: 1))
        #expect(hits.map(\.id) == [id(2)])
        #expect(try await index.remove(id: id(1)))
        #expect(await index.count == 1)
    }
}

@Suite("Proxima Verification: search semantics")
struct ProximaSearchVerificationTests {
    @Test("Similarity is 1 - cosine distance: identical, orthogonal, opposite")
    func similarityScale() async throws {
        let index = try makeIndex()
        try await index.rebuild([
            VectorIndexRecord(id: id(1), vector: [2, 0]),
            VectorIndexRecord(id: id(2), vector: [0, 3]),
            VectorIndexRecord(id: id(3), vector: [-1, 0]),
        ])
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 3))
        #expect(hits.map(\.id) == [id(1), id(2), id(3)])
        #expect(abs(hits[0].similarity - 1) < 1e-5)
        #expect(abs(hits[1].similarity) < 1e-5)
        #expect(abs(hits[2].similarity + 1) < 1e-5)
    }

    @Test("Equal similarities tie-break by ascending UUID string")
    func tieBreak() async throws {
        let index = try makeIndex()
        try await index.rebuild([
            VectorIndexRecord(id: id(9), vector: [1, 1]),
            VectorIndexRecord(id: id(3), vector: [1, 1]),
            VectorIndexRecord(id: id(5), vector: [1, 1]),
        ])
        let hits = try await index.search(VectorIndexQuery(vector: [1, 1], limit: 3))
        #expect(hits.map(\.id) == [id(3), id(5), id(9)])
    }

    @Test("Zero-magnitude vectors are accepted and score 0 similarity")
    func zeroVector() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [0, 0])
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 1))
        #expect(hits.map(\.id) == [id(1)])
        #expect(hits[0].similarity == 0)
        let zeroQuery = try await index.search(VectorIndexQuery(vector: [0, 0], limit: 1))
        #expect(zeroQuery.first?.similarity == 0)
    }

    @Test("Limit larger than the corpus returns every record; limit 1 returns the best")
    func limitBounds() async throws {
        let index = try makeIndex(dimension: 4)
        let records = randomRecords(12, dimension: 4, seed: 0x11)
        try await index.rebuild(records)
        let all = try await index.search(VectorIndexQuery(vector: records[0].vector, limit: 500))
        #expect(all.count == 12)
        #expect(Set(all.map(\.id)) == Set(records.map(\.id)))
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.similarity >= $1.similarity })
        let one = try await index.search(VectorIndexQuery(vector: records[0].vector, limit: 1))
        #expect(one.map(\.id) == [records[0].id])
    }

    @Test("Allow-lists with unknown IDs never broaden results")
    func allowListUnknownIDs() async throws {
        let index = try makeIndex()
        try await index.rebuild([
            VectorIndexRecord(id: id(1), vector: [1, 0]),
            VectorIndexRecord(id: id(2), vector: [0, 1]),
        ])
        let unknownOnly = try await index.search(
            VectorIndexQuery(vector: [1, 0], limit: 5, allowedIDs: [id(77), id(78)])
        )
        #expect(unknownOnly.isEmpty)
        let mixed = try await index.search(
            VectorIndexQuery(vector: [1, 0], limit: 5, allowedIDs: [id(2), id(77)])
        )
        #expect(mixed.map(\.id) == [id(2)])
    }

    @Test("Query validation: vector errors take precedence over limit errors")
    func queryValidationOrder() async throws {
        let index = try makeIndex()
        await #expect(throws: VectorIndexError.nonFiniteComponent) {
            _ = try await index.search(VectorIndexQuery(vector: [.nan, 0], limit: 1))
        }
        await #expect(throws: VectorIndexError.nonFiniteComponent) {
            _ = try await index.search(VectorIndexQuery(vector: [-.infinity, 0], limit: 1))
        }
        await #expect(throws: VectorIndexError.emptyVector) {
            _ = try await index.search(VectorIndexQuery(vector: [], limit: 999))
        }
        // Limit 0 with an invalid vector still fails validation.
        await #expect(throws: VectorIndexError.invalidDimension(expected: 2, actual: 3)) {
            _ = try await index.search(VectorIndexQuery(vector: [1, 0, 0], limit: 0))
        }
        await #expect(throws: VectorIndexError.invalidLimit(Int.max)) {
            _ = try await index.search(VectorIndexQuery(vector: [1, 0], limit: Int.max))
        }
    }
}

@Suite("Proxima Verification: mutation and rebuild")
struct ProximaMutationVerificationTests {
    @Test("Upsert replaces the vector so the old position no longer ranks it first")
    func upsertReplacesVector() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        try await index.upsert(id: id(2), vector: [0.9, 0.1])
        try await index.upsert(id: id(1), vector: [-1, 0])
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 2))
        #expect(hits.map(\.id) == [id(2), id(1)])
        #expect(await index.count == 2)
    }

    @Test("Rejected upserts leave the index unchanged")
    func rejectedUpsertIsNoop() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        await #expect(throws: VectorIndexError.nonFiniteComponent) {
            try await index.upsert(id: id(1), vector: [.nan, 1])
        }
        await #expect(throws: VectorIndexError.invalidDimension(expected: 2, actual: 1)) {
            try await index.upsert(id: id(2), vector: [1])
        }
        #expect(await index.count == 1)
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 5))
        #expect(hits.map(\.id) == [id(1)])
        #expect(abs(hits[0].similarity - 1) < 1e-5)
    }

    @Test("Remove deletes from search results and count")
    func removeHidesFromSearch() async throws {
        let index = try makeIndex()
        try await index.rebuild([
            VectorIndexRecord(id: id(1), vector: [1, 0]),
            VectorIndexRecord(id: id(2), vector: [0, 1]),
        ])
        #expect(try await index.remove(id: id(1)))
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 5))
        #expect(hits.map(\.id) == [id(2)])
        #expect(await index.count == 1)
        try await index.upsert(id: id(1), vector: [1, 0])
        #expect(try await index.search(VectorIndexQuery(vector: [1, 0], limit: 1)).map(\.id) == [id(1)])
    }

    @Test("Rebuild replaces rather than merges contents")
    func rebuildReplaces() async throws {
        let index = try makeIndex()
        try await index.rebuild([VectorIndexRecord(id: id(1), vector: [1, 0])])
        try await index.rebuild([VectorIndexRecord(id: id(2), vector: [1, 0])])
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 5))
        #expect(hits.map(\.id) == [id(2)])
        #expect(try await index.remove(id: id(1)) == false)
    }

    @Test("Rebuild rejects invalid vectors atomically with typed errors")
    func rebuildInvalidVectorsAtomic() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        let invalid: [(VectorIndexRecord, VectorIndexError)] = [
            (VectorIndexRecord(id: id(2), vector: []), .emptyVector),
            (VectorIndexRecord(id: id(2), vector: [1, 2, 3]), .invalidDimension(expected: 2, actual: 3)),
            (VectorIndexRecord(id: id(2), vector: [.infinity, 0]), .nonFiniteComponent),
        ]
        for (record, expected) in invalid {
            await #expect(throws: expected) {
                try await index.rebuild([VectorIndexRecord(id: id(3), vector: [0, 1]), record])
            }
            #expect(await index.count == 1)
        }
        let hits = try await index.search(VectorIndexQuery(vector: [0, 1], limit: 5))
        #expect(hits.map(\.id) == [id(1)])
    }

    @Test("rebuild(_:ceiling:) accepts exactly maxRecords and rejects one more")
    func rebuildCeilingBoundary() async throws {
        let index = try makeIndex(dimension: 3)
        let records = randomRecords(5, dimension: 3, seed: 0x22)
        try await index.rebuild(records, ceiling: ProximaResourceCeiling(maxRecords: 5))
        #expect(await index.count == 5)
        await #expect(throws: ProximaVectorIndexError.recordLimitExceeded(maximum: 4, actual: 5)) {
            try await index.rebuild(
                randomRecords(5, dimension: 3, seed: 0x23),
                ceiling: ProximaResourceCeiling(maxRecords: 4)
            )
        }
        #expect(await index.count == 5)
        let first = try await index.search(VectorIndexQuery(vector: records[0].vector, limit: 1))
        #expect(first.map(\.id) == [records[0].id])
        try await index.rebuild([], ceiling: ProximaResourceCeiling(maxRecords: 0))
        #expect(await index.count == 0)
    }

    @Test("Deterministic level seed yields identical rankings across instances")
    func seededDeterminism() async throws {
        let records = randomRecords(200, dimension: 8, seed: 0x33)
        let queries = randomRecords(5, dimension: 8, seed: 0x34)
        let a = try makeIndex(dimension: 8)
        let b = try makeIndex(dimension: 8)
        try await a.rebuild(records)
        try await b.rebuild(records)
        for query in queries {
            let left = try await a.search(VectorIndexQuery(vector: query.vector, limit: 10))
            let right = try await b.search(VectorIndexQuery(vector: query.vector, limit: 10))
            #expect(left == right)
            #expect(left.count == 10)
        }
    }
}

@Suite("Proxima Verification: persistence")
struct ProximaPersistenceVerificationTests {
    @Test("Persisted JSON is a decodable snapshot sorted by UUID string")
    func persistedFormat() async throws {
        let url = temporarySnapshotURL("format")
        defer { try? FileManager.default.removeItem(at: url) }
        let index = try makeIndex()
        try await index.upsert(id: id(3), vector: [0, 1])
        try await index.upsert(id: id(1), vector: [1, 0])
        try await index.upsert(id: id(2), vector: [1, 1])
        try await index.persist(to: url)
        let snapshot = try JSONDecoder().decode(
            ProximaVectorIndexSnapshot.self, from: Data(contentsOf: url)
        )
        #expect(snapshot.dimension == 2)
        #expect(snapshot.configuration == smallConfiguration)
        #expect(snapshot.records.map(\.id) == [id(1), id(2), id(3)])
        #expect(snapshot.records.map(\.vector) == [[1, 0], [1, 1], [0, 1]])
    }

    @Test("Snapshot content and byte size are independent of insertion order")
    func persistDeterministicBytes() async throws {
        let first = temporarySnapshotURL("order-a")
        let second = temporarySnapshotURL("order-b")
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let records = randomRecords(20, dimension: 2, seed: 0x44)
        let a = try makeIndex()
        let b = try makeIndex()
        try await a.rebuild(records)
        for record in records.reversed() { try await b.upsert(id: record.id, vector: record.vector) }
        try await a.persist(to: first)
        try await b.persist(to: second)
        let firstData = try Data(contentsOf: first)
        let secondData = try Data(contentsOf: second)
        // JSON object key order is not part of the contract; the decoded
        // snapshot (with sorted IDs) and its measured byte size are.
        #expect(firstData.count == secondData.count)
        let decodedFirst = try JSONDecoder().decode(ProximaVectorIndexSnapshot.self, from: firstData)
        let decodedSecond = try JSONDecoder().decode(ProximaVectorIndexSnapshot.self, from: secondData)
        #expect(decodedFirst == decodedSecond)
        #expect(decodedFirst.records.map(\.id.uuidString) == records.map(\.id.uuidString).sorted())
    }

    @Test("Persist creates intermediate directories and overwrites existing snapshots")
    func persistCreatesDirectoriesAndOverwrites() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("proxima-verify-dir-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a/b/snapshot.json")
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        try await index.persist(to: url)
        try await index.upsert(id: id(2), vector: [0, 1])
        try await index.persist(to: url)
        let snapshot = try JSONDecoder().decode(
            ProximaVectorIndexSnapshot.self, from: Data(contentsOf: url)
        )
        #expect(snapshot.records.map(\.id) == [id(1), id(2)])
    }

    @Test("persist(to:ceiling:) boundary: exact size writes, one byte less refuses")
    func persistCeilingBoundary() async throws {
        let url = temporarySnapshotURL("budget")
        defer { try? FileManager.default.removeItem(at: url) }
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        try await index.persist(to: url, ceiling: nil)
        let size = try Data(contentsOf: url).count
        try FileManager.default.removeItem(at: url)

        try await index.persist(to: url, ceiling: ProximaResourceCeiling(maxSnapshotBytes: size))
        #expect(try Data(contentsOf: url).count == size)
        try FileManager.default.removeItem(at: url)

        await #expect(throws: ProximaVectorIndexError.snapshotBudgetExceeded(
            maximumBytes: size - 1, actualBytes: size
        )) {
            try await index.persist(to: url, ceiling: ProximaResourceCeiling(maxSnapshotBytes: size - 1))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Persist failures on non-file URLs and unwritable paths are typed")
    func persistFailures() async throws {
        let index = try makeIndex()
        await #expect(throws: ProximaVectorIndexError.persistenceFailure(
            "The snapshot URL must be a file URL."
        )) {
            try await index.persist(to: URL(string: "https://example.com/s.json")!, ceiling: .standard)
        }
        // A regular file where a parent directory must be created.
        let blocker = temporarySnapshotURL("blocker")
        defer { try? FileManager.default.removeItem(at: blocker) }
        try Data("x".utf8).write(to: blocker)
        do {
            try await index.persist(to: blocker.appendingPathComponent("child.json"))
            Issue.record("Expected a persistence failure.")
        } catch let error as ProximaVectorIndexError {
            guard case .persistenceFailure = error else {
                Issue.record("Unexpected error \(error)")
                return
            }
        }
    }

    @Test("Restore replaces current contents with the snapshot")
    func restoreReplaces() async throws {
        let url = temporarySnapshotURL("replace")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = try makeIndex()
        try await source.upsert(id: id(1), vector: [1, 0])
        try await source.persist(to: url)
        let target = try makeIndex()
        try await target.upsert(id: id(2), vector: [0, 1])
        try await target.restore(from: url)
        #expect(await target.count == 1)
        let hits = try await target.search(VectorIndexQuery(vector: [0, 1], limit: 5))
        #expect(hits.map(\.id) == [id(1)])
    }

    @Test("Restore keeps the adapter's own configuration")
    func restoreKeepsConfiguration() async throws {
        let url = temporarySnapshotURL("config")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = try ProximaVectorIndexAdapter(dimension: 2, configuration: .standard)
        try await source.upsert(id: id(1), vector: [1, 0])
        try await source.persist(to: url)
        let target = try makeIndex()
        try await target.restore(from: url)
        #expect(target.configuration == smallConfiguration)
        #expect(await target.count == 1)
    }

    @Test("Restoring an invalid snapshot fails typed and keeps the serving index")
    func restoreInvalidSnapshotsAtomic() async throws {
        let url = temporarySnapshotURL("invalid")
        defer { try? FileManager.default.removeItem(at: url) }
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])

        let duplicate = ProximaVectorIndexSnapshot(
            dimension: 2,
            configuration: smallConfiguration,
            records: [
                VectorIndexRecord(id: id(2), vector: [0, 1]),
                VectorIndexRecord(id: id(2), vector: [1, 1]),
            ]
        )
        try JSONEncoder().encode(duplicate).write(to: url)
        await #expect(throws: ProximaVectorIndexError.persistenceFailure(
            VectorIndexError.duplicateID(id(2)).localizedDescription
        )) {
            try await index.restore(from: url)
        }

        let wrongVector = ProximaVectorIndexSnapshot(
            dimension: 2,
            configuration: smallConfiguration,
            records: [VectorIndexRecord(id: id(3), vector: [1, 0, 0])]
        )
        try JSONEncoder().encode(wrongVector).write(to: url)
        await #expect(throws: ProximaVectorIndexError.persistenceFailure(
            VectorIndexError.invalidDimension(expected: 2, actual: 3).localizedDescription
        )) {
            try await index.restore(from: url)
        }

        try Data("{}".utf8).write(to: url)
        do {
            try await index.restore(from: url)
            Issue.record("Expected a persistence failure.")
        } catch let error as ProximaVectorIndexError {
            guard case .persistenceFailure = error else {
                Issue.record("Unexpected error \(error)")
                return
            }
        }

        #expect(await index.count == 1)
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 5))
        #expect(hits.map(\.id) == [id(1)])
    }
}

@Suite("Proxima Verification: migration and recovery")
struct ProximaMigrationVerificationTests {
    @Test("Migrate ceilings: exact record and byte budgets succeed, one less fails")
    func migrateCeilingBoundaries() async throws {
        let records = randomRecords(6, dimension: 3, seed: 0x55)
        let source = VerificationSource(records: records)
        let probe = try makeIndex(dimension: 3)
        let report = try await probe.migrate(from: source)
        #expect(report == ProximaMigrationReport(indexed: 6, skipped: 0, bytes: report.bytes))

        let index = try makeIndex(dimension: 3)
        let exact = try await index.migrate(
            from: source,
            ceiling: ProximaResourceCeiling(maxRecords: 6, maxSnapshotBytes: report.bytes)
        )
        #expect(exact == report)
        #expect(await index.count == 6)

        let fresh = try makeIndex(dimension: 3)
        await #expect(throws: ProximaVectorIndexError.recordLimitExceeded(maximum: 5, actual: 6)) {
            try await fresh.migrate(from: source, ceiling: ProximaResourceCeiling(maxRecords: 5))
        }
        await #expect(throws: ProximaVectorIndexError.snapshotBudgetExceeded(
            maximumBytes: report.bytes - 1, actualBytes: report.bytes
        )) {
            try await fresh.migrate(
                from: source,
                ceiling: ProximaResourceCeiling(maxRecords: 6, maxSnapshotBytes: report.bytes - 1)
            )
        }
        #expect(await fresh.count == 0)
    }

    @Test("Skipped records do not count against the record ceiling")
    func skippedRecordsExcludedFromCeiling() async throws {
        let good = randomRecords(2, dimension: 2, seed: 0x66)
        let source = VerificationSource(records: good + [
            VectorIndexRecord(id: UUID(), vector: [1, 2, 3]),
            VectorIndexRecord(id: UUID(), vector: [.infinity, 0]),
        ])
        let index = try makeIndex()
        let report = try await index.migrate(from: source, ceiling: ProximaResourceCeiling(maxRecords: 2))
        #expect(report.indexed == 2)
        #expect(report.skipped == 2)
        #expect(await index.count == 2)
    }

    @Test("Migrating an empty source clears the index and reports zero")
    func migrateEmptySource() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        let report = try await index.migrate(from: VerificationSource(records: []))
        #expect(report.indexed == 0)
        #expect(report.skipped == 0)
        #expect(report.bytes > 0)
        #expect(await index.count == 0)
    }

    @Test("Migrate fails closed on duplicate IDs and source errors")
    func migrateFailuresKeepOldIndex() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        await #expect(throws: VectorIndexError.duplicateID(id(2))) {
            try await index.migrate(from: VerificationSource(records: [
                VectorIndexRecord(id: id(2), vector: [0, 1]),
                VectorIndexRecord(id: id(2), vector: [1, 1]),
            ]))
        }
        await #expect(throws: ArchonMemoryError.memoryNotFound(id(9))) {
            try await index.migrate(from: FailingSource(error: .memoryNotFound(id(9))))
        }
        #expect(await index.count == 1)
        let hits = try await index.search(VectorIndexQuery(vector: [1, 0], limit: 5))
        #expect(hits.map(\.id) == [id(1)])
    }

    @Test("Migrate from LocalVectorStore excludes soft-deleted and embedding-less rows")
    func migrateFromDurableStoreRespectsDeletion() async throws {
        let store = try LocalVectorStore(inMemory: true)
        try await store.saveBatch(items: [
            MemoryItem(id: id(1), memory: "keep", vector: [1, 0], userId: "u"),
            MemoryItem(id: id(2), memory: "deleted", vector: [0, 1], userId: "u"),
            MemoryItem(id: id(3), memory: "no embedding", userId: "u"),
            MemoryItem(id: id(4), memory: "wrong dimension", vector: [1, 0, 0], userId: "u"),
        ])
        try await store.delete(id: id(2))
        let index = try makeIndex()
        let report = try await index.migrate(from: store)
        #expect(report.indexed == 1)
        #expect(report.skipped == 1)
        let hits = try await index.search(VectorIndexQuery(vector: [0, 1], limit: 5))
        #expect(hits.map(\.id) == [id(1)])
    }

    @Test("restoreOrRebuild recovers from a missing or dimension-mismatched snapshot")
    func restoreOrRebuildFallbacks() async throws {
        let url = temporarySnapshotURL("fallback")
        defer { try? FileManager.default.removeItem(at: url) }
        let fallback = VerificationSource(records: [
            VectorIndexRecord(id: id(1), vector: [1, 0]),
            VectorIndexRecord(id: id(2), vector: [0]),
        ])

        let missing = try makeIndex()
        #expect(try await missing.restoreOrRebuild(snapshot: url, fallback: fallback))
        #expect(await missing.count == 1)

        let wide = try makeIndex(dimension: 3)
        try await wide.upsert(id: id(5), vector: [1, 0, 0])
        try await wide.persist(to: url)
        let mismatched = try makeIndex()
        #expect(try await mismatched.restoreOrRebuild(snapshot: url, fallback: fallback))
        let hits = try await mismatched.search(VectorIndexQuery(vector: [1, 0], limit: 5))
        #expect(hits.map(\.id) == [id(1)])

        let nonFile = try makeIndex()
        #expect(try await nonFile.restoreOrRebuild(
            snapshot: URL(string: "https://example.com/s.json")!, fallback: fallback
        ))
        #expect(await nonFile.count == 1)
    }

    @Test("restoreOrRebuild enforces the standard ceiling and keeps the old index")
    func restoreOrRebuildStandardCeiling() async throws {
        let limit = ProximaResourceCeiling.standard.maxRecords
        let oversized = VerificationSource(records: (0...limit).map {
            VectorIndexRecord(id: UUID(), vector: [Float($0 % 7) + 1])
        })
        let index = try makeIndex(dimension: 1)
        try await index.upsert(id: id(1), vector: [1])
        await #expect(throws: ProximaVectorIndexError.recordLimitExceeded(
            maximum: limit, actual: limit + 1
        )) {
            try await index.restoreOrRebuild(snapshot: temporarySnapshotURL("absent"), fallback: oversized)
        }
        #expect(await index.count == 1)
    }

    @Test("restoreOrRebuild propagates fallback errors and cancellation")
    func restoreOrRebuildPropagates() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        await #expect(throws: ArchonMemoryError.memoryNotFound(id(4))) {
            try await index.restoreOrRebuild(
                snapshot: temporarySnapshotURL("absent"),
                fallback: FailingSource(error: .memoryNotFound(id(4)))
            )
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await index.restoreOrRebuild(
                snapshot: temporarySnapshotURL("absent"),
                fallback: VerificationSource(records: [])
            )
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(await index.count == 1)
    }

    @Test("A pre-cancelled migrate never reads the source or mutates the index")
    func migratePreCancelled() async throws {
        let index = try makeIndex()
        try await index.upsert(id: id(1), vector: [1, 0])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await index.migrate(from: FailingSource(error: .memoryNotFound(id(8))))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await index.count == 1)
    }
}

@Suite("Proxima Verification: concurrency")
struct ProximaConcurrencyVerificationTests {
    @Test("Concurrent upserts from many tasks all land and stay searchable")
    func concurrentUpserts() async throws {
        let index = try makeIndex(dimension: 8)
        let records = randomRecords(200, dimension: 8, seed: 0x77)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for record in records {
                group.addTask { try await index.upsert(id: record.id, vector: record.vector) }
            }
            try await group.waitForAll()
        }
        #expect(await index.count == 200)
        try await assertCountMatchesSearchable(index, probes: records)
    }

    @Test("Concurrent rebuilds either succeed or fail busy, never interleave")
    func concurrentRebuilds() async throws {
        let index = try makeIndex(dimension: 8)
        let a = randomRecords(150, dimension: 8, seed: 0x88)
        let b = randomRecords(150, dimension: 8, seed: 0x99)
        async let first = outcome { try await index.rebuild(a) }
        async let second = outcome { try await index.rebuild(b) }
        let errors = await [first, second]
        for error in errors.compactMap({ $0 }) {
            #expect(error as? ProximaVectorIndexError == .busy)
        }
        #expect(errors.contains { $0 == nil })
        let servesA = try await !index.search(
            VectorIndexQuery(vector: a[0].vector, limit: 1, allowedIDs: [a[0].id])
        ).isEmpty
        let servesB = try await !index.search(
            VectorIndexQuery(vector: b[0].vector, limit: 1, allowedIDs: [b[0].id])
        ).isEmpty
        #expect(servesA != servesB)
        #expect(await index.count == 150)
        try await assertCountMatchesSearchable(index, probes: servesA ? a : b)
    }

    // Regression: an upsert suspended on the old HNSW index while a rebuild
    // swapped in a replacement used to record the ID in `records` without it
    // existing in the serving index (count 1, search 0).
    @Test("Upsert racing a rebuild never desynchronizes count from search")
    func upsertRacingRebuild() async throws {
        for trial in 0..<20 {
            let index = try makeIndex(dimension: 8)
            try await index.rebuild(randomRecords(50, dimension: 8, seed: UInt64(trial) + 1))
            let raced = randomRecords(1, dimension: 8, seed: UInt64(trial) + 1_000)[0]
            let upsert = Task { () -> Error? in
                do {
                    try await index.upsert(id: raced.id, vector: raced.vector)
                    return nil
                } catch {
                    return error
                }
            }
            await Task.yield()
            try await index.rebuild([])
            if let error = await upsert.value {
                #expect(error as? ProximaVectorIndexError == .busy)
            }
            try await assertCountMatchesSearchable(index, probes: [raced])
        }
    }

    // Regression: a remove suspended across a rebuild used to drop the ID from
    // `records` while the rebuilt index still served it.
    @Test("Remove racing a rebuild never desynchronizes count from search")
    func removeRacingRebuild() async throws {
        for trial in 0..<20 {
            let index = try makeIndex(dimension: 8)
            let records = randomRecords(50, dimension: 8, seed: UInt64(trial) + 2_000)
            try await index.rebuild(records)
            let target = records[0]
            let remove = Task { () -> Error? in
                do {
                    _ = try await index.remove(id: target.id)
                    return nil
                } catch {
                    return error
                }
            }
            await Task.yield()
            try await index.rebuild([target])
            if let error = await remove.value {
                #expect(error as? ProximaVectorIndexError == .busy)
            }
            try await assertCountMatchesSearchable(index, probes: [target])
        }
    }

    @Test("Searches concurrent with mutations return valid, sorted results")
    func searchDuringMutation() async throws {
        let index = try makeIndex(dimension: 4)
        let records = randomRecords(100, dimension: 4, seed: 0xAA)
        try await index.rebuild(records)
        let allIDs = Set(records.map(\.id))
        try await withThrowingTaskGroup(of: [VectorIndexMatch].self) { group in
            for record in records.prefix(30) {
                group.addTask {
                    _ = try await index.remove(id: record.id)
                    return []
                }
                group.addTask {
                    try await index.search(VectorIndexQuery(vector: record.vector, limit: 10))
                }
            }
            for try await hits in group {
                #expect(hits.count <= 10)
                #expect(Set(hits.map(\.id)).isSubset(of: allIDs))
                #expect(zip(hits, hits.dropFirst()).allSatisfy { $0.similarity >= $1.similarity })
                #expect(hits.allSatisfy { (-1...1).contains($0.similarity) })
            }
        }
        #expect(await index.count == 70)
    }
}
