# ArchonSandbox — Verification Report

Branch `devin/verification-archonsandbox-4b24fe25`, based on `4b24fe25ff85d85d7c2a944bd361dc5407a48301`.
All evidence below was generated in this verification session.

## Status: partial

- 373 of 382 inventoried public symbols are mapped to a test that asserts observable behavior.
- 9 symbols are **not** covered because of platform limits (L1–L3 below). They are listed, not skipped silently.
- 9 product bugs were found, reproduced by a failing test, and fixed.
- The tests could not be executed on macOS on this VM (L2); every executed result comes from the iOS 27 simulator.

## Purpose of the product

`ArchonSandbox` renders and executes untrusted, model-generated web content inside a `WKWebView` served from an in-memory
virtual workspace over a private `sandbox://app/` scheme. It provides:

- value models: `SandboxWorkspace`, `SandboxFile`, `SandboxConfiguration`, scopes and capability grants, events, audit records, errors;
- the `SandboxEngine` actor: evaluator binding, bridge-message handling, tool registration and authorization, capability decisions, DOM patches, WASM loading, bounded event and audit buffers;
- security logic: `SandboxCSPBuilder`, `SandboxScriptBridge`, `SandboxRequestGate`, `SandboxURLSchemeHandler`, `SandboxWasmPolicy`, `SandboxIsolationLevel`;
- agent integration: `AgenticBridge`, `ToolRegistryActor`, `ArchonSandboxAgentTools`, `SemanticDOMExtractor`, `SandboxExecutionProvider`;
- sync: `CloudKitSyncEngine`, `SyncOfflineQueue`, `AssetChunkManager`, `WorkspaceCRDT`;
- SwiftUI/WebKit UI: `ArchonSandboxView` (`SandboxView`), `NativeSandboxRepresentable`, `SandboxViewController`, `SandboxDeveloperOverlay`, `SandboxIsolationDisclosureView`.

## How the inventory was built

