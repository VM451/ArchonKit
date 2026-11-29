# ArchonCore verification report

Branch `devin/verification-archoncore-4b24fe25`, based on `4b24fe25ff85d85d7c2a944bd361dc5407a48301`. All evidence below was generated in this verification session (2026-11-29) on a macOS 26.6.2 arm64 VM with Xcode 27 RC (`/Applications/Xcode-27.0-RC.app/Contents/Developer`).

## Purpose

`ArchonCore` is the dependency-free foundation shared by every ArchonKit product. It provides:

- capability discovery and fail-closed gating (`ArchonCapabilityRegistry`, `ArchonCapabilityStatus`, `ArchonCapabilityError`, `ArchonPermission`, `ArchonCapabilityProbeID`);
- audit/logging contracts with secret redaction (`ArchonAuditEvent`, `ArchonAuditSink`, `ArchonLogger`, `ArchonRedactor`);
- device and model-memory budgeting (`ArchonDeviceCapabilities`, `ArchonModelMemoryBudget`, `ArchonOSVersion`, platform/runtime/task/thermal enums);
- egress policy (`ArchonNetworkPolicy`, `ArchonNetworkPolicyError`) and ZeroCloud enforcement (`ArchonNetworkSecurity`, `ArchonNetworkBoundary`);
- shared error/cancellation semantics (`ArchonCoreError`, `Error.isCancellation`) and the `ArchonStructuredOutputProvider` contract.

## Inventory method

