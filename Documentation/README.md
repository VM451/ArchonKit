# ArchonKit documentation

This is the cross-product documentation set for ArchonKit. It is organized by
the job each page performs, so start with the section that matches your task.

| Section | Purpose | Start here when you need to… |
| --- | --- | --- |
| [Tutorials](tutorials/) | Guided end-to-end learning paths | Build your first local model flow |
| [How-to guides](how-to/) | Task-oriented integration recipes | Add a capability to an application |
| [Reference](reference/) | Exact product boundaries and contracts | Check products, models, states, policies, or commands |
| [Explanation](explanation/) | Architecture and design rationale | Understand why a boundary exists |
| [Decisions](decisions/) | Migration and historical records | Understand what changed and why |
| [Diagrams](diagrams/) | Product flow diagrams | See how a product works at a glance |

## Recommended reading paths

### New application

1. [Add ArchonKit and choose products](how-to/add-archon.md)
2. [Read the supported model policy](reference/supported-models.md)
3. [Inspect and install a first local model](tutorials/first-local-model.md)
4. [Choose product boundaries](reference/products.md)
5. [Forward lifecycle and permissions](how-to/host-lifecycle.md)

### On-device inference

Use [ArchonInference](reference/products/inference.md) for exported Apple Core
AI models first, or local GGUF through llama.cpp when Core AI cannot be
selected. It is an opt-in product and is not included in `ArchonFull`.

### Memory, search, and agents

- [ArchonMemory product guide](reference/products/memory.md)
- [ArchonSearch product guide](reference/products/search.md)
- [ArchonAgent product guide](reference/products/agent.md)
- [Build a realtime voice + vision agent](how-to/realtime-voice-agent.md)
- [Integrate MCP connectivity](how-to/integrate-mcp.md)

### Release validation

Use [Validate a release](how-to/validate-a-release.md) when preparing a package
change. The broader evidence report lives in
[`VERIFICATION_REPORT.md`](../VERIFICATION_REPORT.md).

## Documentation rules

- Keep one canonical home for each contract; link instead of duplicating text.
- Mark behavior as local, network-dependent, host-supplied, optional, or
  unavailable whenever that distinction affects privacy or correctness.
- Keep examples minimal, compilable, credential-free, and safe to paste.
- Update documentation when a public path, product, dependency, default, or
  failure contract changes.
- Do not turn a device-specific measurement into a platform-wide guarantee.

The concise product map is in the repository [README](../README.md#products).
