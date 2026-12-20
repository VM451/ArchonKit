# Competitive Analysis & Architecture Convergence

ArchonMemory extracts the strongest user outcomes from memory products while
preserving a stricter local-native boundary: the durable memory core runs
in-process through Swift on Apple platforms, and cloud models or CloudKit sync
are explicit host-controlled extensions. This is not a claim that every
competitor feature or every model can run locally.

## How to compare the products

Capability evidence answers whether a product advertises or ships a feature.
Local qualification asks whether the core behavior runs on the user's Apple
device through native Swift/SwiftPM without a required service or separate
local server. Independent user-pull evidence is required before a feature is
called “user-loved.” The full evidence, confidence, and quality gates are in
the earlier whole-SDK competitor registry, which is outside this checkout.

## Signature feature comparison

| Capability | ArchonMemory | Mem0 | Supermemory | Zep | Letta | CrewAI Memory |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| Local native Swift core | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Automatic extraction | ✅ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ |
| Deduplication / contradiction handling | ✅ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ |
| Temporal facts / invalidation | ✅ | ⚠️ | ⚠️ | ✅ | ⚠️ | ⚠️ |
| Working-memory blocks | ✅ | ⚠️ | ⚠️ | ⚠️ | ✅ | ⚠️ |
| Scoped hybrid retrieval | ✅ | ✅ | ✅ | ✅ | ⚠️ | ✅ |
| Profile/context synthesis | ✅ | ⚠️ | ✅ | ⚠️ | ⚠️ | ⚠️ |
| Local persistence / audit | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |

Legend: ✅ available and qualifying · ⚠️ partial or adapter-dependent · ❌ no
local-native equivalent. Detailed capability evidence remains in the
earlier whole-SDK competitor registry, which is outside this checkout.

## ArchonMemory capability map

| Capability | ArchonKit implementation | Boundary and evidence |
| --- | --- | --- |
| Durable facts | GRDB/SQLite-backed `MemoryItem` lifecycle with history and deletion | Application-owned; package tests cover update/delete and reopen behavior |
| Working memory | `CoreMemoryBlock` and `CoreMemoryManager` | Explicitly separate from durable memory and request context |
| Temporal truth | Validity windows, supersession, versions, and graph relations | Must pass contradiction, invalidation, migration, and recovery tests |
| Retrieval | FTS5, dense vectors, filters, recency/importance, and optional `VectorIndex` | The durable store remains authoritative and derived indexes are rebuildable |
| Profile/context synthesis | Document ingestion, summaries, provenance, and `ArchonContext` contributors | No implicit inference or source deletion; user scope and audit are explicit |
| Sync | Optional CloudKit boundary | Sync is not required for local operation and remains host/configuration-owned |
| Model support | Apple Foundation Models and explicit host-supplied provider protocols | Credentials and model-family adapters belong to the consuming app |

## Historical index evidence

The following measurements describe an earlier version that included the
Proxima adapter. That adapter is no longer shipped. The referenced benchmark
and scorecard files were outside the package checkout and are unavailable here.

The historical memory/index benchmark
compared the vector store, the Proxima adapter and RecallKit on 2,000- and 10,000-record workloads. At 10k x 64 on the arm64
macOS package host, the Proxima adapter reached `Recall@10 = 1.000` with
`efSearch=256` and `0.73 / 0.75 ms` median/p95 query latency.

At embedding scale (10k x 384), the vector store's batched scoring held
steady p95 `9.1 ms` with `Recall@10 = 1.000`, beating Wax 36605ff on the
identical workload (12.9 ms steady p95, 6.4x slower ingest). On iPhone 16,
the Proxima adapter held `Recall@10 = 1.000` from `efSearch=64` up
(`0.99 ms` p95) and beat USearch's recall-1.0 point 2.8x. The
[original notes](https://github.com/VM451/ArchonKit/blob/3aa9c4852704df540161be5a2fa33340f8b59ed5/Sources/ArchonMemory/Documentation.docc/Articles/CompetitorComparison.md) retain the earlier context.

The quality scorecard requires
Recall@10 of at least `0.99`, no worse equivalent p95 latency, bounded memory,
correct persistence/recovery/deletion/migration, no privacy regression, and
consuming-app/device evidence before a replacement becomes the default.
The earlier device evidence covered latency and recall. The remaining gates stayed open.

## Design principles

- Reuse Apple frameworks and qualifying Swift packages behind ArchonKit-owned
  contracts; do not copy competitor code or expose vendor types by default.
- Keep extraction, temporal validity, scopes, forgetting, export, audit, and
  durable storage as ArchonKit-owned semantics.
- Keep vectors and indexes replaceable; indexes may store IDs/vectors but not
  ArchonKit lifecycle or permission state.
- Never imply that CloudKit, a cloud model, or a hosted memory service is
  required for the local core.
