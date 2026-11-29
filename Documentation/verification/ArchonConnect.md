# ArchonConnect verification report

- **Product / target:** `ArchonConnect` (library target `ArchonConnect`, test target `ArchonConnectTests`)
- **Branch:** `devin/verification-archonconnect-4b24fe25`, based on `4b24fe25ff85d85d7c2a944bd361dc5407a48301`
- **Host:** macOS 26.6.2 VM, `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer`
- **Result:** 117 of 117 tests pass in 11 suites, across 3 consecutive runs. 50 tests existed before this work and 67 are new. 4 real bugs were found and fixed in `Sources/ArchonConnect`.

## Purpose

ArchonConnect is ArchonKit's Model Context Protocol (MCP) client layer. It provides:

- Vendor-neutral MCP value types: `MCPTool`, `JSONValue`, resources, prompts, and stream events.
- A local JSON-Schema-subset argument validator.
- A host permission boundary: `MCPPermissionPolicy` and `AllowReadOnlyMCPPolicy`. Remote risk metadata is never trusted by default.
- `MCPClient`, an actor that caches discovered tools, resources, and prompts, enforces policy, and audits through `ArchonCore`.
- Two transports:
  - `MCPHTTPTransport`, the custom JSON-RPC/streamable-HTTP transport.
  - `OfficialMCPTransport`, an adapter over the official MCP Swift SDK. It supports hosted roots, sampling, and elicitation.
- Transport selection disclosure (`MCPTransportChoice`, `MCPTransportDescriptor`, `MCPTransportFactory`).
- A fake-driven conformance probe (`MCPPaginationGuard`, `FakeMCPConformanceTransport`, `conformanceProbe()`).

Both transports must honor the ArchonCore ZeroCloud egress policy.

## How the inventory was produced

The public symbol graph was extracted from the built module:

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer
swift build --target ArchonConnect
xcrun swift-symbolgraph-extract -module-name ArchonConnect -target arm64-apple-macosx27.0 \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" -I .build/out/Products/Debug \
  -minimum-access-level public -output-dir /tmp/sg
