# ArchonKit example app

`archon-example-app` is a SwiftUI host for validating the model-library slice
of ArchonKit with real package boundaries. It runs directly on macOS; iOS and
visionOS validation require a consuming Xcode application.

## Run

```bash
swift run archon-example-app
```

## What it covers

- installed-model library and storage views;
- file import and macOS drag-and-drop for compatible model artifacts;
- MLX-focused Hugging Face discovery, filtering, compatibility, and revision
  checks;
- real download lifecycle behavior: pause, resume, retry, redownload, delete,
  and select;
- model-library App Intents, App Shortcuts, and installed-model entities;
- Apple Foundation Model chat when the host device supports it, with an
  unavailable state when it does not.

## Boundary

This is a SwiftPM example host, not a signed production `.app`. The consuming
application still owns credentials, entitlements, privacy usage descriptions,
permissions, lifecycle forwarding, and any custom model-generation adapters.

The example intentionally exercises the model-library and system-model slice.
Memory, search, MCP, sandbox, and computer-use integrations remain host-owned
composition decisions documented in the [root README](../README.md).
