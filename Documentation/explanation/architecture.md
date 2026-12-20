# System architecture

ArchonKit provides independently adoptable Swift libraries.

| Library | Owns | Direct dependencies |
| --- | --- | --- |
| `ArchonCore` | Shared policies, capabilities and errors | None |
| `ArchonContext` | Request context assembly and budgets | Core |
| `ArchonMemory` | Durable records, retrieval and indexes | Core, Context, GRDB |
| `ArchonSearch` | Search, extraction and citations | Core, GRDB |

The host composes search results and memory with context contributors when
needed. It owns permissions, credentials and user-facing authorization. Memory's
local store is authoritative. Context snapshots are request-scoped.

See [dependency ownership](dependency-ownership.md) and
[local-first boundaries](local-first-boundaries.md).
