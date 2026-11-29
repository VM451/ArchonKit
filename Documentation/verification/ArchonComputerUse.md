# ArchonComputerUse — verification report

Branch `devin/verification-archoncomputeruse-4b24fe25`, based on commit
`4b24fe25ff85d85d7c2a944bd361dc5407a48301`. Scope: target `ArchonComputerUse`
(`Sources/ArchonComputerUse`) and its tests (`Tests/ArchonComputerUseTests`).

## Purpose

`ArchonComputerUse` is a semantic-first, coordinate-free controller for host-app
actions. `ComputerUseController` (an actor) holds a registry of
`SemanticAction`s and runs each one through a fail-closed loop: ID allowlist and
session budget → policy approval (`ComputerUsePermissionPolicy`, short-lived
`ComputerUseApproval`) → optional fresh observation and target/precondition
check → host closure → post-action observation → postcondition `verify` →
approval re-check → audit (`ArchonCore.ArchonAuditSink`). Around it are
`ComputerUseCatalog`/`SemanticActionDescriptor` (batch registration, App Intent
bridging), browser and desktop adapters (`BrowserSemanticBridge`,
`DesktopSemanticBridge`, parsers, action catalogs), macOS-only CLI hosts
(`AgentBrowserCLIProvider`, `CUADriverProvider`, `DesktopObservationProvider`)
and a default-deny visual-fallback gate (`requestFallback`).

## Environment

- Host: macOS 26.6.2 (older than macOS 27), Apple Swift 6.4
  (`swiftlang-6.4.0.34.1`), `DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer`.
- `ArchonComputerUse` depends only on `ArchonCore` and Foundation, so its test
  bundle loads on this host. The whole suite runs with `xcrun xctest`. Nothing
  had to be skipped.

## Inventory method

1. Symbol graph: `swift build --target ArchonComputerUse -Xswiftc -emit-symbol-graph -Xswiftc -emit-symbol-graph-dir -Xswiftc /tmp/sg`
   produced `ArchonComputerUse.symbols.json` with **268** public symbols.
2. **214** of them are declared in `Sources/ArchonComputerUse` (the symbol has a
   source location). This count includes 35 top-level types/protocols, their
   members, enum cases, protocol requirements and protocol-extension defaults.
3. The other **54** are compiler-synthesized or inherited members: `!=`,
   `hash(into:)`/`hashValue`, synthesized `init(from:)`/`encode(to:)`,
   `init(rawValue:)`, Swift Testing `rawAttachmentValueRepresentation`/
   `makeFromRawAttachmentValue`, actor `assertIsolated`/`assumeIsolated`/
   `preconditionIsolated`/`withSerialExecutor`, and `LocalizedError` defaults
   (`failureReason`, `helpAnchor`, `recoverySuggestion`, `localizedDescription`,
   `isCancellation`). The Codable round-trip tests cover Codable/Equatable/Hashable
   behavior, and `localizedDescription` is asserted. The actor-isolation and
   attachment members are standard-library behavior. None of these 54 are counted as
   inventoried product APIs.
4. I cross-checked the list against a manual reading of all five source files. It
   includes the internal `HostProcessRunner`, which is tested through the public
   `run(arguments:)` of both CLI hosts.

## API coverage matrix (214 source-declared public symbols)

Test names use the form `Suite.function`. All files are in `Tests/ArchonComputerUseTests`.