```

The graph has 347 public symbols:

- **Declared in `Sources/ArchonConnect`:** 254 symbols, or **246 unique** after removing duplicate protocol-requirement and extension-default entries.
- **Excluded:** 93 symbols that are compiler-synthesized or inherited, such as `!=`, `hashValue`, actor executor methods, synthesized Codable `init(from:)` and `encode(to:)`, `localizedDescription`, and `failureReason`. Where the Codable behavior matters, the round-trip tests below cover it.

I then checked every one of the 246 symbols against the test sources and the matrix below. **245 of 246 have tests that assert concrete behavior.** The one exception is `MCPTransport.setAuthorizedToolNames(_:)` (the default extension). It is a documented no-op with no observable effect to assert; conforming types override it, and every override has tests.

## API coverage matrix

Test locations:

- **Existing suites:** `ArchonConnectTests`, `LoopbackMCPServerTests`, `MCPConformanceScopeTests`, `MCPHostedCapabilitiesTests`, `MCPTransportSelectionTests`, `MCPTransportTeardownTests`.
- **New files:** `VerificationModelTests.swift`, `VerificationClientTests.swift`, `VerificationHTTPTransportTests.swift`.
- New suite names in the matrix are shortened: **VM** is `VerificationModelTests`, **VC** is `VerificationClientTests` / `VerificationStreamJoinTests`, **VH** is `VerificationHTTPTransportTests`, and **VO** is `VerificationOfficialTransportTests`.

| Public API (members) | Covered by (test function names) |
|---|---|
| `JSONValue` (6 cases, `init(from:)`, `encode(to:)`) | VM.jsonValueDecodesAllKinds, VM.jsonValueRoundTrips |
| `MCPTool` (init, `init(from:)`, 8 properties, `validate(arguments:)`) | VM.toolInitDefaults, VM.toolDecodingIsRemoteUnverified, VM.toolDecodingRequiresName, VM.schema* (8 tests), ArchonConnectTests.decodesStandardToolShape / validatesToolArguments |
| `MCPToolTrust` (2 cases), `MCPRisk` (5 cases) | VM.riskAndTrustCases, VC.readOnlyPolicyMatrix, VO.annotationRiskMapping |
| `MCPToolResult` (init, 3 properties) | VM.promptAndResultCodable, VH.toolCallWireContract, VO.toolResultContentMapping |
| `MCPStreamEvent` (2 cases) | VM.streamEventEquality, VH.sseParsingEdgeCases, ArchonConnectTests.streamsJSONRPCMessages |
| `MCPResource` (2 inits, 5 properties), `MCPResourceContent` (init, 4 properties) | VM.resourceDefaults, VM.promptAndResultCodable, VO.resourcesPaginationAndRead, ArchonConnectTests.decodesStandardResourceShape |
| `MCPPrompt`, `MCPPromptArgument`, `MCPPromptMessage`, `MCPPromptResult` (inits, 14 properties) | VM.promptAndResultCodable, VC.resourcesAndPromptsRouting, ArchonConnectTests.officialSDKAdapterMapsPrompts |
| `MCPTransport` protocol (10 requirements plus defaults for `disconnect(timeout:)`, `streamTool`, `listResources`, `readResource`, `listPrompts`, `getPrompt`, `setHostedCapabilities`) | Defaults: VM.fakeLifecycle (resources, read, prompts, and bounded-disconnect defaults); VC.streamValidationAndAdapter (single-result stream adapter); VH.unsupportedAndNotConnected; MCPHostedCapabilitiesTests.nativeTransportIgnoresHostedCapabilities. Requirements: covered through every conformer. |
| `MCPPermissionPolicy`, `AllowReadOnlyMCPPolicy` (init, `allows`) | VC.readOnlyPolicyMatrix (all 5×2 risk/trust combinations), VC.policyDenialBlocksTransport, ArchonConnectTests.deniesMutatingTool / deniesRemoteRiskMetadata |
| `MCPTransportError` (10 cases, `errorDescription`) | VM.transportErrorDescriptions (every case), plus typed assertions throughout VH and VO |
| `MCPClient` (init, `connect`, `disconnect`, `disconnect(timeout:)`, `setHostedCapabilities`, `tools`, `resources`, `prompts`, `readResource`, `getPrompt`, `callTool`, `streamTool`) | VC (12 tests), VH.clientOverCustomTransport, MCPTransportTeardownTests (3), ArchonConnectTests.connectsAndListsTools / usesJSONRPCTransport / cancellation tests |
| `MCPHTTPTransport` (init with 7 options, `endpoint`, all transport methods) | VH (14 tests): wire contract, headers, session ID, HTTP statuses, JSON-RPC errors, limits, SSE, timeouts, ZeroCloud. Also ArchonConnectTests timeout / body-bound / stream tests and MCPConformanceScopeTests.boundedDisconnectCancelsAndClears |
| `OfficialMCPTransport` (init with 8 options, `endpoint`, `forwardedNotificationMethods`, `notificationStream`, all transport methods, `setHostedCapabilities`) | VO (8 tests), VM.samplingEmbeddedResources, MCPHostedCapabilitiesTests (13), LoopbackMCPServerTests (2, real loopback TCP), MCPConformanceScopeTests (pagination), ArchonConnectTests official-adapter tests |
| `MCPHostRoot`, `MCPSamplingRole`, `MCPSamplingContent` (7 cases), `MCPSamplingRequest` (+`Message`), `MCPSamplingResponse`, `MCPElicitationRequest` (+`Kind`), `MCPElicitationResponse` (+`Action`), `MCPHostedCapabilities` | VM.hostedValueTypes, VM.samplingEmbeddedResources, MCPHostedCapabilitiesTests (roots, sampling, elicitation form/url/decline, missing-handler, advertise/no-advertise) |
| `MCPTransportChoice`, `MCPTransportDescriptor` (init, 5 properties), `MCPTransportFactory` (`descriptor`, `makeCustomTransport`) | VM.transportChoiceIsClosed, VM.transportDescriptorScopes, VM.factoryCustomTransportEndpoint, MCPTransportSelectionTests (3) |
| `MCPPaginationGuard` (init, `checkPage`, `checkCursor`, `checkCollection`) | VM.paginationPageBound, VM.paginationCursorCycle, VM.paginationCollectionBound, MCPConformanceScopeTests cursor-cycle tests |
| `FakeMCPConformanceTransport` (+`Scenario` with 3 cases, all methods), `MCPConformanceReport` (init, 3 properties), `conformanceProbe()` | VM.fakeDefaultScenario, VM.fakeLifecycle, VM.fakeStreamRequiresAuthorization, VM.fakeStreamRequiresConnection, VM.fakeScenarioErrors, VM.conformanceProbeDeterministic, MCPConformanceScopeTests.conformanceProbeReport |
| Internal `joinCancelledStreamTasks` (behind `disconnect(timeout:)`) | VC.joinRespectsTimeout, VC.joinReturnsWhenTasksFinish |

The full symbol list was generated from `inventory.tsv` and is kept outside the repository. Each row above lists every member of its type.

## Test categories and edge cases proven

- **Normal operation:**
  - Initialize, `tools/list`, `tools/call`, `resources/list` and `resources/read`, and prompts work on both transports.
  - SSE progress is delivered before the final result.
  - Official-adapter content mapping covers text, image, audio, embedded resource, and `resource_link`.
- **Boundaries and limits:**
  - 1000 items are accepted and 1001 are rejected for tools, call content, resources, and read contents.
  - 100 pagination pages are accepted and the 101st is rejected.
  - A repeated cursor is rejected.
  - A response of exactly 8 MiB is accepted; 8 MiB + 1 byte is rejected.
  - An SSE line longer than 64 KiB is rejected.
  - Integer validation rejects `NaN` and `inf`.
  - Every schema primitive type has a valid and an invalid case.
- **Invalid input and errors:**
  - HTTP 400, 401, 404, 500, 502, and 503 all map to `httpFailure`.
  - JSON-RPC errors map to `serverError` on both transports, including -32601.
  - Missing or ill-shaped results, empty bodies, and non-JSON bodies are rejected.
  - Unknown risk raw values and unknown transport choices fail to decode.
  - A tool without a name fails to decode.
  - Unknown schema type names fail closed.
- **State and lifecycle:**
  - Every operation fails closed before connect and after both disconnect forms.
  - Tool grants are cleared on disconnect.
  - Disconnect drops the session ID, so reconnect starts a fresh session.
  - A failed connect tears down the transport, clears caches, and emits a `failed` audit event.
  - Only tools approved by the policy are installed on the transport.
- **Security policy:**
  - Encoded `hostApproved` trust is discarded on decode, and `trust` is never encoded.
  - Remote annotations are never treated as host approval.
  - Credentials are only forwarded as headers the host already resolved.
  - ZeroCloud blocks both transports before any request is opened. This is a cross-product check against `ArchonCore.ArchonNetworkSecurity`.
- **Concurrency and cancellation:**
  - 64 concurrent `callTool` calls on one client each succeed and each is audited.
  - The bounded join returns at its timeout even when a task ignores cancellation.
  - Existing stream-cancellation and loopback-cancellation tests also pass.
- **Integration:**
  - `MCPClient` runs end to end over `MCPHTTPTransport` through the URL-protocol stub.
  - `OfficialMCPTransport` runs over a real loopback TCP server (`LoopbackMCPServerTests`).
  - Audit events are checked through a recording `ArchonAuditSink`.

## Bugs fixed

Each bug was reproduced by running the new tests against the original `Sources/ArchonConnect` from `4b24fe25`, restored with `git checkout 4b24fe25 -- Sources/ArchonConnect`. Each regression test failed there and passes with the fix.

1. **Schema `required` and `additionalProperties: false` were ignored when a schema had no `properties`.**
   - **Location:** `MCPJSONSchemaValidator` in `ArchonConnect.swift`.
   - **Expected:** `{"type":"object","required":["path"]}` rejects `{}`, and `{"type":"object","additionalProperties":false}` rejects `{"extra":1}`.
   - **Actual:** both were accepted and sent to the server.
   - **Tests:** `schemaRequiredWithoutProperties`, `schemaClosedObjectWithoutProperties`. Before the fix, these also made `callToolAuditOutcomes` and `clientOverCustomTransport` fail, because an invalid call reached the transport.
   - **Fix:** apply the `required` and `additionalProperties` checks to any object value. Recursion into `properties` is unchanged.
2. **`FakeMCPConformanceTransport.streamTool` streamed results for tools that were not authorized.**
   - **Problem:** this violates the `MCPTransport` contract that tool calls are denied until the host authorizes them.
   - **Expected:** an unsupported-tool error and no events.
   - **Actual:** two notifications and a result.
   - **Test:** `fakeStreamRequiresAuthorization`.
   - **Fix:** guard on `authorizedToolNames`. `conformanceProbe()` now authorizes `fake_probe` explicitly, and its report is unchanged (`conformanceProbeReport` passes).
3. **`joinCancelledStreamTasks` was not bounded.**
   - **Cause:** it used `withTaskGroup`, and a task group's scope waits for all of its child tasks. A task that ignores cancellation therefore kept `MCPClient.disconnect(timeout:)` and `MCPHTTPTransport.disconnect(timeout:)` blocked past the timeout.
   - **Expected:** return in about 0.1 s.
   - **Actual:** waited 1.522 to 1.545 s, until the task finished on its own.
   - **Test:** `joinRespectsTimeout`.
   - **Fix:** an unstructured join that races a timer against the joiner through a resume-once gate (`StreamJoinGate`).
4. **`OfficialMCPTransport` ignored ZeroCloud mode.**
   - **Problem:** inside `ArchonNetworkSecurity.withZeroCloud`, `connect()` succeeded and sent initialize requests, while the custom transport and other products (such as ArchonSearch) block egress.
   - **Expected:** `ArchonNetworkPolicyError.zeroCloudViolation` and no requests.
   - **Actual:** connect succeeded and requests were sent.
   - **Test:** `zeroCloudBlocksOfficialTransport`. It also checks that `listTools`, `callTool`, `readResource`, `getPrompt`, and `streamTool` are blocked after connect.
   - **Fix:** call `ensureRemoteNetworkAllowed(provider: "MCP official SDK transport")` in `connect()`, `requireConnection()`, and `streamTool`. `mapped(_:)` now passes `ArchonNetworkPolicyError` through instead of wrapping it as `sdkFailure`.

## Commands and evidence (generated in this session)

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer
swift build --target ArchonConnect          # Build complete!, exit 0
swift build --target ArchonConnectTests     # Build complete!, exit 0; no warnings from the new files
xcrun xctest .build/out/Products/Debug/ArchonConnectTests.xctest
swift Tools/verify-product-scope.swift      # exit 0
git diff --check 4b24fe25                   # exit 0
```

