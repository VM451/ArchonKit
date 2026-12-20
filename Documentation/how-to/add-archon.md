# Add ArchonKit to an application

Add `https://github.com/VM451/ArchonKit.git` in Xcode or to your package
dependencies. Pin a release tag or commit for reproducible builds.

Select the products your target imports. Core supplies shared policies. Memory
also uses Context, and Memory and Search use GRDB.

## Search

Public web search sends a query to a remote search service. Ask for the host's
permission before calling it.

```swift
import ArchonSearch

func searchWeb(_ query: String) async throws -> [SearchResult] {
    let client = ArchonSearchClient(configuration: .onDevice())
    return try await client.search(query)
}
```

The on-device configuration performs processing locally. Web search still
requires a network connection.

## Context

Register `ContextContributor` values with `ContextBuilder` and call
`snapshot(budget:)` for a bounded request context. The [Context guide](../reference/products/context.md)
describes ordering, cancellation and budgets.

## Memory

Choose an app-owned database path and scope records to the relevant user.

```swift
import ArchonMemory

func savePreference(databasePath: String, userID: String) async throws {
    let memory = try await ArchonClient(config: ArchonConfig(databasePath: databasePath))
    try await memory.add(memory: "Prefers concise answers", userId: userID)
}
```

The default embedding provider uses Apple Foundation Models where available.
Supply a compatible provider when the host requires another implementation.
CloudKit sync and Spotlight indexing require explicit configuration and host
permissions.

Run the [package checks](validate-a-release.md), then verify permissions and
entitlements in the consuming app.