| Type | Symbols | Members | Tests asserting behavior | Status |
| --- | --- | --- | --- | --- |
| `AgentBrowserCLIProvider` (struct) | 11 | `activate(ref:)`, `back()`, `currentSnapshot()`, `executableURL`, `fill(ref:text:)`, `init(executableURL:session:)`, `navigate(to:)`, `run(arguments:)`, `session`, `snapshotJSON()` | CLIProviderContractTests: agentBrowserArgv, agentBrowserSnapshot, agentBrowserGarbageSnapshot, agentBrowserFailures, missingExecutable; HostProcessRunnerTests.browserFailureIncludesOutput | Covered |
| `BrowserActionCatalog` (struct) | 5 | `activate(ref:id:)`, `back(id:)`, `fill(ref:id:)`, `navigate(url:id:)` | BrowserAdapterContractTests.browserCatalogFields, browserEndToEnd; BrowserDesktopAdapterTests.browserCatalogRisks | Covered |
| `BrowserElementSnapshot` (struct) | 7 | `init(ref:role:label:value:url:)`, `label`, `ref`, `role`, `url`, `value` | ValueTypeContractTests.adapterValueTypes; BrowserAdapterContractTests.parserDefaults, parserObservedLimits | Covered |
| `BrowserPageKind` (enum) | 3 | `pdf`, `web` | ValueTypeContractTests.enumRawValues, adapterValueTypes; BrowserAdapterContractTests.parserObservedLimits | Covered |
| `BrowserPageProvider` (protocol) | 6 | `activate(ref:)`, `back()`, `currentSnapshot()`, `fill(ref:text:)`, `navigate(to:)` | BrowserAdapterContractTests.bridgeForwarding, bridgePropagatesErrors, browserEndToEnd (host conformer); CLIProviderContractTests.agentBrowserArgv (real conformer) | Covered |
| `BrowserSemanticBridge` (struct) | 6 | `activate(ref:)`, `captureSnapshot()`, `fill(ref:text:)`, `init(provider:pageURL:)`, `preflight(url:)` | BrowserAdapterContractTests.bridgeForwarding, bridgeMapsFields, bridgePropagatesErrors, browserEndToEnd; CLIProviderContractTests.agentBrowserSnapshot; BrowserDesktopAdapterTests.browserBridgeMapping | Covered |
| `BrowserSnapshot` (struct) | 6 | `elements`, `init(title:url:kind:elements:)`, `kind`, `title`, `url` | ValueTypeContractTests.adapterValueTypes; BrowserAdapterContractTests.parser* | Covered |
| `BrowserSnapshotParser` (struct) | 2 | `parse(data:fallbackURL:)` | BrowserAdapterContractTests.parserInvalidInput, parserDefaults, parserObservedLimits, parserLargeInput; BrowserDesktopAdapterTests.browserParser | Covered |
| `CUADriverProvider` (struct) | 8 | `click(token:pid:windowID:)`, `executableURL`, `init(executableURL:)`, `listWindowsJSON()`, `run(arguments:)`, `typeText(_:token:pid:windowID:)`, `windowStateJSON(pid:windowID:)` | CLIProviderContractTests.cuaDriverArgv, cuaDriverFailures, stderrMerged, concurrentRuns, missingExecutable; HostProcessRunnerTests.largeOutputDoesNotDeadlock | Covered |
| `ComputerUseAppIntentBridge` (protocol) | 2 | `descriptor(for:)` | ComputerUseCatalogTests.appIntentBridgeMapping; CatalogContractTests.emptyAndBridgeOrder | Covered |
| `ComputerUseApproval` (struct) | 6 | `actionID`, `expiresAt`, `init(actionID:issuedAt:expiresAt:)`, `isValid(at:)`, `issuedAt` | ValueTypeContractTests.approvalWindow; ControllerExecutionContractTests.invalidApprovalWindowsDenied, readOnlyPolicyMatrix; VerificationRegressionTests.mismatchedApprovalIsRefused; ComputerUseSafetyTests.testApprovalExpiryMidFlight | Covered |
| `ComputerUseCatalog` (struct) | 6 | `actions`, `init(actions:)`, `init(bridging:intentIDs:)`, `register(on:execute:verifiers:)`, `registerOrThrow(on:execute:verifiers:)` | ComputerUseCatalogTests (all 8); CatalogContractTests (all 4); DesktopAdapterContractTests.desktopEndToEnd | Covered |
| `ComputerUseController` (class) | 17 | `availableActions()`, `execute(actionID:)`, `executionLimits`, `init(observationProvider:permissionPolicy:auditSink:limits:)`, `isRegistered(id:)`, `lastSnapshot`, `observe()`, `pause()`, `register(_:)`, `register(descriptor:execute:verify:)`, `removeAction(id:)`, `requestFallback(_:)`, `resume(actionID:)`, `start(actionID:)`, `state`, `stop()` | ControllerRegistryContractTests, ControllerExecutionContractTests, ControllerObservationContractTests, ControllerLifecycleContractTests, ControllerFallbackContractTests, VerificationRegressionTests, ComputerUseSafetyTests, ComputerUseLimitsTests, ArchonComputerUseTests | Covered |
| `ComputerUseError` (enum) | 12 | `actionCancelled(_:)`, `actionNotFound(_:)`, `approvalRequired(_:)`, `errorDescription`, `invalidDescriptor(_:)`, `limitsExceeded(_:)`, `observationUnavailable`, `permissionDenied(_:)`, `staleObservation(_:)`, `stopped`, `verificationFailed(_:)` | ValueTypeContractTests.errorDescriptions; every error case is also thrown and matched by a controller/adapter test | Covered |
| `ComputerUseExecutionLimits` (struct) | 7 | `default`, `init(maximumActionsPerSession:maximumActionIDLength:maximumElementsPerSnapshot:)`, `isValidActionID(_:)`, `maximumActionIDLength`, `maximumActionsPerSession`, `maximumElementsPerSnapshot` | ValueTypeContractTests.limitsDefaultsAndClamping, actionIDAllowlist; VerificationRegressionTests.decodedLimitsAreClamped; ControllerRegistryContractTests.executionLimitsProperty, customIDLengthLimit; ComputerUseLimitsTests | Covered |
| `ComputerUseFallbackRequest` (struct) | 6 | `actionID`, `init(actionID:reason:uncertainty:maximumAttempts:)`, `maximumAttempts`, `reason`, `uncertainty` | ValueTypeContractTests.resultAndFallbackRoundTrip; ControllerFallbackContractTests; ComputerUseSafetyTests.testFallback* | Covered |
| `ComputerUseObservationProvider` (protocol) | 2 | `captureSnapshot()` | All controller tests with observation providers; BrowserSemanticBridge/DesktopSemanticBridge/DesktopObservationProvider conformers | Covered |
| `ComputerUsePermissionPolicy` (protocol) | 6 | `allows(_:action:)`, `allowsFallback(_:)`, `allowsFallback(_:)`, `approval(for:action:)`, `approval(for:action:)` | ControllerExecutionContractTests.readOnlyPolicyMatrix (default approval/allowsFallback), nilApprovalDenied, invalidApprovalWindowsDenied; ComputerUseSafetyTests.testFallbackOptInApprovesBoundedRequests | Covered |
| `ComputerUsePostcondition` (struct) | 4 | `id`, `init(id:verify:)`, `verify` | ValueTypeContractTests.descriptorDefaults; ComputerUseCatalogTests.postconditionEnforced; CatalogContractTests.unresolvedPostcondition | Covered |
| `ComputerUseRisk` (enum) | 7 | `destructive`, `external`, `modify`, `navigate`, `read`, `sensitive` | ValueTypeContractTests.enumRawValues; ControllerExecutionContractTests.readOnlyPolicyMatrix (all 6 cases) | Covered |
| `ComputerUseSessionState` (enum) | 6 | `executing`, `idle`, `observing`, `paused`, `stopped` | ValueTypeContractTests.enumRawValues; ControllerLifecycleContractTests; VerificationRegressionTests (observing/executing/paused/stopped/idle transitions) | Covered |
| `DesktopActionCatalog` (struct) | 4 | `click(token:id:)`, `navigate(windowID:id:)`, `typeText(id:)` | DesktopAdapterContractTests.desktopCatalogFields, desktopEndToEnd; BrowserDesktopAdapterTests.desktopCatalogRisks | Covered |
| `DesktopElementSnapshot` (struct) | 6 | `init(token:role:label:value:)`, `label`, `role`, `token`, `value` | ValueTypeContractTests.adapterValueTypes; DesktopAdapterContractTests.desktopParser | Covered |
| `DesktopObservationProvider` (struct) | 4 | `captureSnapshot()`, `init(driver:window:)`, `snapshot()` | CLIProviderContractTests.desktopObservationProvider, desktopObservationFailure | Covered |
| `DesktopSemanticBridge` (struct) | 7 | `activate(token:window:)`, `captureSnapshot()`, `captureSnapshot(window:)`, `init(provider:)`, `typeText(_:token:window:)`, `verify(window:predicate:)` | DesktopAdapterContractTests.windowScopedCapture, providerCapture, forwardingAndVerify, desktopEndToEnd; BrowserDesktopAdapterTests.desktopBridgeMapping | Covered |
| `DesktopSnapshot` (struct) | 4 | `elements`, `init(window:elements:)`, `window` | ValueTypeContractTests.adapterValueTypes; DesktopAdapterContractTests.desktopParser | Covered |
| `DesktopSnapshotParser` (struct) | 2 | `parse(data:window:)` | DesktopAdapterContractTests.desktopParser; BrowserDesktopAdapterTests.desktopParser; CLIProviderContractTests.desktopObservationProvider | Covered |
| `DesktopWindow` (struct) | 6 | `appIdentifier`, `init(pid:windowID:appIdentifier:title:)`, `pid`, `title`, `windowID` | ValueTypeContractTests.adapterValueTypes; DesktopAdapterContractTests.* | Covered |
| `DesktopWindowProvider` (protocol) | 6 | `activate(token:window:)`, `listWindows()`, `snapshot(window:)`, `typeText(_:token:window:)`, `verify(window:predicate:)` | DesktopAdapterContractTests (listWindows/snapshot/activate/typeText via DesktopSemanticBridge). verify(window:predicate:) has no library caller: see limitations | Covered except `verify(window:predicate:)` |
| `ReadOnlyComputerUsePolicy` (struct) | 5 | `allows(_:action:)`, `allowsFallback(_:)`, `approval(for:action:)`, `init()` | ControllerExecutionContractTests.readOnlyPolicyMatrix, defaultPolicyIsReadOnly; ComputerUseSafetyTests.testAuditRecordsOutcomes | Covered |
| `SemanticAction` (struct) | 9 | `description`, `execute`, `id`, `init(id:description:risk:targetElementID:precondition:verify:execute:)`, `precondition`, `risk`, `targetElementID`, `verify` | ValueTypeContractTests.semanticActionFields; all controller execution tests | Covered |
| `SemanticActionDescriptor` (struct) | 9 | `description`, `id`, `init(id:description:risk:targetRole:requiresApproval:postconditionID:)`, `postconditionID`, `requiresApproval`, `requiresPostcondition`, `risk`, `targetRole` | ValueTypeContractTests.descriptorDefaults; ComputerUseCatalogTests.modifyRequiresPostcondition; ControllerRegistryContractTests.descriptorRegistration, descriptorTargetRoleUsesLastSnapshot | Covered |
| `SemanticActionResult` (struct) | 5 | `actionID`, `init(actionID:succeeded:message:)`, `message`, `succeeded` | ValueTypeContractTests.resultAndFallbackRoundTrip; ControllerExecutionContractTests.unsuccessfulResult | Covered |
| `SemanticElement` (struct) | 6 | `id`, `init(id:role:label:value:)`, `label`, `role`, `value` | ValueTypeContractTests.semanticRoundTrip; bridge mapping tests | Covered |
| `SemanticSnapshot` (struct) | 6 | `capturedAt`, `elements`, `init(screenID:elements:capturedAt:revision:)`, `revision`, `screenID` | ValueTypeContractTests.semanticRoundTrip; ArchonComputerUseTests.snapshotRevisionIsPersisted; ControllerObservationContractTests.snapshotLimitBoundary | Covered |

