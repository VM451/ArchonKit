<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="ArchonKit — a modular, local-first Swift SDK for building native AI features on Apple platforms">
</p>

<p align="center">
  <a href="https://www.swift.org"><img src="https://img.shields.io/badge/Swift-6.4-orange?logo=swift" alt="Swift 6.4"></a>
  <a href="https://developer.apple.com"><img src="https://img.shields.io/badge/platforms-iOS%2027%20%C2%B7%20macOS%2027%20%C2%B7%20visionOS%2027-blue" alt="iOS 27, macOS 27, visionOS 27"></a>
  <a href="https://github.com/VM451/ArchonKit/actions/workflows/ci.yml"><img src="https://github.com/VM451/ArchonKit/actions/workflows/ci.yml/badge.svg" alt="Swift Package CI"></a>
</p>

ArchonKit is a modular, local-first Swift SDK for building native AI features
on Apple platforms. It covers model lifecycle, agent graphs, context assembly,
durable memory, search, sandboxed tools, MCP, semantic computer use, visual
perception, durable automation, inference, and SwiftUI model surfaces as
independently adoptable SwiftPM products.

Import only the modules your app needs. Credentials, entitlements, permissions,
and external-service decisions stay with the consuming application.

## Products

Choose the smallest product that owns the capability you need. `ArchonFull` is
an optional convenience facade; `ArchonInference` and `ArchonMemoryProxima`
remain explicit opt-ins. Standalone SVG lockups and compact marks for every
product live in [`assets/products/`](assets/products/).

| Mark | Product | Use it for |
| --- | --- | --- |
| <img src="./assets/products/icons/archon-core.svg" width="36" alt="ArchonCore logo"> | [`ArchonCore`](Documentation/reference/products/core.md) | Shared capabilities, policy, errors, and logging |
| <img src="./assets/products/icons/archon-models.svg" width="36" alt="ArchonModels logo"> | [`ArchonModels`](Documentation/reference/products/models.md) | Model catalogs, downloads, and lifecycle |
| <img src="./assets/products/icons/archon-agent.svg" width="36" alt="ArchonAgent logo"> | [`ArchonAgent`](Documentation/reference/products/agent.md) | Agent graphs, tools, guardrails, and realtime |
| <img src="./assets/products/icons/archon-context.svg" width="36" alt="ArchonContext logo"> | [`ArchonContext`](Documentation/reference/products/context.md) | Request context and token budgets |
| <img src="./assets/products/icons/archon-memory.svg" width="36" alt="ArchonMemory logo"> | [`ArchonMemory`](Documentation/reference/products/memory.md) | Durable memory, retrieval, and optional sync |
| <img src="./assets/products/icons/archon-memory-proxima.svg" width="36" alt="ArchonMemoryProxima logo"> | [`ArchonMemoryProxima`](Documentation/reference/products/memory-proxima.md) | Optional dense-vector index adapter |
| <img src="./assets/products/icons/archon-search.svg" width="36" alt="ArchonSearch logo"> | [`ArchonSearch`](Documentation/reference/products/search.md) | Search, crawl, rerank, and citations |
| <img src="./assets/products/icons/archon-sandbox.svg" width="36" alt="ArchonSandbox logo"> | [`ArchonSandbox`](Documentation/reference/products/sandbox.md) | Capability-restricted WebKit workspaces |
| <img src="./assets/products/icons/archon-connect.svg" width="36" alt="ArchonConnect logo"> | [`ArchonConnect`](Documentation/reference/products/connect.md) | Permissioned MCP tools and transports |
| <img src="./assets/products/icons/archon-computer-use.svg" width="36" alt="ArchonComputerUse logo"> | [`ArchonComputerUse`](Documentation/reference/products/computer-use.md) | Semantic host actions and approvals |
| <img src="./assets/products/icons/archon-vision.svg" width="36" alt="ArchonVision logo"> | [`ArchonVision`](Documentation/reference/products/vision.md) | Visual frames, OCR, labels, and screen capture |
| <img src="./assets/products/icons/archon-automation.svg" width="36" alt="ArchonAutomation logo"> | [`ArchonAutomation`](Documentation/reference/products/automation.md) | Durable schedules, triggers, and recovery |
| <img src="./assets/products/icons/archon-models-ui.svg" width="36" alt="ArchonModelsUI logo"> | [`ArchonModelsUI`](Documentation/reference/products/models-ui.md) | SwiftUI model browser and library |
| <img src="./assets/products/icons/archon-inference.svg" width="36" alt="ArchonInference logo"> | [`ArchonInference`](Documentation/reference/products/inference.md) | Optional on-device inference selection |
| <img src="./assets/products/icons/archon-full.svg" width="36" alt="ArchonFull logo"> | [`ArchonFull`](Documentation/reference/products/full.md) | Convenience umbrella re-export |

