# Configure network access

Web search requires a network request even when parsing and ranking happen
on the device. The host decides whether a request may leave the device.

For a local workspace, configure the allowed root and use a local-only request.

```swift
import Foundation
import ArchonSearch

func searchWorkspace(_ directory: URL, query: String) async throws -> SearchResponse {
    let engine = ArchonSearch(localWorkspaceRoots: [directory])
    let provider = ArchonSearchProvider(engine: engine)
    let request = SearchRequest(
        query: query,
        source: .localWorkspace(directoryPath: directory.path),
        networkPolicy: .localOnly
    )
    return try await provider.search(request)
}
```

For web discovery, explicitly select a network source and `networkAllowed`.
Inspect `SearchResponse.usedNetwork` when presenting the result. Optional
SearXNG and Crawl4AI endpoints are configured by the host through
`ArchonSearchConfiguration`. Review those endpoints before sending queries.

CloudKit synchronization in Memory is opt-in. The host owns the container,
entitlements, permissions and account state.