**213 of 214 are covered** by tests that check observable behavior. The one
exception is `DesktopWindowProvider.verify(window:predicate:)`. It is a protocol
requirement that no library code calls (`DesktopSemanticBridge.verify` takes a
fresh `snapshot(window:)` and evaluates the predicate itself). A test of it would
only test a test double, so it is listed as a limitation and not counted.

## Tests added (78 test functions, 5 new files)

| File | Suites | Tests |
| --- | --- | --- |
| `VerificationRegressionTests.swift` | Verification regressions | 5 |
| `ControllerContractTests.swift` | registry / execution / observation / lifecycle and concurrency / visual fallback | 33 (`readOnlyPolicyMatrix` is parameterized over all 6 risks) |
| `ValueTypeContractTests.swift` | Value type contracts | 10 |
| `AdapterContractTests.swift` | Browser adapter / Desktop adapter / Catalog contracts | 19 |
| `CLIProviderContractTests.swift` (macOS) | Host CLI provider contracts | 11 |

Before this work the bundle had 34 tests in 6 suites. It now has **112 tests in 17 suites**.

Coverage by category:

- **Normal:** execute/start/resume, catalog registration, bridge mapping,
  CLI argv/parse, browser and desktop end-to-end flows.
- **Boundary/limits:** inclusive ID length (128/129, UTF-8 bytes, multi-byte),
  inclusive element limit (N passes, N+1 fails without replacing `lastSnapshot`),
  inclusive approval window bounds (0 s and 300 s), uncertainty 0/1 inclusive with
  ±∞ and out-of-range values refused, init and decode clamping, a 5,000-element
  parse, and the budget shared by execute/start/resume.