1. `swift build --target ArchonCore`, then
   `xcrun swift-symbolgraph-extract -module-name ArchonCore -I .build/out/Products/Debug -sdk $(xcrun --show-sdk-path --sdk macosx) -target arm64-apple-macosx27.0 -minimum-access-level public -output-dir /tmp/sg2`
   (first attempt with `-target arm64-apple-macosx26.0` failed: the module's minimum deployment target is macOS 27.0).
2. The graph (`ArchonCore.symbols.json` + `ArchonCore@Swift.symbols.json`, 297 symbols on the base commit) was filtered to symbols whose declaration location is in `Sources/ArchonCore`. Compiler-synthesized members (`Equatable.==`, `Hashable.hash(into:)`, `RawRepresentable.init(rawValue:)`, synthesized `Codable`, `CaseIterable.allCases`, default protocol-extension members) were excluded as rows but are exercised by the round-trip/raw-value/equality tests below.
3. The list was cross-checked against a source scan of every `public` declaration in the four source files and against the existing tests.

Result after the fixes: **180 source-declared public symbols** (178 on the base commit + `Error.isCancellation` from the `@Swift` extension graph + the new explicit `ArchonAuditEvent.init(from:)`).

| Kind | Count |
| --- | --- |
| property | 54 |
| enum case | 53 |
| enum | 16 |
| init | 14 |
| method | 13 |
| type property (incl. presets such as `ArchonNetworkPolicy.publicInternet`, probe IDs, `ArchonDeviceCapabilities.current`) | 10 |
| struct | 9 |
| type method | 5 |
| protocol | 3 |
| class | 2 |
| operator (`ArchonOSVersion.<`) | 1 |

Configuration options covered: `ArchonNetworkPolicy(allowsHTTP:allowsLocalNetwork:)` and its `publicInternet`/`localDevelopment` presets, `ArchonCapabilityStatus` state/permissions/reason, `ArchonDeviceCapabilities` init parameters (platform, memory, thermal, loaded-model bytes), and ZeroCloud process (`setProcessZeroCloudEnabled`) vs task (`withZeroCloud`) scope.

## Test suites

| File | Suite | Tests | Status |
| --- | --- | --- | --- |
| `ArchonCoreTests.swift` | `ArchonCoreTests` | 9 | existing, unchanged |
| `ArchonCoreCoverageTests.swift` | `ArchonCoreCoverageTests` | 22 | existing (3 ZeroCloud tests moved out) |
| `ArchonCoreVerificationTests.swift` | `ArchonCoreValueContractTests` | 13 | new |
| | `ArchonCoreAuditContractTests` | 6 | new |
| | `ArchonCapabilityRegistryContractTests` | 8 | new |
| | `ArchonDeviceBudgetContractTests` | 9 | new |
| | `ArchonNetworkPolicyContractTests` | 9 | new |
| | `ArchonNetworkSecurityProcessStateTests` (`.serialized`) | 9 | 6 new + 3 moved |
| | `ArchonCoreIntegrationTests` | 3 | new |

Totals: 34 tests on the base commit, 88 after verification (**54 new test functions**, several parameterized). The three existing tests `zeroCloudScoping`, `zeroCloudEnforcement` and `zeroCloudIsolation` were moved verbatim in behavior into the serialized `ArchonNetworkSecurityProcessStateTests` suite because the new process-wide `setProcessZeroCloudEnabled` tests mutate global state; leaving them in a parallel suite would make them racy.

Test doubles: `RecordingLogger`, `RecordingAuditSink`, `CapturingStructuredProvider` and `SlowStructuredProvider` are conformers of ArchonCore's *protocols* (the protocol contract is what is tested — ArchonCore ships no concrete provider). No ArchonCore type is mocked; no network I/O is mocked — `resolverInterpretsShorthand` calls the real Darwin `getaddrinfo` on numeric hosts only (no DNS traffic).

## API coverage matrix

Test names are `Suite.function`. Every row has at least one test asserting concrete observable behavior (values, thrown errors, state changes, encoded output). Pure enum cases are covered by `enumRawValues` (exact raw string per case, exact `allCases` set) and `enumCodable` (round-trip of every case and rejection of an unknown raw value).

| Symbol | Kind | Covering tests |
| --- | --- | --- |
| `ArchonAuditEvent` | struct | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.action` | property | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.category` | property | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.createdAt` | property | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.id` | property | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.init(from:)` | init | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.init(id:category:action:outcome:metadata:createdAt:)` | init | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.metadata` | property | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditEvent.outcome` | property | `ArchonCoreAuditContractTests.auditEventDefaults`, `ArchonCoreAuditContractTests.auditEventDecodeRedacts`, `ArchonCoreCoverageTests.auditEventInit`, `ArchonCoreTests.auditEventsRedactSecrets` |
| `ArchonAuditSink` | protocol | `ArchonCoreAuditContractTests.auditSinkContract`, `ArchonCoreCoverageTests.noOps` |
| `ArchonAuditSink.record(_:)` | method | `ArchonCoreAuditContractTests.auditSinkContract`, `ArchonCoreCoverageTests.noOps` |
| `ArchonCapability` | struct | `ArchonCoreValueContractTests.capabilityValue`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails`, `ArchonCoreTests.capabilityRegistryFailsClosed` |
| `ArchonCapability.description` | property | `ArchonCoreValueContractTests.capabilityValue`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails`, `ArchonCoreTests.capabilityRegistryFailsClosed` |
| `ArchonCapability.id` | property | `ArchonCoreValueContractTests.capabilityValue`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails`, `ArchonCoreTests.capabilityRegistryFailsClosed` |
| `ArchonCapability.init(id:description:)` | init | `ArchonCoreValueContractTests.capabilityValue`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails`, `ArchonCoreTests.capabilityRegistryFailsClosed` |
| `ArchonCapabilityError` | enum | `ArchonCoreValueContractTests.capabilityErrorEquality`, `ArchonCoreCoverageTests.capabilityErrorDescriptions`, `ArchonCapabilityRegistryContractTests.exactIdentifiers`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails` |
| `ArchonCapabilityError.errorDescription` | property | `ArchonCoreValueContractTests.capabilityErrorEquality`, `ArchonCoreCoverageTests.capabilityErrorDescriptions`, `ArchonCapabilityRegistryContractTests.exactIdentifiers`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails` |
| `ArchonCapabilityError.isCancellation` | property | `ArchonCoreValueContractTests.cancellationClassification` |
| `ArchonCapabilityError.notRegistered(_:)` | enum.case | `ArchonCoreValueContractTests.capabilityErrorEquality`, `ArchonCoreCoverageTests.capabilityErrorDescriptions`, `ArchonCapabilityRegistryContractTests.exactIdentifiers`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails` |
| `ArchonCapabilityError.permissionsRequired(id:permissions:)` | enum.case | `ArchonCoreValueContractTests.capabilityErrorEquality`, `ArchonCoreCoverageTests.capabilityErrorDescriptions`, `ArchonCapabilityRegistryContractTests.exactIdentifiers`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails` |
| `ArchonCapabilityError.unavailable(id:reason:)` | enum.case | `ArchonCoreValueContractTests.capabilityErrorEquality`, `ArchonCoreCoverageTests.capabilityErrorDescriptions`, `ArchonCapabilityRegistryContractTests.exactIdentifiers`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails` |
| `ArchonCapabilityProbeID` | enum | `ArchonCoreValueContractTests.probeIdentifierValues`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityProbeID.agentEval` | type.property | `ArchonCoreValueContractTests.probeIdentifierValues`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityProbeID.agentGuardrails` | type.property | `ArchonCoreValueContractTests.probeIdentifierValues`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityProbeID.agentHandoff` | type.property | `ArchonCoreValueContractTests.probeIdentifierValues`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityProbeID.contextContributorLatency` | type.property | `ArchonCoreValueContractTests.probeIdentifierValues`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityProbeID.contextSummarization` | type.property | `ArchonCoreValueContractTests.probeIdentifierValues`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityProbeID.contextTokenProfiles` | type.property | `ArchonCoreValueContractTests.probeIdentifierValues`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityRegistry` | class | `ArchonCapabilityRegistryContractTests.duplicateInit`, `ArchonCapabilityRegistryContractTests.emptyRegistry`, `ArchonCapabilityRegistryContractTests.concurrentMutation` |
| `ArchonCapabilityRegistry.allStatuses()` | method | `ArchonCapabilityRegistryContractTests.emptyRegistry`, `ArchonCapabilityRegistryContractTests.concurrentMutation`, `ArchonCoreTests.capabilityRegistryDiscoveryOrder` |
| `ArchonCapabilityRegistry.init(statuses:)` | init | `ArchonCapabilityRegistryContractTests.duplicateInit`, `ArchonCapabilityRegistryContractTests.emptyRegistry`, `ArchonCapabilityRegistryContractTests.concurrentMutation` |
| `ArchonCapabilityRegistry.register(_:)` | method | `ArchonCapabilityRegistryContractTests.duplicateInit`, `ArchonCapabilityRegistryContractTests.emptyRegistry`, `ArchonCapabilityRegistryContractTests.concurrentMutation` |
| `ArchonCapabilityRegistry.registerAvailable(id:description:requiredPermissions:reason:)` | method | `ArchonCapabilityRegistryContractTests.registerAvailableDetails`, `ArchonCoreCoverageTests.probeConstantRegistration` |
| `ArchonCapabilityRegistry.remove(id:)` | method | `ArchonCapabilityRegistryContractTests.concurrentMutation`, `ArchonCoreCoverageTests.registryPermissionsAndMutation` |
| `ArchonCapabilityRegistry.require(_:grantedPermissions:)` | method | `ArchonCapabilityRegistryContractTests.exactIdentifiers`, `ArchonCapabilityRegistryContractTests.errorPrecedence`, `ArchonCapabilityRegistryContractTests.nonAvailableStatesFailClosed`, `ArchonCoreCoverageTests.registryBlankID`, `ArchonCoreCoverageTests.registryPermissionsAndMutation`, `ArchonCoreTests.capabilityRegistryFailsClosed` |
| `ArchonCapabilityRegistry.status(for:)` | method | `ArchonCapabilityRegistryContractTests.emptyRegistry`, `ArchonCapabilityRegistryContractTests.registerAvailableDetails` |
| `ArchonCapabilityState` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.nonAvailableStatesFailClosed` |
| `ArchonCapabilityState.available` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.nonAvailableStatesFailClosed` |
| `ArchonCapabilityState.degraded` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.nonAvailableStatesFailClosed` |
| `ArchonCapabilityState.restricted` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.nonAvailableStatesFailClosed` |
| `ArchonCapabilityState.unavailable` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.nonAvailableStatesFailClosed` |
| `ArchonCapabilityState.unsupported` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.nonAvailableStatesFailClosed` |
| `ArchonCapabilityStatus` | struct | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCapabilityStatus.capability` | property | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCapabilityStatus.init(capability:state:requiredPermissions:reason:observedAt:)` | init | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCapabilityStatus.isAvailable` | property | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCapabilityStatus.observedAt` | property | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCapabilityStatus.reason` | property | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCapabilityStatus.requiredPermissions` | property | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCapabilityStatus.state` | property | `ArchonCoreValueContractTests.capabilityStatusValue`, `ArchonCapabilityRegistryContractTests.requireReturnsStatus` |
| `ArchonCore` | enum | `ArchonCoreValueContractTests.namespaceIsUninhabited` |
| `ArchonCoreError` | enum | `ArchonCoreValueContractTests.coreErrorDescriptions`, `ArchonCoreCoverageTests.coreErrorsAndCancellation`, `ArchonCoreCoverageTests.registryBlankID` |
| `ArchonCoreError.cancelled` | enum.case | `ArchonCoreValueContractTests.coreErrorDescriptions`, `ArchonCoreCoverageTests.coreErrorsAndCancellation`, `ArchonCoreCoverageTests.registryBlankID` |
| `ArchonCoreError.errorDescription` | property | `ArchonCoreValueContractTests.coreErrorDescriptions`, `ArchonCoreCoverageTests.coreErrorsAndCancellation`, `ArchonCoreCoverageTests.registryBlankID` |
| `ArchonCoreError.invalidConfiguration(_:)` | enum.case | `ArchonCoreValueContractTests.coreErrorDescriptions`, `ArchonCoreCoverageTests.coreErrorsAndCancellation`, `ArchonCoreCoverageTests.registryBlankID` |
| `ArchonCoreError.invalidIdentifier(_:)` | enum.case | `ArchonCoreValueContractTests.coreErrorDescriptions`, `ArchonCoreCoverageTests.coreErrorsAndCancellation`, `ArchonCoreCoverageTests.registryBlankID` |
| `ArchonCoreError.isCancellation` | property | `ArchonCoreValueContractTests.cancellationClassification`, `ArchonCoreCoverageTests.coreErrorsAndCancellation` |
| `ArchonCoreError.unsupportedPlatform(_:)` | enum.case | `ArchonCoreValueContractTests.coreErrorDescriptions`, `ArchonCoreCoverageTests.coreErrorsAndCancellation`, `ArchonCoreCoverageTests.registryBlankID` |
| `ArchonDeviceCapabilities` | struct | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.availableMemoryBytes` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.current` | type.property | `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.deviceArchitecture` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.deviceDisplayName` | property | `ArchonDeviceBudgetContractTests.macOSDisplayNames`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.init(from:)` | init | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonCoreCoverageTests.deviceDecodeDefaults` |
| `ArchonDeviceCapabilities.init(platform:osVersion:physicalMemoryBytes:availableMemoryBytes:processorCount:deviceArchitecture:supportsAppleFoundationModels:supportsCoreAI:thermalState:loadedModelMemoryBytes:)` | init | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.loadedModelMemoryBytes` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.modelMemoryBudget` | property | `ArchonDeviceBudgetContractTests.predictedLimitTiers`, `ArchonDeviceBudgetContractTests.macOSEnvelopeIsMonotonic`, `ArchonDeviceBudgetContractTests.budgetInvariants`, `ArchonDeviceBudgetContractTests.zeroPhysicalMemory`, `ArchonCoreTests.calculatesModelBudget`, `ArchonCoreTests.accountsForOtherLoadedModels` |
| `ArchonDeviceCapabilities.osVersion` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.physicalMemoryBytes` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.platform` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.processorCount` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.recommendedModelMemoryBytes` | property | `ArchonDeviceBudgetContractTests.predictedLimitTiers`, `ArchonDeviceBudgetContractTests.macOSEnvelopeIsMonotonic`, `ArchonDeviceBudgetContractTests.budgetInvariants`, `ArchonDeviceBudgetContractTests.zeroPhysicalMemory`, `ArchonCoreTests.calculatesModelBudget`, `ArchonCoreTests.accountsForOtherLoadedModels` |
| `ArchonDeviceCapabilities.supportsAppleFoundationModels` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.supportsCoreAI` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonDeviceCapabilities.thermalState` | property | `ArchonCoreValueContractTests.deviceCapabilitiesCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonLogLevel` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreAuditContractTests.loggerContract` |
| `ArchonLogLevel.debug` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreAuditContractTests.loggerContract` |
| `ArchonLogLevel.error` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreAuditContractTests.loggerContract` |
| `ArchonLogLevel.info` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreAuditContractTests.loggerContract` |
| `ArchonLogLevel.warning` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreAuditContractTests.loggerContract` |
| `ArchonLogger` | protocol | `ArchonCoreAuditContractTests.loggerContract`, `ArchonCoreCoverageTests.noOps` |
| `ArchonLogger.log(_:message:)` | method | `ArchonCoreAuditContractTests.loggerContract`, `ArchonCoreCoverageTests.noOps` |
| `ArchonMemoryBudgetConfidence` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.macOSConfidence` |
| `ArchonMemoryBudgetConfidence.observedHeadroom` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.macOSConfidence` |
| `ArchonMemoryBudgetConfidence.platformHeuristic` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.macOSConfidence` |
| `ArchonModelCapabilities` | struct | `ArchonCoreValueContractTests.modelCapabilitiesValue` |
| `ArchonModelCapabilities.init(tasks:supportsStreaming:supportsToolCalling:supportsStructuredOutput:)` | init | `ArchonCoreValueContractTests.modelCapabilitiesValue` |
| `ArchonModelCapabilities.supportsStreaming` | property | `ArchonCoreValueContractTests.modelCapabilitiesValue` |
| `ArchonModelCapabilities.supportsStructuredOutput` | property | `ArchonCoreValueContractTests.modelCapabilitiesValue` |
| `ArchonModelCapabilities.supportsToolCalling` | property | `ArchonCoreValueContractTests.modelCapabilitiesValue` |
| `ArchonModelCapabilities.tasks` | property | `ArchonCoreValueContractTests.modelCapabilitiesValue` |
| `ArchonModelMemoryBudget` | struct | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.applicationGrowthReserveBytes` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.confidence` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.currentProcessHeadroomBytes` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.dynamicSafetyReserveBytes` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.init(predictedProcessLimitBytes:currentProcessHeadroomBytes:applicationGrowthReserveBytes:runtimeReserveBytes:dynamicSafetyReserveBytes:loadedModelMemoryBytes:recommendedModelMemoryBytes:confidence:)` | init | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.loadedModelMemoryBytes` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.predictedProcessLimitBytes` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.predictedProcessLimitGB` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.recommendedModelMemoryBytes` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.recommendedModelMemoryGB` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelMemoryBudget.runtimeReserveBytes` | property | `ArchonCoreValueContractTests.modelMemoryBudgetValue`, `ArchonDeviceBudgetContractTests.reserveFloors`, `ArchonDeviceBudgetContractTests.headroomAndDynamicBudget`, `ArchonCoreCoverageTests.budgetGBAndVisionOS` |
| `ArchonModelRuntime` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelRuntime.coreAI` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelRuntime.foundationModels` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelRuntime.mlx` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelRuntime.remote` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelRuntime.unknown` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask.audio` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask.classification` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask.embedding` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask.imageGeneration` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask.textGeneration` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask.unknown` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonModelTask.vision` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonNetworkBoundary` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonNetworkBoundary.denied` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonNetworkBoundary.hostApprovedRemote` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonNetworkBoundary.local` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable` |
| `ArchonNetworkPolicy` | struct | `ArchonNetworkPolicyContractTests.policyPresets`, `ArchonNetworkPolicyContractTests.independentSwitches`, `ArchonCoreCoverageTests.localDevPolicy` |
| `ArchonNetworkPolicy.allowsHTTP` | property | `ArchonNetworkPolicyContractTests.policyPresets`, `ArchonNetworkPolicyContractTests.independentSwitches`, `ArchonCoreCoverageTests.localDevPolicy` |
| `ArchonNetworkPolicy.allowsLocalNetwork` | property | `ArchonNetworkPolicyContractTests.policyPresets`, `ArchonNetworkPolicyContractTests.independentSwitches`, `ArchonCoreCoverageTests.localDevPolicy` |
| `ArchonNetworkPolicy.init(allowsHTTP:allowsLocalNetwork:)` | init | `ArchonNetworkPolicyContractTests.policyPresets`, `ArchonNetworkPolicyContractTests.independentSwitches`, `ArchonCoreCoverageTests.localDevPolicy` |
| `ArchonNetworkPolicy.localDevelopment` | type.property | `ArchonNetworkPolicyContractTests.policyPresets`, `ArchonNetworkPolicyContractTests.independentSwitches`, `ArchonCoreCoverageTests.localDevPolicy` |
| `ArchonNetworkPolicy.publicInternet` | type.property | `ArchonNetworkPolicyContractTests.policyPresets`, `ArchonNetworkPolicyContractTests.independentSwitches`, `ArchonCoreCoverageTests.localDevPolicy` |
| `ArchonNetworkPolicy.validate(_:)` | method | `ArchonNetworkPolicyContractTests.ipv4Boundaries`, `ArchonNetworkPolicyContractTests.ipv6Literals`, `ArchonNetworkPolicyContractTests.hostParsing`, `ArchonNetworkPolicyContractTests.numericShorthandRejected`, `ArchonNetworkPolicyContractTests.independentSwitches`, `ArchonCoreCoverageTests.publicPolicyBoundaries` |
| `ArchonNetworkPolicy.validateResolvedAddresses(_:)` | method | `ArchonNetworkPolicyContractTests.resolvedAddressEdges`, `ArchonCoreCoverageTests.resolvedAddresses` |
| `ArchonNetworkPolicyError` | enum | `ArchonNetworkPolicyContractTests.policyErrorLocalized`, `ArchonCoreCoverageTests.policyErrorDescriptions`, `ArchonNetworkPolicyContractTests.resolvedAddressEdges` |
| `ArchonNetworkPolicyError.errorDescription` | property | `ArchonNetworkPolicyContractTests.policyErrorLocalized`, `ArchonCoreCoverageTests.policyErrorDescriptions`, `ArchonNetworkPolicyContractTests.resolvedAddressEdges` |
| `ArchonNetworkPolicyError.invalidURL` | enum.case | `ArchonNetworkPolicyContractTests.policyErrorLocalized`, `ArchonCoreCoverageTests.policyErrorDescriptions`, `ArchonNetworkPolicyContractTests.resolvedAddressEdges` |
| `ArchonNetworkPolicyError.isCancellation` | property | `ArchonCoreValueContractTests.cancellationClassification` |
| `ArchonNetworkPolicyError.privateNetworkAddress` | enum.case | `ArchonNetworkPolicyContractTests.policyErrorLocalized`, `ArchonCoreCoverageTests.policyErrorDescriptions`, `ArchonNetworkPolicyContractTests.resolvedAddressEdges` |
| `ArchonNetworkPolicyError.resolutionFailed` | enum.case | `ArchonNetworkPolicyContractTests.policyErrorLocalized`, `ArchonCoreCoverageTests.policyErrorDescriptions`, `ArchonNetworkPolicyContractTests.resolvedAddressEdges` |
| `ArchonNetworkPolicyError.zeroCloudViolation(provider:)` | enum.case | `ArchonNetworkPolicyContractTests.policyErrorLocalized`, `ArchonCoreCoverageTests.policyErrorDescriptions`, `ArchonNetworkPolicyContractTests.resolvedAddressEdges` |
| `ArchonNetworkSecurity` | enum | `ArchonNetworkSecurityProcessStateTests.processWideToggle`, `ArchonNetworkSecurityProcessStateTests.zeroCloudEnforcement`, `ArchonNetworkSecurityProcessStateTests.zeroCloudScoping` |
| `ArchonNetworkSecurity.ensureLoopbackEndpointAllowed(_:provider:)` | type.method | `ArchonNetworkSecurityProcessStateTests.zeroCloudEnforcement`, `ArchonNetworkSecurityProcessStateTests.processWideToggle`, `ArchonNetworkSecurityProcessStateTests.zeroCloudScoping` |
| `ArchonNetworkSecurity.ensureRemoteNetworkAllowed(provider:)` | type.method | `ArchonNetworkSecurityProcessStateTests.processWideToggle`, `ArchonNetworkSecurityProcessStateTests.zeroCloudEnforcement`, `ArchonNetworkSecurityProcessStateTests.zeroCloudScoping` |
| `ArchonNetworkSecurity.isZeroCloudEnabled` | type.property | `ArchonNetworkSecurityProcessStateTests.processWideToggle`, `ArchonNetworkSecurityProcessStateTests.zeroCloudEnforcement`, `ArchonNetworkSecurityProcessStateTests.zeroCloudScoping` |
| `ArchonNetworkSecurity.setProcessZeroCloudEnabled(_:)` | type.method | `ArchonNetworkSecurityProcessStateTests.processWideToggle`, `ArchonNetworkSecurityProcessStateTests.concurrentToggles` |
| `ArchonNetworkSecurity.withZeroCloud(_:)` | type.method | `ArchonNetworkSecurityProcessStateTests.scopedReturnAndThrow`, `ArchonNetworkSecurityProcessStateTests.scopedInheritance`, `ArchonNetworkSecurityProcessStateTests.scopeOverridesProcess`, `ArchonNetworkSecurityProcessStateTests.scopedCancellation`, `ArchonNetworkSecurityProcessStateTests.zeroCloudIsolation` |
| `ArchonOSVersion` | struct | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonOSVersion.<(_:_:)` | func.op | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonOSVersion.init(_:)` | init | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonOSVersion.init(major:minor:patch:)` | init | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonOSVersion.major` | property | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonOSVersion.minor` | property | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonOSVersion.patch` | property | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonOSVersion.stringValue` | property | `ArchonCoreValueContractTests.osVersionValue`, `ArchonCoreCoverageTests.osVersionSemantics`, `ArchonCoreTests.comparesOSVersions` |
| `ArchonPermission` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPermission.camera` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPermission.clipboard` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPermission.externalURL` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPermission.location` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPermission.microphone` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPermission.network` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPermission.storage` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonCoreValueContractTests.capabilityErrorEquality` |
| `ArchonPlatform` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.predictedLimitTiers` |
| `ArchonPlatform.iOS` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.predictedLimitTiers` |
| `ArchonPlatform.iPadOS` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.predictedLimitTiers` |
| `ArchonPlatform.macOS` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.predictedLimitTiers` |
| `ArchonPlatform.visionOS` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.predictedLimitTiers` |
| `ArchonRedactor` | enum | `ArchonCoreAuditContractTests.redactorCharacterization`, `ArchonCoreAuditContractTests.redactorLargeInput`, `ArchonCoreCoverageTests.redactorVariants`, `ArchonCoreCoverageTests.redactorSpellingVariants`, `ArchonCoreCoverageTests.redactorPassthrough` |
| `ArchonRedactor.redact(_:)` | type.method | `ArchonCoreAuditContractTests.redactorCharacterization`, `ArchonCoreAuditContractTests.redactorLargeInput`, `ArchonCoreCoverageTests.redactorVariants`, `ArchonCoreCoverageTests.redactorSpellingVariants`, `ArchonCoreCoverageTests.redactorPassthrough` |
| `ArchonStructuredOutputProvider` | protocol | `ArchonCoreIntegrationTests.structuredOutputContract`, `ArchonCoreIntegrationTests.structuredOutputCancellation`, `ArchonCoreCoverageTests.structuredOutputFakes` |
| `ArchonStructuredOutputProvider.generateStructuredOutput(prompt:responseSchema:)` | method | `ArchonCoreIntegrationTests.structuredOutputContract`, `ArchonCoreIntegrationTests.structuredOutputCancellation`, `ArchonCoreCoverageTests.structuredOutputFakes` |
| `ArchonThermalState` | enum | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonThermalState.critical` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonThermalState.fair` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonThermalState.nominal` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonThermalState.serious` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `ArchonThermalState.unknown` | enum.case | `ArchonCoreValueContractTests.enumRawValues`, `ArchonCoreValueContractTests.enumCodable`, `ArchonDeviceBudgetContractTests.currentHostContract` |
| `Error.isCancellation` | property | `ArchonCoreValueContractTests.cancellationClassification`, `ArchonCoreTests.errorIsCancellationDetection`, `ArchonNetworkSecurityProcessStateTests.scopedCancellation`, `ArchonCoreIntegrationTests.structuredOutputCancellation` |
| `NoOpArchonAuditSink` | class | `ArchonCoreAuditContractTests.auditSinkContract`, `ArchonCoreCoverageTests.noOps` |
| `NoOpArchonAuditSink.init()` | init | `ArchonCoreAuditContractTests.auditSinkContract`, `ArchonCoreCoverageTests.noOps` |
| `NoOpArchonAuditSink.record(_:)` | method | `ArchonCoreAuditContractTests.auditSinkContract`, `ArchonCoreCoverageTests.noOps` |
| `NoOpArchonLogger` | struct | `ArchonCoreAuditContractTests.loggerContract`, `ArchonCoreCoverageTests.noOps` |
| `NoOpArchonLogger.init()` | init | `ArchonCoreAuditContractTests.loggerContract`, `ArchonCoreCoverageTests.noOps` |
| `NoOpArchonLogger.log(_:message:)` | method | `ArchonCoreAuditContractTests.loggerContract`, `ArchonCoreCoverageTests.noOps` |

**Coverage: 180 / 180 inventoried symbols** have behavioral tests. See limitations for symbols whose full behavior is platform-bound.

## Edge cases proven

- **Redaction:** case-insensitive substring matching (`PASSWORD`, `set-cookie`, `x-session-secret-hint`, and fail-safe over-redaction of `tokenizer`); a secret-shaped value under a benign key (`note: "Bearer sk-live-123"`) passes through by design; key set preserved; 10 000-entry input keeps cardinality with exactly 5 000 redactions; redaction applies on `init` *and* on `Decodable` decode.
- **Capability registry:** duplicate IDs in `init(statuses:)` (last wins); empty registry; exact identifier matching (`" cap"`, `"cap "`, `"CAP"` → `notRegistered`); blank IDs (`""`, `"   "`, `"\n\t "`) → `ArchonCoreError.invalidIdentifier`; unavailability reported before missing permissions; every non-`available` state fails closed even with all permissions granted; `registerAvailable` replaces earlier state; 200 concurrent registrations, then 100 concurrent removals interleaved with 100 `require` calls, leave exactly the 100 odd IDs in sorted order.
- **OS version:** Codable/Hashable, numeric (not lexical) ordering (`27.2.0 < 27.10.0`), `stringValue` zero-fill, conversion from `OperatingSystemVersion`.
- **Memory budget:** iOS/iPadOS/visionOS/macOS tiers at and around thresholds (`predictedLimitTiers`); limit non-decreasing for every platform from 0 to 64 GiB in 64 MiB steps; macOS continuous at exactly 2 GiB (2 GiB → 1 GiB, 2 GiB + 1 B ≥ 1 GiB, 3 GiB → 1.5 GiB); reserve floors; `physicalMemoryBytes == 0`; zero available memory fallback; saturation when loaded models exceed the budget; `recommended ≤ predicted`; GB conversions.
- **Network policy:** IPv4 boundaries `0.0.0.0`, `100.63.255.255`/`100.64.0.0`/`100.127.255.255`/`100.128.0.0`, `126.255.255.255`/`127.0.0.1`, `169.253.0.1`/`169.254.0.1`, `192.0.2.1`, `192.169.0.1`, `198.17.0.1`/`198.18.0.1`/`198.19.255.255`/`198.20.0.1`, `203.0.113.5`, `223.255.255.255`/`224.0.0.0`, `255.255.255.255`, and all of them accepted by `localDevelopment`; IPv6 ULA (`fc00::1`, `fd12:3456::1`), link-local (`fe80::1`, `febf::1`), IPv4-mapped private/loopback rejected, global and mapped-public allowed; userinfo tricks (`example.com@127.0.0.1`), `LOCALHOST`, `localhost.`, `Printer.LOCAL`, `a.b.localhost` rejected while `localhost.example.com`, `10.example.com`, `1e100.net` are allowed; `https://./`, `file://`, relative URLs → `invalidURL`; `allowsHTTP` and `allowsLocalNetwork` toggled independently; 10 inet_aton shorthand hosts; resolved addresses with brackets, mapped loopback, octal, out-of-range, truncated, empty-string, empty-list and zone-scoped `fe80::1%en0`.
- **ZeroCloud:** default off; task scope restores after return, throw and cancellation; scope inherits into `async let`, task-group children and `Task {}` but not `Task.detached`; scoped enforcement cannot be disabled by the process switch; process switch alone enforces; 500 concurrent toggles/reads followed by deterministic last-write checks; loopback HTTP allowed while remote is rejected with `zeroCloudViolation(provider:)`; sibling tasks do not observe another task's scope.
- **Cancellation:** `CancellationError`, `ArchonCoreError.cancelled`, and non-cancellation errors classified correctly; cancelled structured-output calls and cancelled ZeroCloud scopes throw `CancellationError`.
- **Integration:** device budget → capability gating → network policy (`https://127.1/` rejected) → redacted audit trail in one flow (`endToEndPipeline`).

## Bugs fixed

### 1. Decoded audit events bypassed redaction
- **Repro:** `ArchonCoreAuditContractTests.auditEventDecodeRedacts` — decode JSON containing `"Authorization": "Bearer abc"` and `"refresh_token": "r1"`.
- **Expected:** metadata values are `<redacted>` (the type guarantees redaction on construction).
- **Actual (base commit):** synthesized `init(from:)` assigned the raw dictionary; test failed at lines 311–312 with the secrets present.
- **Fix:** explicit `ArchonAuditEvent.init(from:)` in `Sources/ArchonCore/ArchonCore.swift` that routes through the designated initializer (and therefore `ArchonRedactor.redact`). Encoded format is unchanged.

### 2. Non-canonical numeric IPv4 hosts bypassed the private-network check
- **Repro:** `ArchonNetworkPolicyContractTests.numericShorthandRejected` (10 parameterized hosts) plus `resolverInterpretsShorthand`, which proves Darwin `getaddrinfo` maps these hosts to `127.0.0.1`/`10.0.0.1`.
- **Expected:** `ArchonNetworkPolicy.publicInternet.validate` throws `.privateNetworkAddress`.
- **Actual (base commit):** 7 of 10 were accepted: `127.1`, `127.0.1`, `0x7f000001`, `0x7f.0.0.1`, `0x7F.1`, `0177.0.0.1`, `0x0a000001` (`010.0.0.1`, `2130706433`, `192.168.1.01` were already rejected).
- **Fix:** `isNonCanonicalIPv4` in `Sources/ArchonCore/ArchonNetworkPolicy.swift` uses `inet_aton` to detect any host the resolver would treat as an IPv4 literal and fails closed unless it is canonical dotted-quad (4 decimal labels, 0–255, no leading zeros).

### 3. macOS model-memory envelope shrank as RAM grew past 2 GiB
- **Repro:** `ArchonDeviceBudgetContractTests.macOSEnvelopeIsMonotonic`.
- **Expected:** the predicted process limit is non-decreasing in physical memory.
- **Actual (base commit):** `min(75 %, physical − 2 GiB)` above 2 GiB vs `50 %` at/below it, so 2 GiB → 1 GiB but 2 GiB + 1 byte → 1 byte and 3 GiB → 1 GiB (failures at lines 478, 479, 484).
- **Fix:** host-room limit is now `max(physical − 2 GiB, 50 %)`, making the envelope continuous and monotonic; values for hosts ≥ 4 GiB are unchanged.

## Commands and evidence

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer
swift build --target ArchonCore         # Build complete!
swift build --target ArchonCoreTests    # Build complete! (4.67 secs)
xcrun xctest .build/out/Products/Debug/ArchonCoreTests.xctest
```

- Base commit, before changes: `✔ Test run with 34 tests in 2 suites passed`.
- New tests against unfixed sources: the three bug-repro tests above failed with 14 recorded issues (2 redaction, 3 envelope, 7 shorthand, plus 2 since-corrected test expectations for Darwin zone-scoped IPv6 handling).
- Final: `✔ Test run with 88 tests in 9 suites passed after 0.068 seconds.` (exit 0); re-run after writing this report: `passed after 0.070 seconds.` (exit 0).
- Both builds emit a pre-existing SwiftPM warning about an unhandled resource file; fixing it requires `Package.swift`, which is out of scope.

## Limitations

- **Host OS older than the deployment target.** The VM runs macOS 26.6.2 while the package targets macOS/iOS/visionOS 27. `ArchonCoreTests.xctest` loads and runs because ArchonCore links no macOS-27-only framework; full `swift test` was not used as evidence.
- **Platform-bound device APIs.** `ArchonDeviceCapabilities.current` is tested only on macOS (`currentHostContract`: platform `.macOS`, positive memory/processor counts, non-empty architecture and display name, budget invariants). iOS/iPadOS/visionOS `os_proc_available_memory` headroom, the `observedHeadroom` confidence path from a live device, real thermal states and iOS marketing names cannot be produced here; their budget math is covered through the public `init` with injected platform/memory values.
- **Cross-product checks.** Dependents of ArchonCore could not be executed on this host: `ArchonSearchTests` builds but `xctest` fails to load it (`Symbol not found ... FoundationModels`, built for macOS 27.0). The one dependent test touching numeric hosts (`ArchonSearchTests` rejecting `http://2130706433/`) expects rejection, which the fix preserves. No bugs were found in other products.
- **IPv6 site-local.** Deprecated `fec0::/10` is not classified as private (`ipv6Literals` pins this current behavior); it was left unchanged because RFC 3879 deprecated it and changing classification is a policy decision.
- **Real network.** Policy validation is exercised with literal URLs and Darwin's resolver on numeric hosts only; DNS rebinding and live name resolution are the caller's responsibility (`validateResolvedAddresses`).