### Developer tools

| Mark | Tool | Use it for |
| --- | --- | --- |
| <img src="./assets/products/icons/archon-model.svg" width="36" alt="archon-model logo"> | `archon-model` | Offline model inspection and preparation |
| <img src="./assets/products/icons/archon-example-app.svg" width="36" alt="archon-example-app logo"> | `archon-example-app` | SwiftUI host for package validation |

## Quick start

Add the package in Xcode or in `Package.swift`:

```swift
// For development; pin a tag or commit for production.
.package(url: "https://github.com/VM451/ArchonKit.git", branch: "main")
```

Import the smallest product set that owns the capability:

```swift
import ArchonCore
import ArchonModels

// Discover local MLX models already on disk — no network, no cloud.
let catalog = MLXModelCatalog(provider: LocalModelCatalog(locations: [directory]))
let models = try await catalog.search(
    ModelSearchRequest(
        query: "",
        runtime: .mlx,
        format: .mlx,
        compatibleOnly: true,
        device: ArchonDeviceCapabilities.current
    )
)
```

Inspect and import only after validation; the library stages the artifact
before its atomic install:

```swift
let library = ModelLibrary.makeDefault()
let inspection = try await library.inspectArtifact(at: artifactURL)
let installed = try await library.importArtifact(at: artifactURL)
```

Follow the full walkthrough in
[`Documentation/tutorials/first-local-model.md`](Documentation/tutorials/first-local-model.md),
or run the macOS example host:

```bash
swift run archon-example-app
```

## How it fits together

<p align="center">
  <img src="./assets/readme/diagram-architecture.svg" width="100%" alt="ArchonKit system map showing product modules on device and explicit host-approved external exits">
</p>

`ArchonCore` is the shared foundation. The other libraries sit behind focused
product boundaries, while `ArchonFull` re-exports the base graph for apps that
want one import. Network, cloud, MCP, web, and sync paths cross explicit
host-approved gates and fail closed when the host does not allow them.

## Design boundaries

- **Local-first by default.** Inference, memory, and search can run on device;
  external adapters are explicit opt-ins.
- **Apple-first.** Use Apple platform capabilities where they already solve the
  problem, and adapt only the missing contract.
- **Typed and bounded.** Swift 6 strict concurrency, typed failures, resource
  limits, and deny-by-default capability grants are part of the product surface.

## Compatibility

- Swift 6.4; iOS 27, macOS 27, and visionOS 27.
- MLX and Metal-backed products require an Xcode 27+ toolchain.
- `ArchonInference` and `ArchonMemoryProxima` are opt-in products and are not
  included in `ArchonFull`.
- The example target is a SwiftPM host, not a signed `.app`. iOS and visionOS
  validation require a consuming Xcode application with the right entitlements,
  privacy descriptions, permissions, and lifecycle forwarding.

## Documentation

- [`Documentation/README.md`](Documentation/README.md) — documentation index
- [`Documentation/reference/products.md`](Documentation/reference/products.md) — complete product reference
- [`Documentation/reference/supported-models.md`](Documentation/reference/supported-models.md) — model discovery and family policy
- [`Documentation/how-to/add-archon.md`](Documentation/how-to/add-archon.md) — add ArchonKit to an application
- [`Examples/README.md`](Examples/README.md) — example-host scope and boundaries
- [`CHANGELOG.md`](CHANGELOG.md) — changes and migration notes

## Security

Report vulnerabilities privately through [`SECURITY.md`](SECURITY.md). Do not
publish exploit details in a public issue.

## License

No `LICENSE` file is published in this repository yet; treat the code as
all-rights-reserved until one lands.