- **Invalid input/error:** every `ComputerUseError` case is thrown and matched.
  Also: malformed/non-object JSON, missing or ill-typed fields, missing
  executables, non-zero exit codes on every CLI verb, host error propagation, nil,
  future-dated, expired or mismatched approvals, and partial `registerOrThrow`.
- **State/lifecycle:** idle/observing/executing/paused/stopped transitions,
  stop → refuse → resume, pause during the host closure and during `verify`,
  execute after pause, and stop with a pending non-cooperative task followed by
  resume.
- **Concurrency/cancellation:** 16 parallel executes against one in-flight
  action, cooperative cancellation seen inside the host task, a concurrent host
  `observe()` during execution, and 12 concurrent CLI process runs.
- **Integration/cross-product:** `ArchonCore.ArchonAuditSink` audit events
  (category, outcome, risk metadata). Browser end-to-end: `BrowserSemanticBridge`
  + `BrowserActionCatalog` + `ComputerUseController`. Desktop end-to-end:
  `DesktopSemanticBridge` + `DesktopActionCatalog` + `ComputerUseCatalog`.
  `DesktopObservationProvider` + `CUADriverProvider` feeding `observe()`.

### Mocking policy

Only external I/O is replaced:

- `BrowserPageProvider`/`DesktopWindowProvider` in-memory hosts stand in for
  Chrome/CDP and macOS Accessibility.
