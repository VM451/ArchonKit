# Dependency ownership

GRDB is the package's only direct third-party dependency. Search and Memory
use it for local persistence. Core and Context have no third-party dependencies.

| Product | Direct dependencies |
| --- | --- |
| `ArchonCore` | None |
| `ArchonContext` | `ArchonCore` |
| `ArchonMemory` | `ArchonCore`, `ArchonContext`, GRDB |
| `ArchonSearch` | `ArchonCore`, GRDB |

Keep provider credentials, network authorization and platform entitlements in
the consuming app. Use vendor-neutral contracts for host-supplied services.