| Run | Sources | Result |
|---|---|---|
| Baseline | original `4b24fe25` (with original tests) | 50 tests / 6 suites passed (2.059 s) |
| Pre-fix reproduction | original sources + new tests | Failed as expected: the 4 regression tests above, plus 2 dependent tests (`callToolAuditOutcomes`, `clientOverCustomTransport`). With the HTTP file included, the official ZeroCloud test hung after its unexpected connect succeeded. |
| Final run 1 | fixed | 117 tests / 11 suites passed (3.961 s) |
| Final run 2 | fixed | 117 tests / 11 suites passed (4.003 s) |
| Final run 3 | fixed | 117 tests / 11 suites passed (4.004 s) |

## Mocks and test doubles

- **`VerificationStubURLProtocol`** (and the stubs that already existed) replaces only the remote HTTP server. The transports still run their real request building, decoding, limits, SSE parsing, and error mapping.
- **`ScriptedTransport`** in `VerificationClientTests` replaces only the MCP server boundary under `MCPClient`. `MCPClient` itself is the system under test and is not mocked.
- **`RecordingAuditSink`** is a real `ArchonAuditSink` conformer that records events.
- No system under test is mocked.

## Limitations and observations

- **Live servers:** no third-party MCP server was contacted. Interoperability is shown through stubs and the loopback TCP server; the descriptor itself labels live-server interop as an open gate.
- **Full `swift test`:** not used. The host runs macOS 26.6.2 and the package declares macOS 27. The `ArchonConnectTests.xctest` bundle has no macOS-27-only framework dependency, so it was run directly with `xcrun xctest`, and every ArchonConnect test ran. No keychain or hardware APIs are involved.
- **Platforms:** only the macOS run was performed for ArchonConnect. iOS and visionOS were not run.
- **Observations, not changed:**
  - `MCPPrompt` uses synthesized Codable, which requires `id`, `description`, and `arguments`. It has no wire-shape fallback like `MCPTool` and `MCPResource`. There is no runtime impact today, because only the official adapter handles prompts and it maps them manually.
  - When `MCPPaginationGuard.checkPage()` overflows, the error reports `collectionTooLarge(maximumItems: 1000)` rather than the page limit.
  - `MCPHTTPTransport` does not check that a response's JSON-RPC `id` matches its request. Each HTTP POST has its own response, so this is safe for request/response traffic.
- **Shared infrastructure:** no blockers found.