- `ComputerUseObservationProvider` fixtures stand in for host UI state.
- `/bin/sh` fake CLIs (`FakeCLI` in `CLIProviderContractTests.swift`) stand in
  for `agent-browser` and `cua-driver`. They record argv and return fixed stdout
  and exit codes.

The controller, catalogs, bridges, parsers, CLI providers and the internal
process runner all run unmodified.

## Bugs fixed (all in `Sources/ArchonComputerUse/ArchonComputerUse.swift`)

| ID | Reproducing test | Expected | Actual before fix | Fix |
| --- | --- | --- | --- | --- |
| BUG-1a | `VerificationRegressionTests.observeDoesNotClearStoppedState` | `observe()` on a stopped controller leaves it `.stopped`, and `execute` throws `.stopped` until `resume` | `observe()` set `.observing` then `.idle` unconditionally, which silently un-stopped the session; `execute` then succeeded without `resume` | `observe()` only moves idle → observing → idle and leaves any other state alone |
| BUG-1b | `VerificationRegressionTests.concurrentObserveDoesNotCancelInFlightAction` | A host `observe()` during an in-flight action does not affect it | State `.executing` was overwritten to `.idle`, so the action failed with `.actionCancelled` | Same fix. The post-action guards in `execute` now expect `.executing` |
| BUG-2 | `VerificationRegressionTests.decodedLimitsAreClamped` | Decoded `ComputerUseExecutionLimits` keep the documented `>= 1` clamp | The synthesized decoder accepted 0 and negative values, which bypassed `init` | Custom `init(from:)` that delegates to the clamping initializer |
| BUG-3 | `VerificationRegressionTests.mismatchedApprovalIsRefused` | An approval is bound to the action it was issued for | A valid approval for `some.other.action` authorized `record.delete`, and the host closure ran | `execute` requires `approval.actionID == action.id`, otherwise `.permissionDenied` |
| BUG-4 | `VerificationRegressionTests.pauseDuringVerifyFailsClosed` | No success is reported after `pause()` | With an observation provider, the state was already `.idle` during `verify`, so `pause()` was a no-op and success was returned | State stays `.executing` through `verify`, and the final guard also requires `.executing`. A fresh `execute` still supersedes an earlier pause (`if state == .paused { state = .idle }` after the execution is claimed), so existing behavior is preserved |

Evidence that the tests failed before the fix (same build of the test files,
`xcrun xctest`, run before the source change):

