<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="ArchonKit for search, context and memory on Apple platforms">
</p>

ArchonKit is a modular Swift SDK for search, request context and durable memory
on Apple platforms.

## Products

| Product | Purpose |
| --- | --- |
| [`ArchonSearch`](Documentation/reference/products/search.md) | Search, web extraction, grounding and citations |
| [`ArchonContext`](Documentation/reference/products/context.md) | Assemble bounded, request-scoped context |
| [`ArchonMemory`](Documentation/reference/products/memory.md) | Store and retrieve durable memory |
| [`ArchonCore`](Documentation/reference/products/core.md) | Shared capabilities, permissions and policies |

## Add the package

Add `https://github.com/VM451/ArchonKit.git` to your Xcode project or Swift
package. Select the products your target uses. Memory also depends on Context
and Core. Search depends on Core. Memory and Search use GRDB for SQLite
persistence.

```swift
import ArchonContext

struct RequestDetails: ContextContributor {
    let id = "request.details"

    func makeContextFragment() async throws -> ContextFragment {
        ContextFragment(
            id: id,
            source: "host",
            content: "The user is reviewing release notes."
        )
    }
}

func makeContext() async throws -> ContextSnapshot {
    let builder = ContextBuilder(contributors: [RequestDetails()])
    return try await builder.snapshot(budget: ContextBudget(maxTokens: 512))
}
```

See the [integration guide](Documentation/how-to/add-archon.md) for Search and
Memory examples.

## Requirements

Swift 6.4, iOS 27, macOS 27 or visionOS 27. Use Xcode 27 or later for Apple
platform builds.

## Boundaries

<p align="center">
  <img src="./assets/readme/diagram-architecture.svg" width="100%" alt="Search, Context and Memory share Core. Memory also uses Context, and Memory and Search use GRDB.">
</p>

Context is temporary. Memory owns durable records and rebuildable indexes.
Search can access the web, so the host must choose when network access is
allowed. CloudKit sync is opt-in and requires host configuration.

## Documentation

- [Product reference](Documentation/reference/products.md)
- [Architecture](Documentation/explanation/architecture.md)
- [Local-first boundaries](Documentation/explanation/local-first-boundaries.md)
- [Validation guide](Documentation/how-to/validate-a-release.md)
- [Changes and migration history](CHANGELOG.md)

Report vulnerabilities privately using [SECURITY.md](SECURITY.md).
