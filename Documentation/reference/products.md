# Product reference

| Product | Boundary |
| --- | --- |
| [ArchonCore](products/core.md) | Shared capabilities, permissions, logging and policy |
| [ArchonContext](products/context.md) | Deterministic, bounded request context |
| [ArchonMemory](products/memory.md) | Durable memory, retrieval and optional sync |
| [ArchonSearch](products/search.md) | Search, extraction, grounding and citations |

Each library is available as a SwiftPM product. Context and Search depend on
Core. Memory depends on Core and Context. Memory and Search use GRDB.