```
✘ Test "BUG-1: observe() on a stopped controller keeps it stopped" recorded an issue at VerificationRegressionTests.swift:68:9: Expectation failed: await controller.state == .stopped
✘ Test "BUG-1: a host observe() during an in-flight action does not cancel it" recorded an issue at VerificationRegressionTests.swift:77:6: Caught error: .actionCancelled("slow")
✘ Test "BUG-2: decoded execution limits keep the >= 1 clamp" recorded an issue at VerificationRegressionTests.swift:110:9: Expectation failed: limits.maximumActionsPerSession == 1
✘ Test "BUG-3: an approval issued for a different action ID is refused" recorded an issue at VerificationRegressionTests.swift:127:9: Expectation failed: await executed.count == 0
✘ Test "Pause during a host verify closure prevents a successful result" recorded an issue at VerificationRegressionTests.swift:154:15: Expectation failed: an error was expected but none was thrown ...
✘ Test run with 39 tests in 7 suites failed after 0.415 seconds with 12 issues.
```

After the fix: `✔ Test run with 39 tests in 7 suites passed`. All 34 tests that
existed before still pass.

## Commands and results

```
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonComputerUse
  -> Build complete! (exit 0; only warning is the package-level "found 1 file(s) which are unhandled" for 'archonkit')
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonComputerUseTests
  -> Build complete! (exit 0; a clean rebuild of all ArchonComputerUse sources and tests emitted no warnings or errors in these files)
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer xcrun xctest .build/out/Products/Debug/ArchonComputerUseTests.xctest
  -> ✔ Test run with 112 tests in 17 suites passed (exit 0). Ran 4 times in a row: 1.30 s, 1.71 s, 1.51 s, 1.47 s, no failures.
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift Tools/verify-product-scope.swift  -> exit 0
git diff --check                                                                                           -> clean
```

This is the complete `ArchonComputerUseTests` bundle. No subset was needed,
because the product does not link any macOS-27-only framework.

## Edge cases proven (observed behavior that is not a bug)

- Re-registering an existing ID silently replaces the action
  (`reRegistrationReplaces`).
- Denied, failed and thrown actions do not consume the session budget. Only
  successful actions count.
- `isValidActionID` uses `CharacterSet.alphanumerics`, so non-ASCII letters and
  digits (for example `ไทย`) are accepted. Path and shell metacharacters,
  whitespace, NUL and `@` are refused.
- A fresh `execute` after `pause()` is allowed. Only `.stopped` requires
  `resume`.
- After `stop()`, `resume` can start a new action while an earlier
  non-cooperative host closure is still running. The late result of that earlier
  closure is always rejected with `.actionCancelled`.
- `BrowserSnapshotParser` ignores the top-level `kind` (always `.web`) and the
  per-element `url`. Elements without a `ref` get `@e<index>`. Invalid JSON gives
  an empty page at the fallback URL. `DesktopSnapshotParser` skips elements whose
  token is empty or missing.
- `BrowserSemanticBridge` uses the live page URL as `screenID`, and its
  `pageURL` init argument is unused. `DesktopSemanticBridge.captureSnapshot()`
  uses the first listed window and throws `.observationUnavailable` when there are
  no windows.
- The CLI hosts merge stderr into the returned output and propagate launch
  errors for missing executables.

## Limitations

- **Real external tools were not run.** The real `agent-browser` and `cua-driver`
  binaries, Chrome/CDP and macOS Accessibility (TCC permission) are not on this VM
  and cannot be granted to an unhosted test bundle. The strongest contract test
  possible here is the `/bin/sh` fake CLI, which checks exact argv, exit-code
  handling, output propagation and parsing. Live CLI behavior, including its real
  JSON schema, is untested.
- **CLI argument injection.** Text and refs are passed to the CLIs as
  positional argv without a `--` separator. If the real CLI parses options after
  positionals, a value like `--session=x` could be read as an option. This depends
  on the external CLI's argument parser, which I could not verify here, so it is
  reported and not changed.
- **No cancellation or timeout for CLI runs.** `HostProcessRunner` does not
  support either, so a hung CLI blocks its caller indefinitely.
- **`requestFallback` ignores session state.** It is a governance gate only, and
  approves even on a stopped controller. The host is still responsible for the
  fallback itself.
- **`DesktopWindowProvider.verify(window:predicate:)` has no library caller,**
  so it is not counted as covered.
- **iOS and other platforms were not run.** Only the macOS test run was done in
  this session. The CLI hosts are `#if os(macOS)` by design.