1. A public-access symbol graph of the `ArchonSandbox` target (`ArchonSandbox.symbols.json`, built with the Xcode 27 RC toolchain for macOS) contains 3,928 entries.
2. 3,546 entries are synthesized or inherited members from other modules (for example SwiftUI `View` modifiers on the product's views). They are excluded: they are not this product's API.
3. The remaining **382** symbols declared by `ArchonSandbox` are the inventory: types, protocols, initializers, methods, properties, enum cases, error cases, and configuration options.
4. Each symbol was mapped mechanically to `@Test` functions whose body references the member (and whose file references the owning type). Rows with one match or no match were then reviewed by hand. Rows marked *indirect* are exercised only through an integration test, not called directly.

Caveat: the mapping shows that an asserting test references the symbol. No line-coverage tool was run, and rows with several matches were not individually re-read.

## Commands and results

| Command | Result |
|---|---|
| `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonSandbox` | `Build complete!` (exit 0) |
| `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonSandboxTests` | `Build complete!` (exit 0); one pre-existing warning at `ArchonSandboxEdgeCasesTests.swift:24:13` |
| Direct execution of the macOS `.xctest` bundle | Fails to load: `Symbol not found: _$sSo10CKDatabaseC8CloudKitE5_saveySo12CKRecordZoneCAFYaKF` (host is macOS 26.6.2; the bundle needs macOS 27 CloudKit) |
| `xcodebuild test -skipMacroValidation -scheme ArchonSandboxScratch -destination 'platform=iOS Simulator,id=<iPhone 17, iOS 27>' -derivedDataPath .dd` | `Test run with 182 tests in 20 suites passed`, `** TEST SUCCEEDED **` |

The simulator run uses a scratch Swift package outside the repository whose `Sources/ArchonCore`, `Sources/ArchonSandbox`, and
`Tests/ArchonSandboxTests` point at this repository's directories, with the same strict-concurrency setting. It exists only
because `Package.swift` may not be edited and the full package cannot be tested on this host. Nothing from it is committed.

Baseline before this work, in the same simulator setup: 77 tests in 14 suites passed.

## Tests added

105 `@Test` functions (several parameterized) in four new files:

| File | `@Test` count | Scope |
|---|---|---|
| `VerificationCoreModelTests.swift` | 31 | files, workspace, errors, events, audit, scopes, grants, configuration, isolation levels, execution values, tool authorization, WASM policy |
| `VerificationEngineTests.swift` | 29 | `SandboxEngine` lifecycle, bridge messages, limits, tools, capability audit, DOM patches, WASM, `SandboxExecutionProvider` timeouts and cancellation |
| `VerificationBridgeSyncTests.swift` | 37 | `AgenticBridge`, tool registry, agent tools, semantic DOM, `DOMPatcher`, CSP, bootstrap script, request gate, chunking, offline queue, CRDT |
| `VerificationWebKitIntegrationTests.swift` | 8 | iOS only: `SandboxURLSchemeHandler`, `SandboxViewController`, live `WKWebView` hosting of the representable and views |

Test doubles, all for external I/O only:

- a recording closure passed to `SandboxEngine.bindEvaluator` in place of a web view's JavaScript evaluator;
- `FakeSchemeTask`, standing in for WebKit's private `WKURLSchemeTask` object;
- `RecordingAuditSink`, an `ArchonAuditSink` that stores events.

No type of the product is mocked. The hosted tests use a real `WKWebView`.

## Edge cases proven

- **Limits:** 256 KiB bridge-message cap, 32 outstanding tool calls, 500-record event and audit buffers, 200-record controller buffers, 8 MiB agent-tool file limit (inclusive boundary), 512-byte request-path limit (inclusive boundary), 64,000-token DOM budget including `Int.max` and `Int.min`.
- **Invalid input:** malformed and wrong-typed bridge JSON, scalar tool arguments, empty scripts, zero/negative/NaN/infinite timeouts, path traversal (`..`, `%2e%2e`, backslash, NUL, empty components), foreign schemes and hosts, missing parameters for every agent tool, non-positive chunk sizes.
- **Lifecycle:** unbound and deallocated engine, evaluator rebinding, tool replace/unregister, queue enqueue → fail → retry → complete → clear, controller readiness and error state.
- **Concurrency and cancellation:** 100 concurrent tool registrations, 150 concurrent enqueues with duplicates, provider cancellation, timeout with an evaluator that ignores cancellation.
- **Security, end to end in a real web view:** host CSP present in the live document, `localStorage` and `window.open` denied by default, navigation to `https://` cancelled, page console output and tool calls crossing the bridge, DOM/CSS/JS patches applied to the real DOM.

## Bugs fixed

Each bug has a regression test that failed before the fix and passes after it.

| ID | Reproducing test | Expected | Actual before fix | Fix |
|---|---|---|---|---|
| SBX-1 | `TOOL_CALL with non-container arguments is serialized as a JSON fragment instead of crashing the host` | A page sending `arguments: "text"`, `42`, `true`, or `null` is handled | Process crashed: `NSInvalidArgumentException … Invalid top-level type in JSON write` (not catchable by `try?`) | `SandboxEngine.swift`: pass `.fragmentsAllowed` to `JSONSerialization.data` |
| SBX-2 | `Provider timeout is enforced even when the evaluator ignores cancellation` | A 0.2 s timeout returns in about 0.2 s | Returned after about 4.04 s, when the evaluator finished | `SandboxExecutionProvider.swift`: first-result-wins race instead of a task group that awaits the evaluator |
| SBX-3 | `Provider rejects empty scripts and non-positive or non-finite timeouts without evaluating` | NaN and infinite timeouts are rejected as invalid requests | Trap: `Double value cannot be converted to _Int128 because it is outside the representable range` | `SandboxExecutionProvider.swift`: require `timeout.isFinite && timeout > 0` |
| SBX-4 | `Tool confirmations report UTF-8 byte counts, matching the workspace listing` | `"héllo 👍"` is reported as 11 bytes | Character counts were reported as "bytes" (3 failing expectations) | `ArchonSandboxAgentTools.swift`: use `utf8.count` |
| SBX-5 | `injectCSP cannot be displaced behind page scripts or into a comment by a decoy <head>` | The host CSP tag precedes all page content | The tag was inserted after the first literal `<head>` anywhere, for example inside a comment after the page's own `<script>`, leaving the page with no policy | `SandboxCSPBuilder.swift`: always insert at document start, after a leading doctype only |
| SBX-6 | `chunkData falls back to the default chunk size for non-positive sizes instead of trapping` | No crash for `chunkSize <= 0` | Traps: `Double value cannot be converted to Int because it is either infinite or NaN`, `Range requires lowerBound <= upperBound` | `AssetChunkManager.swift`: fall back to `defaultChunkSize`; integer chunk count |
| SBX-7 | `reassembleChunks rejects missing, duplicated, and inconsistent chunk sets` | Incomplete or duplicated chunk sets throw | Returned truncated or doubled data (70, 80, 90, 130 bytes for a 100-byte asset) without error | `AssetChunkManager.swift`: require indices `0..<totalChunks` exactly once and a matching `byteCount` |
| SBX-8 | `The 404 document escapes the requested path and carries the host CSP` | The 404 page shows the path as text and is governed by the host CSP | The percent-decoded path was reflected as raw HTML (`<img … onerror=…>`) with no CSP, in the sandbox origin | `SandboxURLSchemeHandler.swift`: HTML-escape the path and pass the page through `injectCSP` |
| SBX-9 | `loadWasmModule compiles a workspace module in a real WKWebView and reports compile failures` | A valid module loads through the product's own evaluator | Always failed: `WKErrorDomain Code=5 "JavaScript execution returned a result of an unsupported type"` (the loader evaluated to a Promise) | `SandboxEngine.swift`: the loader records its outcome under a one-shot key and the engine polls it (30 s limit); evaluators that resolve the load themselves behave as before |

Behavior changes a caller can notice: `injectCSP` now emits its own `<head>` block at the start of the document instead of reusing the page's; `reassembleChunks` throws `SandboxError.serializationFailed` for incomplete sets; `loadWasmModule` evaluates more than one script.

## Observations not changed

- `WorkspaceCRDT.merge` keeps the local file when two versions have equal timestamps and different content, so two replicas do not converge. The behavior is pinned by `merge applies per-file last-write-wins, keeps local-only files, and resolves workspace fields by recency`. Changing it is a design decision.
- `AgenticBridge.applyAgentCodePatch` decides success by searching the response for the substring `"success":false`. A successful patch whose result text contains that substring is reported as failed.
- `CloudKitSyncEngine.syncWorkspace` stores the workspace in its cache before validating it. Read from source only; it could not be executed (L1).
- The bootstrap script delivers `TOOL_CALL` results to `window.__handleAgentResponse`, which the page must define itself.

## Unavoidable limitations

- **L1 — CloudKit (6 symbols, uncovered).** `CloudKitSyncEngine` and its five members cannot be instantiated in a test process: `CKContainer(identifier:)` terminates it with `In order to use CloudKit, your process must have a com.apple.developer.icloud-services entitlement` (observed in the simulator; the attempted test was removed because it kills the runner). Covering it needs an entitled host app with an iCloud account, or an injectable database seam, which would be an API change. The logic it delegates to (`WorkspaceCRDT`, `SyncOfflineQueue`, `AssetChunkManager`) is covered.
- **L2 — macOS execution (2 symbols uncovered; suite not run on macOS).** The macOS test bundle does not load on this macOS 26 host. `NativeSandboxRepresentable.makeNSView` and `updateNSView` were therefore not executed; the iOS equivalents run in the hosted tests. `VerificationWebKitIntegrationTests.swift` compiles for iOS only.
- **L3 — media capture (1 symbol, uncovered).** `Coordinator.webView(_:requestMediaCapturePermissionFor:…)` needs a `WKSecurityOrigin` and `WKFrameInfo` that only WebKit creates in response to a real camera or microphone request, which the simulator test process cannot trigger. The configuration it reads (`SandboxConfiguration.allows(.camera)` / `.microphone`) is covered.
- The SwiftUI `body` of the three views is verified only by hosting them and checking that they lay out and, for `ArchonSandboxView`, that exactly one `WKWebView` loads `sandbox://app/index.html`. Pixel output and interaction with the developer overlay are not tested.
- visionOS was not run.

## API coverage matrix

Status: `covered` = referenced by an asserting test; `indirect` = exercised only through the hosted integration test; `limitation Lx` = not covered, see above.
Numbers refer to the test index below the table.

| Symbol | Kind | Status | Tests |
|---|---|---|---|
| `AgentPatchResult` | struct | covered | 4, 84 |
| `AgentPatchResult.errorDescription` | property | covered | 4, 98, 84 |
| `AgentPatchResult.executionTimeMs` | property | covered | 4, 98, 84 |
| `AgentPatchResult.init(from:)` | init | covered | 4, 84 |
| `AgentPatchResult.init(isSuccess:executionTimeMs:rawOutput:errorDescription:)` | init | covered | 4, 84 |
| `AgentPatchResult.isSuccess` | property | covered | 4, 98, 84 |
| `AgentPatchResult.rawOutput` | property | covered | 4, 98, 84 |
| `AgenticBridge` | class | covered | 109, 100, 76, 77 +3 |
| `AgenticBridge.applyAgentCodePatch(jsDelta:cssDelta:)` | method | covered | 77, 98, 174 |
| `AgenticBridge.captureSemanticDOM(maxTokens:)` | method | covered | 100, 76, 77, 174 |
| `AgenticBridge.captureSemanticJSON(maxTokens:)` | method | covered | 100, 76, 77 |
| `AgenticBridge.executeTool(name:argumentsJSON:)` | method | covered | 77, 78 |
| `AgenticBridge.getToolDefinitions()` | method | covered | 78 |
| `AgenticBridge.init(engine:auditSink:)` | init | covered | 100, 76, 77, 98 +2 |
| `AgenticBridge.registerTool(_:)` | method | covered | 77, 78, 174 |
| `ArchonSandboxAgentTools` | struct | covered | 1, 3, 2, 84 +1 |
| `ArchonSandboxAgentTools.handleToolCall(workspace:toolName:argumentsJSON:)` | type.method | covered | 3, 2, 94 |
| `ArchonSandboxAgentTools.toolsJSONSchemaString()` | type.method | covered | 1, 94 |
| `ArchonSandboxView` | struct | covered | 172 |
| `ArchonSandboxView.body` | property | covered | 26, 176, 175, 177 |
| `ArchonSandboxView.init(workspace:configuration:)` | init | covered | 172 |
| `AssetChunkManager` | enum | covered | 17, 14, 9, 10 +7 |
| `AssetChunkManager.ChunkDescriptor` | struct | covered | 102, 110 |
| `AssetChunkManager.ChunkDescriptor.byteCount` | property | covered | 102, 110 |
| `AssetChunkManager.ChunkDescriptor.checksum` | property | covered | 102, 110 |
| `AssetChunkManager.ChunkDescriptor.chunkIndex` | property | covered | 102, 110 |
| `AssetChunkManager.ChunkDescriptor.init(from:)` | init | covered | 102 |
| `AssetChunkManager.ChunkDescriptor.totalChunks` | property | covered | 102, 110 |
| `AssetChunkManager.chunkData(_:chunkSize:)` | type.method | covered | 14, 9, 10, 27 +5 |
| `AssetChunkManager.defaultChunkSize` | type.property | covered | 102 |
| `AssetChunkManager.reassembleChunks(_:)` | type.method | covered | 14, 9, 10, 27 +4 |
| `ClosureAgentTool` | struct | covered | 6, 44, 52, 53 +14 |
| `ClosureAgentTool.authorizationRequirement` | property | covered | 52, 131, 160 |
| `ClosureAgentTool.description` | property | covered | 6, 44, 52, 53 +17 |
| `ClosureAgentTool.execute(argumentsJSON:)` | method | covered | 6, 53, 50, 96 +7 |
| `ClosureAgentTool.init(name:description:parametersSchemaJSON:authorizationRequirement:handler:)` | init | covered | 6, 44, 52, 53 +14 |
| `ClosureAgentTool.name` | property | covered | 6, 37, 36, 44 +59 |
| `ClosureAgentTool.parametersSchemaJSON` | property | covered | 6, 53, 78, 84 +1 |
| `CloudKitSyncEngine` | class | limitation L1 | — |
| `CloudKitSyncEngine.fetchLatestWorkspace(id:)` | method | limitation L1 | — |
| `CloudKitSyncEngine.getCachedWorkspace(id:)` | method | limitation L1 | — |
| `CloudKitSyncEngine.init(containerIdentifier:)` | init | limitation L1 | — |
| `CloudKitSyncEngine.setupZone()` | method | limitation L1 | — |
| `CloudKitSyncEngine.syncWorkspace(_:)` | method | limitation L1 | — |
| `DOMPatcher` | enum | covered | 12, 47, 48, 89 +4 |
| `DOMPatcher.PatchMode` | enum | covered | 93 |
| `DOMPatcher.PatchMode.innerHTML` | enum.case | covered | 12, 93, 151, 174 |
| `DOMPatcher.PatchMode.outerHTML` | enum.case | covered | 12, 93, 151 |
| `DOMPatcher.generateCSSPatchScript(css:styleTagID:)` | type.method | covered | 12, 47, 48, 79 +1 |
| `DOMPatcher.generateJSPatchScript(jsCode:)` | type.method | covered | 47, 85, 151 |
| `DOMPatcher.generateSubtreePatchScript(selector:newHTML:mode:)` | type.method | covered | 12, 47, 48, 93 +1 |
| `FoundationModelToolDefinition` | struct | covered | 78, 84 |
| `FoundationModelToolDefinition.description` | property | covered | 77, 78, 96, 97 +1 |
| `FoundationModelToolDefinition.init(from:)` | init | covered | 84 |
| `FoundationModelToolDefinition.init(name:description:parametersSchemaJSON:)` | init | covered | 78, 84 |
| `FoundationModelToolDefinition.name` | property | covered | 77, 78, 96, 97 +8 |
| `FoundationModelToolDefinition.parametersSchemaJSON` | property | covered | 78, 84 |
| `InProcessWebKitExecutionProvider` | class | covered | 50, 168, 152, 154 +3 |
| `InProcessWebKitExecutionProvider.execute(_:)` | method | covered | 53, 50, 159, 152 +4 |
| `InProcessWebKitExecutionProvider.init(engine:)` | init | covered | 50, 152, 154, 153 +2 |
| `InProcessWebKitExecutionProvider.isNetworkDependent` | property | covered | 50, 152 |
| `InProcessWebKitExecutionProvider.isolationLevel` | property | covered | 50, 152 |
| `IsolationLevel` | enum | covered | 120 |
| `IsolationLevel.inProcessWebKit` | enum.case | covered | 50, 120, 119, 152 |
| `IsolationLevel.init(rawValue:)` | init | covered | 122, 113, 126, 120 +1 |
| `IsolationLevel.localProcess` | enum.case | covered | 120 |
| `IsolationLevel.remoteContainer` | enum.case | covered | 120, 119 |
| `IsolationLevel.remoteMicroVM` | enum.case | covered | 120 |
| `NativeSandboxRepresentable` | struct | covered | 25, 26, 174, 178 |
| `NativeSandboxRepresentable.Coordinator` | class | indirect | 174 |
| `NativeSandboxRepresentable.Coordinator.userContentController(_:didReceive:)` | method | indirect | 174 |
| `NativeSandboxRepresentable.Coordinator.webView(_:decidePolicyFor:decisionHandler:)` | method | indirect | 174 |
| `NativeSandboxRepresentable.Coordinator.webView(_:requestMediaCapturePermissionFor:initiatedByFrame:type:decisionHandler:)` | method | limitation L3 | — |
| `NativeSandboxRepresentable.init(controller:)` | init | covered | 25, 174, 178 |
| `NativeSandboxRepresentable.makeCoordinator()` | method | indirect | 174 |
| `NativeSandboxRepresentable.makeNSView(context:)` | method | limitation L2 | — |
| `NativeSandboxRepresentable.updateNSView(_:context:)` | method | limitation L2 | — |
| `SandboxAgentTool` | protocol | covered | 7 |
| `SandboxAgentTool.authorizationRequirement` | property | covered | 7 |
| `SandboxAgentTool.description` | property | covered | 20, 7 |
| `SandboxAgentTool.execute(argumentsJSON:)` | method | covered | 7 |
| `SandboxAgentTool.name` | property | covered | 20, 19, 18, 7 |
| `SandboxAgentTool.parametersSchemaJSON` | property | covered | 7 |
| `SandboxAuditFilter` | struct | covered | 34, 35, 32, 33 +1 |
| `SandboxAuditFilter.all` | type.property | covered | 34, 113, 120 |
| `SandboxAuditFilter.apply(to:)` | method | covered | 34, 35, 32, 33 +1 |
| `SandboxAuditFilter.capability` | property | covered | 32, 33, 113 |
| `SandboxAuditFilter.init(outcome:capability:)` | init | covered | 35, 33, 113 |
| `SandboxAuditFilter.matches(_:)` | method | covered | 113, 128, 115 |
| `SandboxAuditFilter.outcome` | property | covered | 35, 33, 113 |
| `SandboxAuditOutcome` | enum | covered | 113 |
| `SandboxAuditOutcome.allowed` | enum.case | covered | 35, 33, 37, 45 +6 |
| `SandboxAuditOutcome.denied` | enum.case | covered | 35, 33, 37, 113 +2 |
| `SandboxAuditOutcome.error` | enum.case | covered | 35, 42, 117, 122 +6 |
| `SandboxAuditOutcome.init(rawValue:)` | init | covered | 122, 113, 126, 120 +1 |
| `SandboxAuditRecord` | struct | covered | 113, 165 |
| `SandboxAuditRecord.capability` | property | covered | 32, 33, 113, 165 +2 |
| `SandboxAuditRecord.event` | property | covered | 31, 117, 113, 146 +8 |
| `SandboxAuditRecord.init(event:outcome:capability:recordedAt:)` | init | covered | 113, 165 |
| `SandboxAuditRecord.outcome` | property | covered | 35, 33, 113, 165 +4 |
| `SandboxAuditRecord.recordedAt` | property | covered | 113, 165, 161 |
| `SandboxCSPBuilder` | enum | covered | 11, 23, 38, 70 +9 |
| `SandboxCSPBuilder.buildPolicy(configuration:)` | type.method | covered | 11, 38, 70, 73 +3 |
| `SandboxCSPBuilder.injectCSP(into:configuration:)` | type.method | covered | 23, 69, 71, 104 +2 |
| `SandboxCapabilityGrant` | struct | covered | 39, 40, 43, 41 +5 |
| `SandboxCapabilityGrant.expiresAt` | property | covered | 39, 114, 130, 161 |
| `SandboxCapabilityGrant.init(permission:scope:expiresAt:)` | init | covered | 39, 40, 43, 41 +5 |
| `SandboxCapabilityGrant.isValid(at:)` | method | covered | 39, 114 |
| `SandboxCapabilityGrant.permission` | property | covered | 39, 40, 43, 41 +10 |
| `SandboxCapabilityGrant.scope` | property | covered | 39, 40, 43, 41 +7 |
| `SandboxConfiguration` | struct | covered | 13, 22, 21, 11 +45 |
| `SandboxConfiguration.allowNetworkAccess` | property | covered | 22, 70, 72, 99 +7 |
| `SandboxConfiguration.allowedPermissions` | property | covered | 13, 39, 40, 43 +15 |
| `SandboxConfiguration.allowedSandboxToolNames` | property | covered | 44, 52, 61, 115 +8 |
| `SandboxConfiguration.allowedSchemes` | property | covered | 22, 73, 99, 115 +2 |
| `SandboxConfiguration.allows(_:)` | method | covered | 13, 7, 39, 40 +7 |
| `SandboxConfiguration.allows(_:scope:at:)` | method | covered | 13, 7, 39, 40 +7 |
| `SandboxConfiguration.allowsURLScheme(_:)` | method | covered | 22, 72, 137 |
| `SandboxConfiguration.capabilityGrants` | property | covered | 39, 40, 43, 41 +5 |
| `SandboxConfiguration.cornerRadius` | property | covered | 115, 118 |
| `SandboxConfiguration.customCSP` | property | covered | 11, 99, 105, 115 +3 |
| `SandboxConfiguration.default` | type.property | covered | 13, 22, 11, 23 +19 |
| `SandboxConfiguration.developer` | type.property | covered | 21, 55, 118, 123 +2 |
| `SandboxConfiguration.developerModeEnabled` | property | covered | 21, 115, 118, 123 +1 |
| `SandboxConfiguration.effectiveAllowedSchemes` | property | covered | 22, 115, 137 |
| `SandboxConfiguration.enableWebAssembly` | property | covered | 11, 38, 46, 70 +8 |
| `SandboxConfiguration.enableWebGPU` | property | covered | 115, 118, 123 |
| `SandboxConfiguration.init(allowNetworkAccess:allowedPermissions:enableWebAssembly:enableWebGPU:cornerRadius:maxMemoryMB:customCSP:developerModeEnabled:allowedSchemes:isInspectable:watchdogCheckIntervalSeconds:allowedSandboxToolNames:capabilityGrants:)` | init | covered | 70, 72, 99, 81 +3 |
| `SandboxConfiguration.isInspectable` | property | covered | 21, 115, 118, 123 +3 |
| `SandboxConfiguration.isolationDisclosure` | property | covered | 54, 115, 123 |
| `SandboxConfiguration.isolationLevel` | property | covered | 50, 54, 56, 55 +5 |
| `SandboxConfiguration.maxMemoryMB` | property | covered | 21, 36, 62, 115 +3 |
| `SandboxConfiguration.secure` | type.property | covered | 21, 71, 123, 149 |
| `SandboxConfiguration.watchdogCheckIntervalSeconds` | property | covered | 115, 118 |
| `SandboxDeveloperOverlay` | struct | covered | 172 |
| `SandboxDeveloperOverlay.Tab` | enum | covered | 172 |
| `SandboxDeveloperOverlay.Tab.audit` | enum.case | covered | 172 |
| `SandboxDeveloperOverlay.Tab.console` | enum.case | covered | 172 |
| `SandboxDeveloperOverlay.Tab.dom` | enum.case | covered | 172 |
| `SandboxDeveloperOverlay.Tab.files` | enum.case | covered | 19, 29, 67, 65 +11 |
| `SandboxDeveloperOverlay.Tab.id` | property | covered | 176, 174, 172 |
| `SandboxDeveloperOverlay.Tab.init(rawValue:)` | init | covered | 172 |
| `SandboxDeveloperOverlay.body` | property | covered | 176, 175, 177 |
| `SandboxDeveloperOverlay.controller` | property | covered | 173, 174, 178, 172 |
| `SandboxDeveloperOverlay.init(controller:)` | init | covered | 172 |
| `SandboxEngine` | class | covered | 37, 45, 42, 46 +30 |
| `SandboxEngine.applyCSSPatch(_:)` | method | covered | 151, 174 |
| `SandboxEngine.applyDOMPatch(selector:html:mode:)` | method | covered | 151, 174 |
| `SandboxEngine.applyJSPatch(_:)` | method | covered | 151, 174 |
| `SandboxEngine.auditRecords()` | method | covered | 37, 45, 42, 165 +6 |
| `SandboxEngine.auditStream` | property | covered | 165 |
| `SandboxEngine.bindEvaluator(_:)` | method | covered | 45, 42, 46, 52 +9 |
| `SandboxEngine.checkCapability(_:scope:at:)` | method | covered | 37, 161, 173 |
| `SandboxEngine.configuration` | property | covered | 11, 23, 40, 43 +37 |
| `SandboxEngine.dispatchFunctionCall(name:args:)` | method | covered | 51, 159, 162, 164 +2 |
| `SandboxEngine.emitAudit(_:)` | method | covered | 165 |
| `SandboxEngine.emitEvent(_:)` | method | covered | 49, 166, 173 |
| `SandboxEngine.evaluateScript(_:)` | method | covered | 167, 173 |
| `SandboxEngine.eventStream` | property | covered | 36, 44, 49, 166 |
| `SandboxEngine.getRegisteredToolNames()` | method | covered | 53, 78, 159 |
| `SandboxEngine.getTool(named:)` | method | covered | 53, 159 |
| `SandboxEngine.getWorkspace()` | method | covered | 36, 62, 149, 171 +1 |
| `SandboxEngine.handleIncomingJSON(_:)` | method | covered | 36, 44, 52, 60 +11 |
| `SandboxEngine.init(workspace:configuration:)` | init | covered | 37, 45, 42, 46 +29 |
| `SandboxEngine.loadWasmModule(_:)` | method | covered | 45, 42, 46, 169 +3 |
| `SandboxEngine.registerTool(_:)` | method | covered | 44, 52, 53, 61 +10 |
| `SandboxEngine.removeTool(named:)` | method | covered | 53, 159 |
| `SandboxEngine.unbindEvaluator()` | method | covered | 149, 167 |
| `SandboxEngine.updateFile(_:)` | method | covered | 36, 62, 171, 148 |
| `SandboxEngine.updateWorkspace(_:)` | method | covered | 149 |
| `SandboxError` | enum | covered | 21, 20, 10, 51 +19 |
| `SandboxError.cloudKitSyncError(_:)` | enum.case | covered | 116 |
| `SandboxError.crdtConflict(_:)` | enum.case | covered | 116 |
| `SandboxError.cspViolation(_:)` | enum.case | covered | 116 |
| `SandboxError.description` | property | covered | 20, 7, 52, 53 +15 |
| `SandboxError.engineDeallocated` | enum.case | covered | 20, 77, 116, 167 +3 |
| `SandboxError.entryPointMissing(_:)` | enum.case | covered | 116 |
| `SandboxError.executionFailed(_:)` | enum.case | covered | 20, 116 |
| `SandboxError.fileNotFound(_:)` | enum.case | covered | 116 |
| `SandboxError.invalidExecutionRequest(_:)` | enum.case | covered | 50, 76, 116, 154 |
| `SandboxError.invalidScheme(_:)` | enum.case | covered | 116 |
| `SandboxError.memoryLimitExceeded(usedMB:limitMB:)` | enum.case | covered | 20, 116 |
| `SandboxError.securityViolation(_:)` | enum.case | covered | 116, 164 |
| `SandboxError.serializationFailed(_:)` | enum.case | covered | 116, 163 |
| `SandboxError.timeout(_:)` | enum.case | covered | 20, 78, 116, 119 +3 |
| `SandboxError.toolExecutionFailed(toolName:reason:)` | enum.case | covered | 78, 116 |
| `SandboxError.toolNotFound(_:)` | enum.case | covered | 20, 78, 96, 116 |
| `SandboxEvent` | enum | covered | 28, 36, 44, 49 +10 |
| `SandboxEvent.LifecycleState` | enum | covered | 122 |
| `SandboxEvent.LifecycleState.error` | enum.case | covered | 35, 42, 117, 122 +6 |
| `SandboxEvent.LifecycleState.init(rawValue:)` | init | covered | 122, 113, 126, 120 +1 |
| `SandboxEvent.LifecycleState.initializing` | enum.case | covered | 49, 117, 122, 149 +6 |
| `SandboxEvent.LifecycleState.ready` | enum.case | covered | 117, 122, 113, 149 +1 |
| `SandboxEvent.LifecycleState.reloading` | enum.case | covered | 117, 122, 149 |
| `SandboxEvent.LifecycleState.terminated` | enum.case | covered | 117, 122, 149 |
| `SandboxEvent.LogLevel` | enum | covered | 122, 146 |
| `SandboxEvent.LogLevel.<(_:_:)` | func.op | covered | 148, 145, 166, 165 |
| `SandboxEvent.LogLevel.debug` | enum.case | covered | 117, 122, 146 |
| `SandboxEvent.LogLevel.error` | enum.case | covered | 35, 42, 117, 122 +6 |
| `SandboxEvent.LogLevel.info` | enum.case | covered | 49, 117, 122, 146 |
| `SandboxEvent.LogLevel.init(rawValue:)` | init | covered | 122, 113, 126, 120 +1 |
| `SandboxEvent.LogLevel.warning` | enum.case | covered | 28, 117, 122, 146 +1 |
| `SandboxEvent.capabilityDecision(permission:scope:allowed:timestamp:)` | enum.case | covered | 37, 117, 161 |
| `SandboxEvent.consoleLog(level:message:timestamp:)` | enum.case | covered | 28, 49, 59, 117 +2 |
| `SandboxEvent.customMessage(name:payload:)` | enum.case | covered | 49, 117, 146, 147 +5 |
| `SandboxEvent.domMutation(summary:targetSelector:timestamp:)` | enum.case | covered | 28, 117, 146 |
| `SandboxEvent.init(from:)` | init | covered | 117 |
| `SandboxEvent.lifecycle(_:)` | enum.case | covered | 49, 117, 113, 149 +5 |
| `SandboxEvent.summary` | property | covered | 28, 117, 146 |
| `SandboxEvent.toolCall(id:toolName:argumentsJSON:)` | enum.case | covered | 28, 44, 61, 117 +4 |
| `SandboxEvent.uncaughtError(message:stackTrace:)` | enum.case | covered | 28, 36, 44, 49 +10 |
| `SandboxExecutionProvider` | protocol | covered | 152 |
| `SandboxExecutionProvider.execute(_:)` | method | covered | 159, 152, 154, 153 +2 |
| `SandboxExecutionProvider.isNetworkDependent` | property | covered | 152 |
| `SandboxExecutionProvider.isolationLevel` | property | covered | 152 |
| `SandboxExecutionRequest` | struct | covered | 50, 119, 152, 154 +3 |
| `SandboxExecutionRequest.init(from:)` | init | covered | 119 |
| `SandboxExecutionRequest.init(script:timeout:)` | init | covered | 50, 119, 152, 154 +3 |
| `SandboxExecutionRequest.script` | property | covered | 52, 47, 51, 50 +12 |
| `SandboxExecutionRequest.timeout` | property | covered | 116, 119, 160, 152 +4 |
| `SandboxExecutionResult` | struct | covered | 119 |
| `SandboxExecutionResult.duration` | property | covered | 119 |
| `SandboxExecutionResult.init(from:)` | init | covered | 119 |
| `SandboxExecutionResult.init(output:isolationLevel:networkAccessPermitted:duration:resourceUsage:)` | init | covered | 119 |
| `SandboxExecutionResult.isolationLevel` | property | covered | 115, 118, 123, 119 |
| `SandboxExecutionResult.networkAccessPermitted` | property | covered | 119 |
| `SandboxExecutionResult.output` | property | covered | 119 |
| `SandboxExecutionResult.resourceUsage` | property | covered | 119 |
| `SandboxFile` | struct | covered | 36, 62, 65, 64 +22 |
| `SandboxFile.FileContent` | enum | covered | 121, 124 |
| `SandboxFile.FileContent.binary(_:)` | enum.case | covered | 107, 121, 125, 141 |
| `SandboxFile.FileContent.byteLength` | property | covered | 121 |
| `SandboxFile.FileContent.init(from:)` | init | covered | 124 |
| `SandboxFile.FileContent.rawData` | property | covered | 121, 133 |
| `SandboxFile.FileContent.text(_:)` | enum.case | covered | 65, 90, 107, 121 +8 |
| `SandboxFile.FileContent.utf8Text` | property | covered | 121, 138 |
| `SandboxFile.checksum` | property | covered | 18, 65, 102, 110 +2 |
| `SandboxFile.computeChecksum(for:)` | type.method | covered | 102, 110, 125, 141 +1 |
| `SandboxFile.content` | property | covered | 17, 23, 65, 66 +18 |
| `SandboxFile.id` | property | covered | 15, 16, 63, 79 +16 |
| `SandboxFile.inferMimeType(from:)` | type.method | covered | 64, 140 |
| `SandboxFile.init(from:)` | init | covered | 124 |
| `SandboxFile.init(path:content:mimeType:lastModified:)` | init | covered | 36, 62, 65, 82 +16 |
| `SandboxFile.init(path:data:mimeType:lastModified:)` | init | covered | 36, 62, 65, 82 +16 |
| `SandboxFile.init(path:text:mimeType:lastModified:)` | init | covered | 36, 62, 65, 82 +16 |
| `SandboxFile.lastModified` | property | covered | 107, 108, 125, 141 +4 |
| `SandboxFile.mimeType` | property | covered | 67, 125, 141, 139 +1 |
| `SandboxFile.path` | property | covered | 20, 18, 45, 42 +34 |
| `SandboxFile.sizeInBytes` | property | covered | 89, 125, 141, 133 |
| `SandboxFile.updateContent(_:)` | method | covered | 65, 141 |
| `SandboxIsolationDisclosureView` | struct | covered | 172 |
| `SandboxIsolationDisclosureView.body` | property | covered | 176, 175, 177 |
| `SandboxIsolationDisclosureView.init(configuration:)` | init | covered | 172 |
| `SandboxIsolationLevel` | enum | covered | 55, 115, 126 |
| `SandboxIsolationLevel.allowsRemoteContent` | property | covered | 54, 56, 126 |
| `SandboxIsolationLevel.developer` | enum.case | covered | 21, 55, 118, 123 +2 |
| `SandboxIsolationLevel.disclosure` | property | covered | 115, 126 |
| `SandboxIsolationLevel.init(rawValue:)` | init | covered | 122, 113, 126, 120 +1 |
| `SandboxIsolationLevel.level(for:allowNetworkAccess:developerModeEnabled:isInspectable:)` | type.method | covered | 56, 117, 126 |
| `SandboxIsolationLevel.networkRestricted` | enum.case | covered | 56, 126 |
| `SandboxIsolationLevel.requiresHostAcknowledgement` | property | covered | 55, 126 |
| `SandboxIsolationLevel.strictLocal` | enum.case | covered | 54, 55, 115, 123 +1 |
| `SandboxRequestGate` | enum | covered | 58, 57, 92, 91 |
| `SandboxRequestGate.allowedHost` | type.property | covered | 92 |
| `SandboxRequestGate.workspacePath(scheme:host:path:entryPointPath:maximumPathLength:)` | type.method | covered | 58, 57, 92, 91 |
| `SandboxResourceUsage` | struct | covered | 119 |
| `SandboxResourceUsage.duration` | property | covered | 119 |
| `SandboxResourceUsage.init(duration:outputBytes:)` | init | covered | 119 |
| `SandboxResourceUsage.init(from:)` | init | covered | 119 |
| `SandboxResourceUsage.outputBytes` | property | covered | 119 |
| `SandboxScope` | enum | covered | 128, 127 |
| `SandboxScope.covers(_:)` | method | covered | 140, 128 |
| `SandboxScope.init(from:)` | init | covered | 127 |
| `SandboxScope.scheme(_:)` | enum.case | covered | 43, 128, 114, 130 +3 |
| `SandboxScope.session` | enum.case | covered | 39, 40, 43, 41 +5 |
| `SandboxScope.workspaceFile(_:)` | enum.case | covered | 40, 41, 37, 128 +3 |
| `SandboxScriptBridge` | enum | covered | 68, 75, 81 |
| `SandboxScriptBridge.generateBootstrapScript(configuration:)` | type.method | covered | 68, 75, 81 |
| `SandboxScriptBridge.handlerName` | type.property | covered | 75 |
| `SandboxToolAuthorizationPolicy` | struct | covered | 7, 131 |
| `SandboxToolAuthorizationPolicy.allowedToolNames` | property | covered | 7, 131 |
| `SandboxToolAuthorizationPolicy.allows(_:)` | method | covered | 13, 7, 115, 136 +2 |
| `SandboxToolAuthorizationPolicy.init(allowedToolNames:)` | init | covered | 7, 131 |
| `SandboxToolAuthorizationRequirement` | enum | covered | 7, 131 |
| `SandboxToolAuthorizationRequirement.explicitApproval` | enum.case | covered | 7, 52, 131 |
| `SandboxToolAuthorizationRequirement.init(rawValue:)` | init | covered | 122, 113, 126, 120 +1 |
| `SandboxToolAuthorizationRequirement.readOnly` | enum.case | covered | 7, 131, 160 |
| `SandboxURLSchemeHandler` | class | covered | 176, 175, 179 |
| `SandboxURLSchemeHandler.host` | type.property | covered | 176, 177, 173, 174 +2 |
| `SandboxURLSchemeHandler.init(workspaceProvider:configuration:)` | init | covered | 179 |
| `SandboxURLSchemeHandler.scheme` | type.property | covered | 176 |
| `SandboxURLSchemeHandler.updateWorkspaceProvider(_:)` | method | covered | 179 |
| `SandboxURLSchemeHandler.webView(_:start:)` | method | covered | 179, 173, 174 |
| `SandboxURLSchemeHandler.webView(_:stop:)` | method | covered | 179, 173, 174 |
| `SandboxView` | typealias | covered | 172 |
| `SandboxViewController` | class | covered | 25, 29, 179, 173 +3 |
| `SandboxViewController.auditRecords` | property | covered | 173, 178 |
| `SandboxViewController.bootstrap()` | method | covered | 173, 174 |
| `SandboxViewController.clearAuditRecords()` | method | covered | 173 |
| `SandboxViewController.clearLogs()` | method | covered | 29, 173 |
| `SandboxViewController.configuration` | property | covered | 26, 29, 176, 177 +3 |
| `SandboxViewController.engine` | property | covered | 173, 174, 178 |
| `SandboxViewController.errorMessage` | property | covered | 173 |
| `SandboxViewController.init(workspace:configuration:)` | init | covered | 25, 29, 173, 174 +2 |
| `SandboxViewController.isLoading` | property | covered | 173 |
| `SandboxViewController.isReady` | property | covered | 173, 174 |
| `SandboxViewController.logs` | property | covered | 29, 173, 174 |
| `SandboxViewController.webView` | property | covered | 179, 173, 174 |
| `SandboxViewController.workspace` | property | covered | 25, 26, 29, 176 +5 |
| `SandboxWasmError` | enum | covered | 42, 46, 134, 112 +2 |
| `SandboxWasmError.errorDescription` | property | covered | 129 |
| `SandboxWasmError.invalidModule(_:)` | enum.case | covered | 134, 129 |
| `SandboxWasmError.invalidPath(_:)` | enum.case | covered | 46, 134, 129, 170 |
| `SandboxWasmError.moduleNotFound(_:)` | enum.case | covered | 46, 134, 129, 170 |
| `SandboxWasmError.moduleTooLarge(path:size:maximum:)` | enum.case | covered | 42, 134, 112, 129 |
| `SandboxWasmError.webAssemblyDisabled` | enum.case | covered | 46, 134, 129, 170 |
| `SandboxWasmModule` | struct | covered | 45, 42, 46, 132 +7 |
| `SandboxWasmModule.init(path:maxBytes:)` | init | covered | 45, 42, 46, 132 +7 |
| `SandboxWasmModule.maxBytes` | property | covered | 42, 132, 133, 134 +1 |
| `SandboxWasmModule.path` | property | covered | 45, 42, 46, 36 +23 |
| `SandboxWasmPolicy` | enum | covered | 132, 133, 134, 112 |
| `SandboxWasmPolicy.absoluteMaximumModuleBytes` | type.property | covered | 132, 112 |
| `SandboxWasmPolicy.defaultMaximumModuleBytes` | type.property | covered | 132 |
| `SandboxWasmPolicy.maximumPathLength` | type.property | covered | 132 |
| `SandboxWasmPolicy.validatedFile(for:in:configuration:)` | type.method | covered | 133, 134, 112 |
| `SandboxWorkspace` | struct | covered | 3, 2, 20, 19 +56 |
| `SandboxWorkspace.createdAt` | property | covered | 107, 108, 135 |
| `SandboxWorkspace.defaultTemplate(name:)` | type.method | covered | 2, 25, 26, 29 +10 |
| `SandboxWorkspace.entryPointFile` | property | covered | 67, 135, 139, 138 |
| `SandboxWorkspace.entryPointPath` | property | covered | 67, 63, 92, 91 +4 |
| `SandboxWorkspace.exportFileMap()` | method | covered | 66, 139 |
| `SandboxWorkspace.file(at:)` | method | covered | 3, 2, 18, 17 +21 |
| `SandboxWorkspace.files` | property | covered | 3, 19, 18, 29 +27 |
| `SandboxWorkspace.id` | property | covered | 15, 16, 30, 28 +18 |
| `SandboxWorkspace.init(from:)` | init | covered | 63, 138 |
| `SandboxWorkspace.init(id:name:files:entryPointPath:metadata:createdAt:lastModified:)` | init | covered | 107, 108, 135 |
| `SandboxWorkspace.init(name:binaryFiles:entryPointPath:)` | init | covered | 3, 20, 19, 18 +42 |
| `SandboxWorkspace.init(name:fileMap:entryPointPath:)` | init | covered | 3, 20, 19, 18 +42 |
| `SandboxWorkspace.lastModified` | property | covered | 107, 108, 125, 141 +4 |
| `SandboxWorkspace.metadata` | property | covered | 98, 107, 135 |
| `SandboxWorkspace.name` | property | covered | 3, 2, 20, 19 +70 |
| `SandboxWorkspace.removeFile(at:)` | method | covered | 65, 142 |
| `SandboxWorkspace.totalSizeInBytes` | property | covered | 67, 135, 171 |
| `SandboxWorkspace.upsertFile(_:)` | method | covered | 20, 18, 65, 90 +1 |
| `SemanticDOMExtractor` | enum | covered | 5, 83, 106, 109 +1 |
| `SemanticDOMExtractor.extractionScript(maxDepth:)` | type.method | covered | 5, 83, 100 |
| `SemanticDOMExtractor.jsonToSemanticMarkdown(_:)` | type.method | covered | 5, 106 |
| `SemanticDOMExtractor.maximumTokenBudget` | type.property | covered | 83 |
| `SemanticDOMExtractor.pruneToTokenBudget(_:maxTokens:)` | type.method | covered | 5, 109 |
| `SyncOfflineQueue` | class | covered | 10, 15, 16, 8 +6 |
| `SyncOfflineQueue.QueuedOperation` | struct | covered | 88 |
| `SyncOfflineQueue.QueuedOperation.id` | property | covered | 79, 88, 87, 80 +2 |
| `SyncOfflineQueue.QueuedOperation.init(from:)` | init | covered | 88 |
| `SyncOfflineQueue.QueuedOperation.init(workspaceID:)` | init | covered | 88 |
| `SyncOfflineQueue.QueuedOperation.nextRetryDate` | property | covered | 88 |
| `SyncOfflineQueue.QueuedOperation.retryCount` | property | covered | 88, 87 |
| `SyncOfflineQueue.QueuedOperation.timestamp` | property | covered | 88 |
| `SyncOfflineQueue.QueuedOperation.workspaceID` | property | covered | 88, 87, 80 |
| `SyncOfflineQueue.clear()` | method | covered | 16, 24, 30, 87 |
| `SyncOfflineQueue.enqueue(workspaceID:)` | method | covered | 15, 16, 24, 30 +2 |
| `SyncOfflineQueue.init()` | init | covered | 15, 16, 8, 24 +3 |
| `SyncOfflineQueue.markCompleted(id:)` | method | covered | 15, 16, 30, 87 |
| `SyncOfflineQueue.markFailed(id:retryAfterSeconds:)` | method | covered | 16, 24, 30, 87 |
| `SyncOfflineQueue.pendingCount` | property | covered | 15, 16, 8, 24 +3 |
| `SyncOfflineQueue.readyOperations()` | method | covered | 15, 16, 24, 30 +2 |
| `ToolRegistryActor` | class | covered | 6, 78, 96, 97 |
| `ToolRegistryActor.execute(toolName:argumentsJSON:)` | method | covered | 6, 96 |
| `ToolRegistryActor.exportFoundationModelToolDefinitions()` | method | covered | 6, 96 |
| `ToolRegistryActor.init()` | init | covered | 6, 96, 97 |
| `ToolRegistryActor.register(_:)` | method | covered | 6, 78, 96, 97 |
| `ToolRegistryActor.registeredToolNames()` | method | covered | 6, 96, 97 |
| `ToolRegistryActor.tool(named:)` | method | covered | 6, 96, 94, 82 |
| `ToolRegistryActor.unregister(name:)` | method | covered | 96 |
| `WorkspaceCRDT` | enum | covered | 20, 19, 18, 17 +5 |
| `WorkspaceCRDT.MergeResult` | struct | covered | 86 |
| `WorkspaceCRDT.MergeResult.conflictsResolved` | property | covered | 86, 107, 108 |
| `WorkspaceCRDT.MergeResult.filesAdded` | property | covered | 86, 107, 108 |
| `WorkspaceCRDT.MergeResult.filesPreserved` | property | covered | 86, 107, 108 |
| `WorkspaceCRDT.MergeResult.filesUpdated` | property | covered | 86, 107, 108 |
| `WorkspaceCRDT.MergeResult.init(mergedWorkspace:filesAdded:filesUpdated:filesPreserved:conflictsResolved:)` | init | covered | 86 |
| `WorkspaceCRDT.MergeResult.mergedWorkspace` | property | covered | 86, 107, 108 |
| `WorkspaceCRDT.merge(local:remote:)` | type.method | covered | 19, 18, 17, 107 +2 |

### Test index

1. `AgentSandboxToolsTests` — Sandbox tools JSON schema is valid and contains standard tools
2. `AgentSandboxToolsTests` — handleToolCall renders web app and updates workspace index.html
3. `AgentSandboxToolsTests` — handleToolCall writes, lists, and reads virtual files
4. `AgenticBridgeTests` — AgentPatchResult codable snapshot
5. `AgenticBridgeTests` — Semantic DOM Extractor script generation and pruning
6. `AgenticBridgeTests` — ToolRegistryActor schema reflection and execution
7. `ArchonSandboxEdgeCasesTests` — Authorization policy allows listed tools only
8. `ArchonSandboxEdgeCasesTests` — Cancelled queue reader throws CancellationError
9. `ArchonSandboxEdgeCasesTests` — Chunk round-trip; out-of-order input still reassembles
10. `ArchonSandboxEdgeCasesTests` — Corrupted chunk throws serializationFailed
11. `ArchonSandboxEdgeCasesTests` — Custom CSP passes through; default denies objects and frames
12. `ArchonSandboxEdgeCasesTests` — DOM patch scripts embed escaped selector and mode assignment
13. `ArchonSandboxEdgeCasesTests` — Default denies network; explicit permission allows it
14. `ArchonSandboxEdgeCasesTests` — Empty data yields no chunks and reassembles to empty
15. `ArchonSandboxEdgeCasesTests` — Enqueue deduplicates workspace; complete removes it
16. `ArchonSandboxEdgeCasesTests` — Failed op backs off out of ready set; explicit retry delay honored
17. `ArchonSandboxEdgeCasesTests` — LWW: newer remote wins; equal timestamps keep local
18. `ArchonSandboxEdgeCasesTests` — Merge adds remote-only files and preserves identical files
19. `ArchonSandboxEdgeCasesTests` — Merge of two empty workspaces yields zero conflicts
20. `ArchonSandboxEdgeCasesTests` — SandboxError descriptions and memory-limit boundary values
21. `ArchonSandboxEdgeCasesTests` — Secure vs developer presets differ as documented
22. `ArchonSandboxEdgeCasesTests` — allowsURLScheme is case-insensitive and honors legacy https flag
23. `ArchonSandboxEdgeCasesTests` — injectCSP strips page policy and injects host policy
24. `CloudKitSyncTests` — Offline queue backoff and scheduling
25. `CrossPlatformRepresentableTests` — NativeSandboxRepresentable is available on this platform
26. `CrossPlatformRepresentableTests` — SandboxView body gate includes visionOS
27. `ExtendedSandboxTests` — AssetChunkManager chunks and reassembles binary assets with checksum verification
28. `ExtendedSandboxTests` — SandboxEvent cases and summary formatting
29. `ExtendedSandboxTests` — SandboxViewController manages logs and entry point configuration
30. `ExtendedSandboxTests` — SyncOfflineQueue enqueues, reschedules with backoff, and clears operations
31. `SandboxAuditUXTests` — Audit record summaries stay human-readable
32. `SandboxAuditUXTests` — Capability filter selects matching records only
33. `SandboxAuditUXTests` — Combined outcome and capability filters intersect
34. `SandboxAuditUXTests` — Default filter passes every record
35. `SandboxAuditUXTests` — Outcome filter selects matching records only
36. `SandboxCapabilityPolicyTests` — Bridge size and workspace quota bounds still hold
37. `SandboxCapabilityPolicyTests` — Capability checks emit audit records for allow and deny
38. `SandboxCapabilityPolicyTests` — Disabling WebAssembly strips wasm-unsafe-eval from the CSP
39. `SandboxCapabilityPolicyTests` — Expired grants deny while valid grants allow
40. `SandboxCapabilityPolicyTests` — File-scoped grants allow only the granted file
41. `SandboxCapabilityPolicyTests` — Grants never widen the base permission policy
42. `SandboxCapabilityPolicyTests` — Oversize WASM modules are rejected with an error audit
43. `SandboxCapabilityPolicyTests` — Scheme-scoped grants allow only the granted scheme
44. `SandboxCapabilityPolicyTests` — Tool-call concurrency cap still holds at 32
45. `SandboxCapabilityPolicyTests` — Valid workspace WASM loads through the page bridge
46. `SandboxCapabilityPolicyTests` — WASM loading fails closed when disabled or misaddressed
47. `SandboxEngineTests` — DOM Patcher script generation
48. `SandboxEngineTests` — DOM patch selectors and style IDs are escaped as string literals
49. `SandboxEngineTests` — Event stream emission and consumption
50. `SandboxEngineTests` — Execution provider reports its real local isolation boundary
51. `SandboxEngineTests` — Function dispatch accepts JSON values and rejects executable syntax
52. `SandboxEngineTests` — Page-originated sandbox tool calls require an explicit capability
53. `SandboxEngineTests` — SandboxEngine actor lifecycle and tool registration
54. `SandboxIsolationTests` — Default configuration reports strict local isolation
55. `SandboxIsolationTests` — Developer flags require acknowledgement
56. `SandboxIsolationTests` — Granted permissions widen the disclosed level
57. `SandboxIsolationTests` — Request gate denies traversal and unknown scope
58. `SandboxIsolationTests` — Request gate serves sandbox app paths
59. `SandboxThreatModelTests` — Malformed bridge input is ignored and the engine stays healthy
60. `SandboxThreatModelTests` — Oversize bridge message is rejected with an error event
61. `SandboxThreatModelTests` — Thirty-third concurrent tool call is rejected while 32 run
62. `SandboxThreatModelTests` — Workspace quota accepts the boundary file and rejects overflow
63. `SandboxWorkspaceTests` — Codable serialization of SandboxWorkspace
64. `SandboxWorkspaceTests` — MIME type inference across web file formats
65. `SandboxWorkspaceTests` — Virtual file CRUD operations and checksum validation
66. `SandboxWorkspaceTests` — Workspace fileMap dictionary import and export
67. `SandboxWorkspaceTests` — Workspace initialization and default template creation
68. `SecurityCSPTests` — Bootstrap bridge installs default-deny guards
69. `SecurityCSPTests` — CSP Injection into HTML document head
70. `SecurityCSPTests` — Default Content Security Policy generation
71. `SecurityCSPTests` — Existing page CSP cannot weaken the enforced sandbox policy
72. `SecurityCSPTests` — Legacy network flag keeps its HTTPS and WebSocket compatibility
73. `SecurityCSPTests` — Permissive Network Policy generation when enabled
74. `SecurityCSPTests` — Sandbox capabilities default to deny
75. `VerificationBridgeSyncTests` — Bootstrap script wires the message handler and all bridge message types
76. `VerificationBridgeSyncTests` — Bridge capture rejects out-of-range budgets before touching the engine
77. `VerificationBridgeSyncTests` — Bridge holds the engine weakly and reports engineDeallocated after release or when unbound
78. `VerificationBridgeSyncTests` — Bridge tools register in both the registry and the engine; execution wraps errors
79. `VerificationBridgeSyncTests` — CSS patch script escapes its payload and style tag id
80. `VerificationBridgeSyncTests` — Concurrent enqueues of distinct and duplicate workspaces are deduplicated exactly
81. `VerificationBridgeSyncTests` — Each capability guard is present by default and removed only by its own permission
82. `VerificationBridgeSyncTests` — Every tool reports invalid JSON, missing parameters, and unsupported names without mutating the workspace
83. `VerificationBridgeSyncTests` — Extraction script embeds the depth and skips non-semantic tags
84. `VerificationBridgeSyncTests` — FoundationModelToolDefinition and AgentPatchResult store fields, default, and round-trip
85. `VerificationBridgeSyncTests` — JS patch script embeds the code verbatim inside a timed try/catch wrapper
86. `VerificationBridgeSyncTests` — MergeResult stores its fields
87. `VerificationBridgeSyncTests` — Queue lifecycle: enqueue dedupes, failure defers, explicit retry delay is honored, completion removes
88. `VerificationBridgeSyncTests` — QueuedOperation starts ready with zero retries and round-trips
89. `VerificationBridgeSyncTests` — Render and write enforce the 8 MiB limit inclusively and leave the workspace untouched on rejection
90. `VerificationBridgeSyncTests` — Render, write, read, list, patch, and inspect behave as documented
91. `VerificationBridgeSyncTests` — Request gate fails closed for foreign schemes/hosts, traversal, and overlong input
92. `VerificationBridgeSyncTests` — Request gate normalizes allowed sandbox:// paths
93. `VerificationBridgeSyncTests` — Subtree patch script escapes selector and HTML and honors the patch mode
94. `VerificationBridgeSyncTests` — The tool schema is valid JSON describing exactly the six supported tools
95. `VerificationBridgeSyncTests` — Tool confirmations report UTF-8 byte counts, matching the workspace listing
96. `VerificationBridgeSyncTests` — ToolRegistryActor registers, replaces, unregisters, exports, and executes
97. `VerificationBridgeSyncTests` — ToolRegistryActor stays consistent under concurrent registration
98. `VerificationBridgeSyncTests` — applyAgentCodePatch wraps JS and JSON-encoded CSS, classifies the response, and audits the outcome
99. `VerificationBridgeSyncTests` — buildPolicy emits the exact default policy and widens only for granted network schemes
100. `VerificationBridgeSyncTests` — captureSemanticDOM/JSON evaluate the depth-8 extraction script and prune to the budget
101. `VerificationBridgeSyncTests` — chunkData falls back to the default chunk size for non-positive sizes instead of trapping
102. `VerificationBridgeSyncTests` — chunkData splits on exact boundaries with correct descriptors
103. `VerificationBridgeSyncTests` — injectCSP cannot be displaced behind page scripts or into a comment by a decoy <head>
104. `VerificationBridgeSyncTests` — injectCSP places exactly one host policy tag before any page content
105. `VerificationBridgeSyncTests` — injectCSP strips page-authored CSP tags in any quoting/case and escapes the host policy
106. `VerificationBridgeSyncTests` — jsonToSemanticMarkdown renders every attribute and passes non-object input through
107. `VerificationBridgeSyncTests` — merge applies per-file last-write-wins, keeps local-only files, and resolves workspace fields by recency
108. `VerificationBridgeSyncTests` — merge is idempotent and merging with an empty replica is the identity on files
109. `VerificationBridgeSyncTests` — pruneToTokenBudget truncates at 4 characters per token, inclusively, and clamps the budget
110. `VerificationBridgeSyncTests` — reassembleChunks rejects missing, duplicated, and inconsistent chunk sets
111. `VerificationBridgeSyncTests` — reassembleChunks restores shuffled chunks and detects corrupted payloads
112. `VerificationCoreModelTests` — A caller cannot raise the WASM ceiling above the absolute maximum
113. `VerificationCoreModelTests` — Audit outcome raw values, record fields, and filter semantics
114. `VerificationCoreModelTests` — Capability grants expire inclusively at expiresAt and never before
115. `VerificationCoreModelTests` — Default configuration matches every documented default
116. `VerificationCoreModelTests` — Every SandboxError case has an exact description and value equality
117. `VerificationCoreModelTests` — Every SandboxEvent case round-trips through Codable and has an exact summary
118. `VerificationCoreModelTests` — Every configuration option is stored, mutable, and participates in equality
119. `VerificationCoreModelTests` — Execution request, resource usage, and result store fields, clamp negatives, and derive usage
120. `VerificationCoreModelTests` — Execution-provider IsolationLevel raw values are stable and Codable
121. `VerificationCoreModelTests` — FileContent reports byte length, raw data, and UTF-8 text for both cases
122. `VerificationCoreModelTests` — LogLevel orders debug < info < warning < error; raw values are stable
123. `VerificationCoreModelTests` — Presets: secure is locked down, developer enables the overlay
124. `VerificationCoreModelTests` — SandboxFile and FileContent survive a Codable round trip and hash by value
125. `VerificationCoreModelTests` — SandboxFile initializers normalize the path, infer MIME, and checksum the content
126. `VerificationCoreModelTests` — SandboxIsolationLevel derivation, disclosures, and flags
127. `VerificationCoreModelTests` — SandboxScope round-trips every case through Codable and rejects malformed payloads
128. `VerificationCoreModelTests` — SandboxScope.covers matches only the same kind with normalized values
129. `VerificationCoreModelTests` — SandboxWasmError has a distinct localized description per case
130. `VerificationCoreModelTests` — Scoped allows: resource scopes fail closed without grants; grants narrow, expire, and never widen
131. `VerificationCoreModelTests` — Tool authorization is by explicit name only; read-only classification is not authorization
132. `VerificationCoreModelTests` — WASM policy constants and module defaults
133. `VerificationCoreModelTests` — WASM validation accepts a well-formed module and normalizes its path
134. `VerificationCoreModelTests` — WASM validation fails closed with the exact error for each rejection reason
135. `VerificationCoreModelTests` — Workspace memberwise init stores every field and derives size and entry point
136. `VerificationCoreModelTests` — allows(_:) treats the legacy network flag as an alias for .network only
137. `VerificationCoreModelTests` — allowsURLScheme and effectiveAllowedSchemes: allowlist is case-insensitive; legacy flag adds https/wss only without permissions
138. `VerificationCoreModelTests` — defaultTemplate embeds the name and a bridge call; workspace is Codable and Hashable
139. `VerificationCoreModelTests` — fileMap and binaryFiles initializers import content; export skips non-UTF-8 binaries
140. `VerificationCoreModelTests` — inferMimeType covers every mapped extension, case-insensitively, with a binary default
141. `VerificationCoreModelTests` — updateContent recalculates checksum, size, and modification date
142. `VerificationCoreModelTests` — upsert replaces by path, remove normalizes slashes, and both advance lastModified
143. `VerificationEngineTests` — A hostile TOOL_CALL id cannot break out of the reply script
144. `VerificationEngineTests` — An authorized TOOL_CALL executes the tool and replies through __handleAgentResponse
145. `VerificationEngineTests` — At most 32 page tool calls may be outstanding; capacity is returned when calls finish
146. `VerificationEngineTests` — Bridge CONSOLE/UNCAUGHT_ERROR/DOM_MUTATION/CUSTOM_MESSAGE map to events with documented defaults
147. `VerificationEngineTests` — Bridge messages are bounded to 256 KiB of UTF-8, inclusive
148. `VerificationEngineTests` — Concurrent updateFile calls are serialized by the actor without losing writes
149. `VerificationEngineTests` — Engine stores configuration/workspace and emits lifecycle events in order
150. `VerificationEngineTests` — Malformed, untyped, non-object, and unknown bridge messages are dropped without events
151. `VerificationEngineTests` — Patch helpers evaluate exactly the DOMPatcher-generated scripts and need a bound evaluator
152. `VerificationEngineTests` — Provider discloses in-process isolation and returns measured results
153. `VerificationEngineTests` — Provider propagates an unbound engine, evaluator errors, and prior cancellation
154. `VerificationEngineTests` — Provider rejects empty scripts and non-positive or non-finite timeouts without evaluating
155. `VerificationEngineTests` — Provider timeout fires for a cancellable evaluator
156. `VerificationEngineTests` — Provider timeout is enforced even when the evaluator ignores cancellation
157. `VerificationEngineTests` — TOOL_CALL defaults: missing arguments become {}, a missing id gets a UUID, non-JSON results are quoted
158. `VerificationEngineTests` — TOOL_CALL with non-container arguments is serialized as a JSON fragment instead of crashing the host
159. `VerificationEngineTests` — Tool registration replaces by name, removes, and looks up
160. `VerificationEngineTests` — Unregistered, unauthorized, and throwing tools surface errors and never run unauthorized code
161. `VerificationEngineTests` — checkCapability returns the policy decision and emits a matching event and audit record per scope
162. `VerificationEngineTests` — dispatchFunctionCall builds a normalized call expression
163. `VerificationEngineTests` — dispatchFunctionCall rejects arguments that are not JSON values
164. `VerificationEngineTests` — dispatchFunctionCall rejects executable function names before evaluating anything
165. `VerificationEngineTests` — emitAudit appends in order, bounds the snapshot to the newest 500, and feeds auditStream
166. `VerificationEngineTests` — emitEvent delivers in order; the stream keeps only the newest 500 and finishes on deinit
167. `VerificationEngineTests` — evaluateScript throws engineDeallocated when unbound, forwards scripts when bound, and propagates evaluator errors
168. `VerificationEngineTests` — loadWasmModule audits evaluator failures, an unbound engine, and honors cancellation
169. `VerificationEngineTests` — loadWasmModule evaluates a loader for the validated sandbox:// path and audits success
170. `VerificationEngineTests` — loadWasmModule rejects invalid modules before evaluation and audits the rejection
171. `VerificationEngineTests` — updateFile upserts within quota and rejects files that exceed the workspace quota
172. `VerificationWebKitIntegrationTests` — ArchonSandboxView, the developer overlay, and the disclosure view render when hosted
173. `VerificationWebKitIntegrationTests` — Controller mirrors engine events: readiness, errors, bounded logs and audit records, clearing
174. `VerificationWebKitIntegrationTests` — Hosted NativeSandboxRepresentable loads the entry point in a real WKWebView and enforces policy end to end
175. `VerificationWebKitIntegrationTests` — Scheme handler fails closed with 403 for foreign hosts and traversal, and 404 for missing files
176. `VerificationWebKitIntegrationTests` — Scheme handler serves workspace files with exact headers and injects the host CSP into HTML
177. `VerificationWebKitIntegrationTests` — The 404 document escapes the requested path and carries the host CSP
178. `VerificationWebKitIntegrationTests` — loadWasmModule compiles a workspace module in a real WKWebView and reports compile failures
179. `VerificationWebKitIntegrationTests` — updateWorkspaceProvider swaps the served workspace; a stopped task receives nothing
180. `WorkspaceCRDTTests` — AssetChunkManager splits and reassembles binary data accurately
181. `WorkspaceCRDTTests` — CRDT Last-Write-Wins (LWW) file level merge
