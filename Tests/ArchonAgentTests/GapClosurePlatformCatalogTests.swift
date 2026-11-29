import Foundation
import Testing
import ArchonCore
import ArchonModels

@testable import ArchonAgent

private let gcGiB: UInt64 = 1024 * 1024 * 1024

/// External boundary mock: the Apple Private Cloud Compute service behind the provider.
private final class GCPCCRuntime: PrivateCloudComputeRuntime, @unchecked Sendable {
    struct Call: Equatable { let system: String?; let prompt: String; let options: GenerationOptions }
    let isAvailable: Bool
    private let lock = NSLock()
    private var recorded: [Call] = []
    private let failure: PrivateCloudComputeError?

    init(isAvailable: Bool = true, failure: PrivateCloudComputeError? = nil) {
        self.isAvailable = isAvailable
        self.failure = failure
    }

    var calls: [Call] { lock.withLock { recorded } }

    func respond(systemInstructions: String?, prompt: String, options: GenerationOptions) async throws -> PrivateCloudComputeRuntimeResponse {
        lock.withLock { recorded.append(Call(system: systemInstructions, prompt: prompt, options: options)) }
        if let failure { throw failure }
        return PrivateCloudComputeRuntimeResponse(text: "pcc answer", usage: TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5))
    }

    func stream(systemInstructions: String?, prompt: String, options: GenerationOptions) -> AsyncThrowingStream<String, Error> {
        lock.withLock { recorded.append(Call(system: systemInstructions, prompt: prompt, options: options)) }
        return AsyncThrowingStream { continuation in
            continuation.yield("pcc ")
            if let failure = self.failure {
                continuation.finish(throwing: failure)
            } else {
                continuation.yield("stream")
                continuation.finish()
            }
        }
    }
}

/// External boundary mocks: speech hardware behind the realtime protocols.
private actor GCRecognizer: StreamingSpeechRecognizer {
    nonisolated let id = "gc-recognizer"
    nonisolated let supportsOnDevice = true
    private var continuation: AsyncThrowingStream<PartialTranscript, Error>.Continuation?
    private var sampleCount = 0

    func begin() async throws -> AsyncThrowingStream<PartialTranscript, Error> {
        guard continuation == nil else { throw RealtimeError.sessionAlreadyStarted }
        let (stream, continuation) = AsyncThrowingStream<PartialTranscript, Error>.makeStream()
        self.continuation = continuation
        return stream
    }

    func append(samples: [Float], sampleRate: Int) async throws {
        guard let continuation else { throw RealtimeError.sessionNotStarted }
        sampleCount += samples.count
        continuation.yield(PartialTranscript(text: "\(sampleCount) samples @\(sampleRate)", isFinal: false))
    }

    func end() async throws -> PartialTranscript? {
        guard let continuation else { return nil }
        continuation.finish()
        self.continuation = nil
        return PartialTranscript(text: "\(sampleCount) samples", isFinal: true)
    }
}

private actor GCSynthesizer: SpeechSynthesizer {
    nonisolated let id = "gc-synth"
    private var current: String?
    private(set) var spoken: [String] = []
    func speak(text: String) async throws {
        guard !text.isEmpty else { throw RealtimeError.inputRejected(reason: "empty") }
        current = text
        spoken.append(text)
    }
    func stop() async { current = nil }
    var isSpeaking: Bool { current != nil }
}

private struct GCReadOnlyTool: Tool {
    let definition = ToolDefinition(name: "gcReadOnly", description: "reads", parametersJSONSchema: [:])
    var authorizationRequirement: ToolAuthorizationRequirement { .readOnly }
    func call(argumentsJSON: String) async throws -> String { "read" }
}

private struct GCDefaultTool: Tool {
    let definition = ToolDefinition(name: "gcDefault", description: "writes", parametersJSONSchema: [:])
    func call(argumentsJSON: String) async throws -> String { "wrote" }
}

@Suite("Gap closure: Apple platform services, authorization, catalogs, routing, PCC and realtime speech", .serialized)
struct GapClosurePlatformCatalogTests {

    // MARK: Apple platform services

    @Test("UnavailableApplePlatformService fails closed with the exact service and capability for every operation")
    func unavailableServiceFailsClosed() async {
        let service = UnavailableApplePlatformService()
        let now = Date(timeIntervalSince1970: 0)
        let later = Date(timeIntervalSince1970: 3600)

        func expectUnavailable(_ serviceName: String, _ capability: String, _ operation: () async throws -> String, sourceLocation: SourceLocation = #_sourceLocation) async {
            await #expect(throws: ApplePlatformServiceError.unavailable(service: serviceName, capability: capability), sourceLocation: sourceLocation) {
                _ = try await operation()
            }
        }

        await expectUnavailable("Calendar", "access") { try await service.listEvents(startDate: now, endDate: later) }
        await expectUnavailable("Calendar", "event creation") { try await service.createEvent(title: "t", startDate: now, endDate: later, location: nil, notes: nil) }
        await expectUnavailable("Calendar", "free/busy lookup") { try await service.findFreeSlots(startDate: now, endDate: later, slotDurationMinutes: 30) }
        await expectUnavailable("Reminders", "access") { try await service.listReminders(completed: false) }
        await expectUnavailable("Reminders", "creation") { try await service.createReminder(title: "t", dueDate: nil, priority: 0, notes: nil) }
        await expectUnavailable("Reminders", "completion") { try await service.completeReminder(title: "t") }
        await expectUnavailable("Notes", "search") { try await service.searchNotes(query: "q") }
        await expectUnavailable("Notes", "creation") { try await service.createNote(title: "t", body: "b") }
        await expectUnavailable("Notes", "reading") { try await service.readNote(title: "t") }
        await expectUnavailable("Contacts", "search") { try await service.searchContacts(query: "q") }
        await expectUnavailable("Contacts", "lookup") { try await service.getContactDetails(name: "n") }
        await expectUnavailable("Mail", "drafting") { try await service.draftEmail(recipient: "r", subject: "s", body: "b") }
        await expectUnavailable("Mail", "search") { try await service.searchMail(query: "q") }
        await expectUnavailable("Files", "reading") { try await service.readFile(path: "p") }
        await expectUnavailable("Files", "writing") { try await service.writeFile(path: "p", content: "c") }
        await expectUnavailable("Files", "listing") { try await service.listDirectory(path: "p") }
        await expectUnavailable("Files", "metadata") { try await service.fileMetadata(path: "p") }
        await expectUnavailable("Maps", "place search") { try await service.searchPlaces(query: "q", near: nil) }
        await expectUnavailable("Maps", "routing") { try await service.calculateDistance(from: "a", to: "b") }
        await expectUnavailable("System control", "battery status") { try await service.getBatteryStatus() }
        await expectUnavailable("System control", "clipboard access") { try await service.getClipboard() }
        await expectUnavailable("System control", "clipboard writes") { try await service.setClipboard(text: "x") }
        await expectUnavailable("System control", "timer scheduling") { try await service.setTimer(durationSeconds: 1, label: nil) }

        #expect(ApplePlatformServiceError.unavailable(service: "Maps", capability: "routing").errorDescription
                == "Maps routing is unavailable until the host app provides an integration.")
    }

    @Test("Native calendar and maps services validate requests before touching system frameworks")
    func nativeServicesValidateBeforeAccess() async {
        let calendar = NativeCalendarService()
        let start = Date(timeIntervalSince1970: 1000)
        // Reversed and empty ranges are rejected before any permission prompt.
        for end in [start, start.addingTimeInterval(-1)] {
            await #expect(throws: ApplePlatformServiceError.invalidRequest(service: "Calendar", reason: "startDate must be before endDate.")) {
                _ = try await calendar.listEvents(startDate: start, endDate: end)
            }
        }
        let slotError = ApplePlatformServiceError.invalidRequest(service: "Calendar", reason: "the date range must be ordered and slotDurationMinutes must be positive.")
        await #expect(throws: slotError) { _ = try await calendar.findFreeSlots(startDate: start, endDate: start, slotDurationMinutes: 30) }
        await #expect(throws: slotError) { _ = try await calendar.findFreeSlots(startDate: start, endDate: start.addingTimeInterval(60), slotDurationMinutes: 0) }
        await #expect(throws: slotError) { _ = try await calendar.findFreeSlots(startDate: start, endDate: start.addingTimeInterval(60), slotDurationMinutes: -5) }

        let maps = NativeMapsService()
        let mapsError = ApplePlatformServiceError.invalidRequest(service: "Maps", reason: "both locations must not be empty.")
        await #expect(throws: mapsError) { _ = try await maps.calculateDistance(from: "  ", to: "Paris") }
        await #expect(throws: mapsError) { _ = try await maps.calculateDistance(from: "Paris", to: "\n") }
    }

    #if os(macOS)
    @Test("NativeSystemControlService writes and reads back the system clipboard")
    func nativeClipboardRoundTrip() async throws {
        let service = NativeSystemControlService()
        let previous = try await service.getClipboard()
        let marker = "gap-closure-\(UUID().uuidString)"
        #expect(try await service.setClipboard(text: marker) == "Copied \(marker.count) characters to the clipboard.")
        #expect(try await service.getClipboard() == marker)
        #expect(try await service.setClipboard(text: "") == "Copied 0 characters to the clipboard.")
        _ = try await service.setClipboard(text: previous == "Clipboard is empty." ? "" : previous)
    }
    #endif

    // MARK: Tool authorization

    @Test("Every built-in side-effecting tool requires explicit approval and is denied until allowlisted by name")
    func builtinToolsRequireExplicitApproval() {
        var checked: [String] = []
        func verify<T: Tool>(_ tool: T, _ requirement: ToolAuthorizationRequirement) {
            let name = tool.definition.name
            checked.append(name)
            #expect(requirement == .explicitApproval, "\(name)")
            #expect(ToolAuthorizationPolicy().allows(tool) == false, "\(name) must be denied by the default policy")
            #expect(ToolAuthorizationPolicy(allowedToolNames: ["other"]).allows(tool) == false, "\(name)")
            #expect(ToolAuthorizationPolicy(allowedToolNames: [name]).allows(tool), "\(name) must be allowed once allowlisted")
            #expect(ToolAuthorizationPolicy.allowAll.allows(tool), "\(name)")
        }
        let fileSystem = FileSystemTool(); verify(fileSystem, fileSystem.authorizationRequirement)
        let memoryStore = MemoryStoreTool(); verify(memoryStore, memoryStore.authorizationRequirement)
        let coreMemory = CoreMemoryTool(); verify(coreMemory, coreMemory.authorizationRequirement)
        let sandbox = SandboxPatchTool(); verify(sandbox, sandbox.authorizationRequirement)
        let webSearch = WebSearchTool(); verify(webSearch, webSearch.authorizationRequirement)
        let webContents = WebContentsTool(); verify(webContents, webContents.authorizationRequirement)
        let research = DeepResearchAgentTool(); verify(research, research.authorizationRequirement)
        let calendar = CalendarTool(); verify(calendar, calendar.authorizationRequirement)
        let reminders = RemindersTool(); verify(reminders, reminders.authorizationRequirement)
        let notes = NotesTool(); verify(notes, notes.authorizationRequirement)
        let contacts = ContactsTool(); verify(contacts, contacts.authorizationRequirement)
        let mail = MailTool(); verify(mail, mail.authorizationRequirement)
        let files = FilesTool(); verify(files, files.authorizationRequirement)
        let maps = MapsTool(); verify(maps, maps.authorizationRequirement)
        let system = SystemControlTool(); verify(system, system.authorizationRequirement)
        let timer = TimerTool(); verify(timer, timer.authorizationRequirement)
        #expect(Set(checked).count == 16, "each built-in tool has a distinct name")

        // Custom tools default to explicit approval; only a tool that opts in is read-only.
        #expect(GCDefaultTool().authorizationRequirement == .explicitApproval)
        #expect(ToolAuthorizationPolicy().allows(GCDefaultTool()) == false)
        #expect(ToolAuthorizationPolicy().allows(GCReadOnlyTool()))
        // The name-only query never grants read-only tools implicitly.
        #expect(ToolAuthorizationPolicy().allows(named: "gcReadOnly") == false)
    }

    // MARK: Gemma catalog and hardware profile

    @Test("GemmaVariant derives defaults and sources, and the curated catalog is internally consistent")
    func gemmaVariantAndCatalog() throws {
        let custom = GemmaVariant(name: "Custom", huggingFaceID: "org/model-4bit", parameterCount: "1B", estimatedMemoryMB: 900, minSystemRAMGB: 3)
        #expect(custom.name == "Custom")
        #expect(custom.coreAIModelIdentifier == "org.model-4bit.coreai")
        #expect(custom.revision == "main")
        #expect(custom.parameterCount == "1B")
        #expect(custom.quantization == "4-bit")
        #expect(custom.minSystemRAMGB == 3)
        #expect(custom.maxContextTokens == 8192)
        #expect(custom.extraEOSTokens == ["<end_of_turn>"])
        #expect(custom.asModelSource == .huggingFace(id: "org/model-4bit", revision: "main"))
        #expect(custom.asCoreAISource == .modelIdentifier("org.model-4bit.coreai"))

        let pinned = GemmaVariant(name: "Pinned", huggingFaceID: "org/m", coreAIModelIdentifier: "explicit.id", revision: "abc123", parameterCount: "2B", quantization: "8-bit", estimatedMemoryMB: 10, minSystemRAMGB: 1, maxContextTokens: 4096, extraEOSTokens: [])
        #expect(pinned.coreAIModelIdentifier == "explicit.id")
        #expect(pinned.asModelSource == .huggingFace(id: "org/m", revision: "abc123"))
        #expect(pinned.quantization == "8-bit" && pinned.extraEOSTokens.isEmpty)
        #expect(try JSONDecoder().decode(GemmaVariant.self, from: JSONEncoder().encode(pinned)) == pinned)
        #expect(pinned != custom)

        let all = GemmaModelCatalog.allVariants
        #expect(all == [GemmaModelCatalog.gemma4_e2b_4bit, GemmaModelCatalog.gemma4_e4b_4bit, GemmaModelCatalog.gemma4_4b_4bit, GemmaModelCatalog.gemma4_9b_4bit, GemmaModelCatalog.gemma4_26b_a4b_4bit])
        #expect(GemmaModelCatalog.defaultVariant == GemmaModelCatalog.gemma4_e2b_4bit)
        #expect(Set(all.map(\.huggingFaceID)).count == all.count)
        #expect(Set(all.map(\.coreAIModelIdentifier)).count == all.count)
        // The catalog is ordered from smallest to largest footprint, and the default is the smallest.
        #expect(all.map(\.estimatedMemoryMB) == all.map(\.estimatedMemoryMB).sorted())
        #expect(GemmaModelCatalog.defaultVariant.estimatedMemoryMB == all.map(\.estimatedMemoryMB).min())
        #expect(GemmaModelCatalog.gemma4_e4b_4bit.parameterCount == "E4B")
        #expect(GemmaModelCatalog.gemma4_e4b_4bit.estimatedMemoryMB == 2600)
        #expect(GemmaModelCatalog.gemma4_26b_a4b_4bit.maxContextTokens == 16384)
        #expect(GemmaModelCatalog.gemma4_26b_a4b_4bit.minSystemRAMGB == 8.0)

        #expect(OnDeviceOptimizationPreference(rawValue: "speedFirst") == .speedFirst)
        #expect(OnDeviceOptimizationPreference(rawValue: "fastest") == nil)
        #expect(try JSONDecoder().decode([OnDeviceOptimizationPreference].self, from: Data(#"["adaptive","balanced","intelligenceFirst"]"#.utf8)) == [.adaptive, .balanced, .intelligenceFirst])
    }

    @Test("GemmaModelCatalog.resolve picks a variant per memory-budget bracket and preference")
    func gemmaResolveByBudget() throws {
        func profile(limitGiB: Double, physicalGiB: UInt64) -> DeviceHardwareProfile {
            DeviceHardwareProfile(platform: .macOS, physicalMemoryBytes: physicalGiB * gcGiB, appProcessMemoryLimitBytes: UInt64(limitGiB * Double(gcGiB)), modelMemoryBudgetFraction: 0.9, processorCount: 8, isAppleFoundationModelSupported: false)
        }
        func resolved(_ profile: DeviceHardwareProfile) -> [GemmaVariant] {
            [.speedFirst, .adaptive, .balanced, .intelligenceFirst].map { GemmaModelCatalog.resolve(for: profile, preference: $0) }
        }
        let e2b = GemmaModelCatalog.gemma4_e2b_4bit, e4b = GemmaModelCatalog.gemma4_e4b_4bit
        let b4 = GemmaModelCatalog.gemma4_4b_4bit, b9 = GemmaModelCatalog.gemma4_9b_4bit

        let tiny = DeviceHardwareProfile.iPhone12Base
        try #require(tiny.safeModelMemoryBudgetMB < 1400)
        #expect(resolved(tiny) == [e2b, e2b, e2b, e2b])

        let candidates = stride(from: 2.0, through: 64.0, by: 0.25).map { profile(limitGiB: $0, physicalGiB: 8) }
        let nearTwoGB = try #require(candidates.first { (1400..<2000).contains($0.safeModelMemoryBudgetMB) })
        #expect(resolved(nearTwoGB) == [e2b, e2b, e2b, e4b])
        let moderate = try #require(candidates.first { (2000..<4000).contains($0.safeModelMemoryBudgetMB) })
        #expect(resolved(moderate) == [e2b, e4b, e4b, b4])
        let generous = try #require(candidates.first { $0.safeModelMemoryBudgetMB >= 4000 })
        #expect(resolved(generous) == [e2b, b9, b4, b9])
        // The default preference is adaptive.
        #expect(GemmaModelCatalog.resolve(for: generous) == b9)
    }

    @Test("DeviceHardwareProfile stores inputs, derives limits and tiers, and reports a plausible current device")
    func hardwareProfile() {
        let explicit = DeviceHardwareProfile(platform: .iPadOS, physicalMemoryBytes: 6 * gcGiB, appProcessMemoryLimitBytes: 3 * gcGiB, availableProcessMemoryBytes: 2 * gcGiB, processorCount: 8, isAppleFoundationModelSupported: true, isCoreAISupported: true)
        #expect(explicit.physicalMemoryBytes == 6 * gcGiB)
        #expect(explicit.appProcessMemoryLimitBytes == 3 * gcGiB)
        #expect(explicit.availableProcessMemoryBytes == 2 * gcGiB)
        #expect(explicit.processorCount == 8)
        #expect(explicit.isCoreAISupported)
        let tier: HardwareMemoryTier = explicit.memoryTier
        #expect(tier == .balanced)

        // Derived limits: macOS gets 75% of RAM, mobile gets a tiered cap; available defaults to the limit.
        let mac = DeviceHardwareProfile(platform: .macOS, physicalMemoryBytes: 16 * gcGiB, processorCount: 10, isAppleFoundationModelSupported: false)
        #expect(mac.appProcessMemoryLimitBytes == 12 * gcGiB)
        #expect(mac.availableProcessMemoryBytes == 12 * gcGiB)
        #expect(mac.isCoreAISupported == false)
        #expect(mac.memoryTier == .performance)
        let phones: [(UInt64, Double, HardwareMemoryTier)] = [(4, 1.5, .ultraLight), (6, 2.25, .balanced), (8, 3.0, .performance)]
        for (ram, limit, expectedTier) in phones {
            let phone = DeviceHardwareProfile(platform: .iOS, physicalMemoryBytes: ram * gcGiB, processorCount: 6, isAppleFoundationModelSupported: false)
            #expect(phone.appProcessMemoryLimitBytes == UInt64(limit * Double(gcGiB)))
            #expect(phone.memoryTier == expectedTier)
        }
        #expect(HardwareMemoryTier(rawValue: "ultraLight") == .ultraLight)
        #expect(HardwareMemoryTier(rawValue: "huge") == nil)

        let current = DeviceHardwareProfile.current
        #expect(current.physicalMemoryBytes == ProcessInfo.processInfo.physicalMemory)
        #expect(current.processorCount == ProcessInfo.processInfo.activeProcessorCount)
        #expect(current.isCoreAISupported == ArchonDeviceCapabilities.current.supportsCoreAI)
        #expect(current.availableProcessMemoryBytes > 0)
        #if os(macOS)
        #expect(current.platform == .macOS)
        #expect(current.appProcessMemoryLimitBytes == UInt64(Double(current.physicalMemoryBytes) * 0.75))
        #endif
        let budget = DeviceHardwareProfile.currentEffectiveModelMemoryBudgetBytes
        #expect(budget >= current.safeModelMemoryBudgetBytes)
        #expect(budget == max(ArchonDeviceCapabilities.current.recommendedModelMemoryBytes, current.safeModelMemoryBudgetBytes))
    }

    // MARK: Adaptive catalog

    @Test("AdaptiveModelCandidate stores and normalises its metadata")
    func adaptiveCandidateMetadata() {
        let source: AdaptiveModelSource = .mlx(source: .huggingFace(id: "org/m", revision: "main"), extraEOSTokens: ["<eos>"])
        let candidate = AdaptiveModelCandidate(
            id: "c1", name: "Candidate", family: "Fam", source: source, capabilities: .mlxLocal,
            estimatedMemoryBytes: 2 * gcGiB, modelSizeBytes: 1_000, parameterCount: -5, maxContextTokens: 0, minimumSystemRAMGB: 4,
            estimatedQualityScore: 1.7, estimatedTokensPerSecond: -3, estimatedPromptTokensPerSecond: 120,
            estimatedEnergyEfficiencyScore: -0.2, estimatedThermalScore: .nan,
            supportedPlatforms: [.macOS], licenseIdentifier: "apache-2.0"
        )
        #expect(candidate.source == source)
        #expect(candidate.source != .coreAI(source: .modelIdentifier("org/m"), computeUnit: .neuralEngineFirst))
        #expect(candidate.capabilities == .mlxLocal)
        #expect(candidate.estimatedMemoryBytes == 2 * gcGiB)
        #expect(candidate.modelSizeBytes == 1_000)
        #expect(candidate.parameterCount == 0, "negative parameter counts clamp to zero")
        #expect(candidate.maxContextTokens == 1, "context length is at least one token")
        #expect(candidate.minimumSystemRAMGB == 4)
        #expect(candidate.estimatedQualityScore == 1.0, "scores clamp into 0...1")
        #expect(candidate.estimatedTokensPerSecond == 0, "rates clamp to non-negative")
        #expect(candidate.estimatedPromptTokensPerSecond == 120)
        #expect(candidate.estimatedEnergyEfficiencyScore == 0)
        #expect(candidate.estimatedThermalScore == nil, "non-finite scores are dropped")
        #expect(candidate.supportedPlatforms == [.macOS])
        #expect(candidate.licenseIdentifier == "apache-2.0")

        let defaults = AdaptiveModelCandidate(id: "c2", name: "Defaults", source: source)
        #expect(defaults.estimatedMemoryBytes == nil && defaults.modelSizeBytes == nil && defaults.minimumSystemRAMGB == nil)
        #expect(defaults.maxContextTokens == 8_192)
        #expect(defaults.supportedPlatforms == Set(ApplePlatformKind.allCases))
        #expect(defaults.licenseIdentifier == nil)
        #expect(defaults.estimatedPromptTokensPerSecond == nil)
    }

    @Test("AdaptiveModelCandidate(descriptor:variant:) maps resolvable local runtimes and rejects the rest")
    func adaptiveCandidateFromDescriptor() throws {
        func variant(format: ArchonModelFormat, runtime: ArchonModelRuntime, source: ArchonModelSource = .huggingFace) -> ModelVariant {
            ModelVariant(id: "v-\(runtime.rawValue)-\(format.rawValue)", name: "Variant", modelID: "org/model", source: source, format: format, runtime: runtime,
                         supportedPlatforms: [.macOS], parameterCount: 1_000, contextLength: 4_096, sizeBytes: 500, estimatedMemoryBytes: 2 * 1024 * 1024 * 1024,
                         estimatedQualityScore: 0.6, estimatedTokensPerSecond: 20)
        }
        let descriptor = ModelDescriptor(id: "d", name: "Desc", publisher: "Org", family: "Fam", source: .huggingFace, revision: "rev9", variants: [])

        let mlx = try #require(AdaptiveModelCandidate(descriptor: descriptor, variant: variant(format: .mlx, runtime: .mlx), extraEOSTokens: ["<stop>"]))
        #expect(mlx.source == .mlx(source: .huggingFace(id: "org/model", revision: "rev9"), extraEOSTokens: ["<stop>"]))
        #expect(mlx.id == "v-mlx-mlx")
        #expect(mlx.family == "Fam")
        #expect(mlx.maxContextTokens == 4_096)
        #expect(mlx.capabilities.maxContextTokens == 4_096)
        #expect(mlx.capabilities.isOnDevice)
        #expect(mlx.modelSizeBytes == 500)
        #expect(mlx.parameterCount == 1_000)
        #expect(mlx.estimatedQualityScore == 0.6)
        #expect(mlx.estimatedTokensPerSecond == 20)
        #expect(mlx.supportedPlatforms == [.macOS])
        #expect(mlx.estimatedMemoryBytes == ModelCompatibilityAnalyzer.estimatedPeakMemoryBytes(for: variant(format: .mlx, runtime: .mlx)))

        let coreAI = try #require(AdaptiveModelCandidate(descriptor: descriptor, variant: variant(format: .aimodel, runtime: .coreAI, source: .appleCoreAI)))
        #expect(coreAI.source == .coreAI(source: .modelIdentifier("org/model"), computeUnit: .neuralEngineFirst))

        // Mismatched format/runtime pairs and non-local runtimes are not adaptive candidates.
        #expect(AdaptiveModelCandidate(descriptor: descriptor, variant: variant(format: .aimodel, runtime: .mlx)) == nil)
        #expect(AdaptiveModelCandidate(descriptor: descriptor, variant: variant(format: .mlx, runtime: .coreAI)) == nil)
        #expect(AdaptiveModelCandidate(descriptor: descriptor, variant: variant(format: .mlx, runtime: .foundationModels)) == nil)
        #expect(AdaptiveModelCandidate(descriptor: descriptor, variant: variant(format: .mlx, runtime: .remote)) == nil)
        // A local import without a source directory cannot be resolved.
        #expect(AdaptiveModelCandidate(descriptor: descriptor, variant: variant(format: .mlx, runtime: .mlx, source: .localImport)) == nil)
    }

    @Test("AdaptiveModelCatalog.builtIn exposes an MLX and a Core AI candidate per Gemma variant; appending de-duplicates by id")
    func adaptiveBuiltInAndAppending() {
        let builtIn = AdaptiveModelCatalog.builtIn
        #expect(builtIn.candidates.count == GemmaModelCatalog.allVariants.count * 2)
        for variant in GemmaModelCatalog.allVariants {
            let mlx = builtIn.candidates.first { $0.id == "\(variant.huggingFaceID)#mlx" }
            let coreAI = builtIn.candidates.first { $0.id == "\(variant.coreAIModelIdentifier)#coreAI" }
            #expect(mlx?.source == .mlx(source: variant.asModelSource, extraEOSTokens: Set(variant.extraEOSTokens)))
            #expect(coreAI?.source == .coreAI(source: variant.asCoreAISource, computeUnit: .neuralEngineFirst))
            #expect(mlx?.estimatedMemoryBytes == UInt64(variant.estimatedMemoryMB) * 1024 * 1024)
            #expect(mlx?.minimumSystemRAMGB == variant.minSystemRAMGB)
            #expect(mlx?.capabilities.supportsJSONSchema == false)
            #expect(coreAI?.capabilities.supportsJSONSchema == true)
            #expect(coreAI?.maxContextTokens == variant.maxContextTokens)
        }

        let extra = AdaptiveModelCandidate(id: "extra", name: "Extra", source: .mlx(source: .huggingFace(id: "org/extra", revision: "main"), extraEOSTokens: []))
        let duplicate = AdaptiveModelCandidate(id: builtIn.candidates[0].id, name: "Shadow", source: extra.source)
        let appended = builtIn.appending([extra, duplicate, extra])
        #expect(appended.candidates.count == builtIn.candidates.count + 1)
        #expect(appended.candidates.last == extra)
        #expect(appended.candidates[0].name == builtIn.candidates[0].name, "an existing id keeps its original candidate")
        #expect(builtIn.appending([]) == builtIn)
        #expect(appended != builtIn)

        #expect(AdaptiveModelSelectionError.noCompatibleCandidate.errorDescription == "No catalogued local model satisfies the device, runtime, and context requirements.")
        #expect(AdaptiveModelSelectionError.noCompatibleCandidate == .noCompatibleCandidate)
    }

    // MARK: Model routing

    @Test("ModelPolicy stores its fields, round-trips through Codable, and steers AgentModelRouter selections")
    func modelPolicyAndSelection() throws {
        let defaults = ModelPolicy()
        #expect(defaults.privacy == .preferLocal)
        #expect(defaults.capability == .textGeneration)
        #expect(defaults.preferredRuntime == nil)
        #expect(defaults.requirements == nil)

        let requirements = ModelCapabilityRequirements(task: .textGeneration)
        let policy = ModelPolicy(privacy: .customLocalOnly, capability: .textGeneration, preferredRuntime: .mlx, requirements: requirements)
        #expect(policy.privacy == .customLocalOnly)
        #expect(policy.preferredRuntime == .mlx)
        #expect(policy.requirements == requirements)
        #expect(try JSONDecoder().decode(ModelPolicy.self, from: JSONEncoder().encode(policy)) == policy)
        #expect(policy != defaults)

        #expect(ModelPrivacyPolicy.allCases == [.localOnly, .preferLocal, .appleOnly, .customLocalOnly, .cloudAllowed])
        #expect(ModelPrivacyPolicy(rawValue: "cloudAllowed") == .cloudAllowed)
        #expect(ModelPrivacyPolicy(rawValue: "anything") == nil)

        func device(apple: Bool) -> ArchonDeviceCapabilities {
            ArchonDeviceCapabilities(platform: .iOS, osVersion: ArchonOSVersion(major: 27), physicalMemoryBytes: 8_000_000_000, availableMemoryBytes: 6_000_000_000,
                                     processorCount: 6, deviceArchitecture: "arm64", supportsAppleFoundationModels: apple, supportsCoreAI: true)
        }
        let appleSelection: AgentModelSelection = AgentModelRouter.select(policy: ModelPolicy(privacy: .appleOnly), device: device(apple: true))
        #expect(appleSelection == .appleFoundationModel)
        #expect(AgentModelRouter.select(policy: ModelPolicy(privacy: .appleOnly), device: device(apple: false))
                == .unavailable("Apple Foundation Models are unavailable on this device."))
        #expect(AgentModelRouter.select(policy: ModelPolicy(privacy: .appleOnly, preferredRuntime: .mlx), device: device(apple: true))
                == .unavailable("The appleOnly policy cannot use a non-Apple Foundation Model runtime."))
        // customLocalOnly never falls back to the Apple system model, and never suggests a remote provider.
        #expect(AgentModelRouter.select(policy: ModelPolicy(privacy: .customLocalOnly), device: device(apple: true))
                == .unavailable("No compatible local model satisfies the requested policy."))
        // cloudAllowed skips the Apple system model shortcut and tells the host a remote provider may be used.
        #expect(AgentModelRouter.select(policy: ModelPolicy(privacy: .cloudAllowed), device: device(apple: true))
                == .unavailable("No compatible local model is installed or catalogued; a remote provider may be selected by the host application."))
        #expect(appleSelection != .unavailable("x"))
    }

    // MARK: Private Cloud Compute

    @Test("PrivateCloudComputeError describes every case and compares by payload")
    func pccErrors() {
        let descriptions: [(PrivateCloudComputeError, String)] = [
            (.serviceUnavailable, "Apple Private Cloud Compute is not reachable or disabled in system settings."),
            (.cryptographicVerificationFailed("bad quote"), "PCC secure enclave cryptographic attestation failed: bad quote"),
            (.contextWindowExceeded, "Prompt exceeded Private Cloud Compute maximum context length (65,536 tokens)."),
            (.networkError("offline"), "Private Cloud Compute network communication error: offline"),
            (.emptyPrompt, "Private Cloud Compute generation requires a non-empty prompt."),
            (.toolCallingUnsupported, "Dynamic ArchonKit tool definitions cannot be converted safely into Foundation Models Tool values.")
        ]
        for (error, description) in descriptions {
            #expect(error.errorDescription == description)
            #expect(error.localizedDescription == description)
        }
        #expect(PrivateCloudComputeError.networkError("a") != .networkError("b"))
        #expect(PrivateCloudComputeError.cryptographicVerificationFailed("a") != .networkError("a"))

        let response = PrivateCloudComputeRuntimeResponse(text: "hi")
        #expect(response.text == "hi" && response.usage == nil)
        let withUsage = PrivateCloudComputeRuntimeResponse(text: "hi", usage: TokenUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3))
        #expect(withUsage.usage?.totalTokens == 3)
        #expect(withUsage != response)
    }

    @Test("PrivateCloudComputeProvider forwards the transcript to its runtime, validates input first, and propagates runtime errors")
    func pccProviderWithRuntime() async throws {
        let runtime = GCPCCRuntime()
        let erased: any PrivateCloudComputeRuntime = runtime
        #expect(erased.isAvailable)
        // The protocol requirements themselves, called through the existential the provider stores.
        let directRuntime = GCPCCRuntime()
        let directErased: any PrivateCloudComputeRuntime = directRuntime
        let directOptions = GenerationOptions(maxTokens: 8)
        let direct = try await directErased.respond(systemInstructions: "sys", prompt: "direct", options: directOptions)
        #expect(direct == PrivateCloudComputeRuntimeResponse(text: "pcc answer", usage: TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5)))
        var directPieces: [String] = []
        for try await piece in directErased.stream(systemInstructions: nil, prompt: "direct stream", options: directOptions) { directPieces.append(piece) }
        #expect(directPieces == ["pcc ", "stream"])
        #expect(directRuntime.calls == [
            .init(system: "sys", prompt: "direct", options: directOptions),
            .init(system: nil, prompt: "direct stream", options: directOptions)
        ])
        let provider = PrivateCloudComputeProvider(id: "gc.pcc", runtime: erased)
        #expect(provider.id == "gc.pcc")
        #expect(provider.capabilities == .privateCloudCompute)
        #expect(PrivateCloudComputeProvider().id == "apple.privatecloudcompute.v1")
        #expect(PrivateCloudComputeProvider.default.id == "apple.pcc.default")
        #expect(PrivateCloudComputeProvider.default.capabilities == .privateCloudCompute)

        let options = GenerationOptions(temperature: 0.2, maxTokens: 64)
        let prompt = [ChatMessage.system("Be brief"), ChatMessage.user("Hello")]
        let response = try await provider.generate(prompt: prompt, tools: [], options: options)
        #expect(response.text == "pcc answer")
        #expect(response.finishReason == "stop")
        #expect(response.usage == TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5))
        #expect(runtime.calls == [GCPCCRuntime.Call(system: "Be brief", prompt: "User: Hello", options: options)])

        var deltas: [String] = []
        var finished = 0
        for try await chunk in provider.stream(prompt: prompt, tools: [], options: options) {
            if let text = chunk.deltaText { deltas.append(text) }
            if chunk.isFinished { finished += 1 }
        }
        #expect(deltas == ["pcc ", "stream"])
        #expect(finished == 1)
        #expect(runtime.calls.count == 2)

        // Validation happens before the runtime is contacted.
        let tool = ToolDefinition(name: "t", description: "d", parametersJSONSchema: [:])
        await #expect(throws: PrivateCloudComputeError.emptyPrompt) { _ = try await provider.generate(prompt: [], tools: [], options: options) }
        await #expect(throws: PrivateCloudComputeError.emptyPrompt) { _ = try await provider.generate(prompt: [.system("only system")], tools: [], options: options) }
        await #expect(throws: PrivateCloudComputeError.toolCallingUnsupported) { _ = try await provider.generate(prompt: prompt, tools: [tool], options: options) }
        await #expect(throws: PrivateCloudComputeError.emptyPrompt) { for try await _ in provider.stream(prompt: [], tools: [], options: options) {} }
        await #expect(throws: PrivateCloudComputeError.toolCallingUnsupported) { for try await _ in provider.stream(prompt: prompt, tools: [tool], options: options) {} }
        #expect(runtime.calls.count == 2)

        // A registered mock response short-circuits the runtime.
        provider.registerMockResponse(forPromptContaining: "canned", response: "two words")
        let mocked = try await provider.generate(prompt: [.user("a canned question")], tools: [], options: options)
        #expect(mocked.text == "two words")
        #expect(mocked.usage == TokenUsage(promptTokens: 0, completionTokens: 2, totalTokens: 2))
        #expect(runtime.calls.count == 2)

        let failing = PrivateCloudComputeProvider(runtime: GCPCCRuntime(failure: .networkError("offline")))
        await #expect(throws: PrivateCloudComputeError.networkError("offline")) { _ = try await failing.generate(prompt: prompt, tools: [], options: options) }
        var partial: [String] = []
        await #expect(throws: PrivateCloudComputeError.networkError("offline")) {
            for try await chunk in failing.stream(prompt: prompt, tools: [], options: options) {
                if let text = chunk.deltaText { partial.append(text) }
                #expect(chunk.isFinished == false, "a failed stream must not report completion")
            }
        }
        #expect(partial == ["pcc "])
    }

    /// Host note: every `ApplePrivateCloudComputeRuntime` entry point references macOS/iOS 27 Foundation Models
    /// metadata, so both runtime tests below need an OS 27 runtime (excluded on the macOS 26 host).
    @Test("ApplePrivateCloudComputeRuntime rejects empty prompts before contacting the system model")
    func applePCCRuntimeRejectsEmptyPrompts() async throws {
        let runtime = ApplePrivateCloudComputeRuntime()
        let options = GenerationOptions()
        await #expect(throws: PrivateCloudComputeError.emptyPrompt) { _ = try await runtime.respond(systemInstructions: nil, prompt: " \n", options: options) }
        await #expect(throws: PrivateCloudComputeError.emptyPrompt) { for try await _ in runtime.stream(systemInstructions: "s", prompt: "", options: options) {} }
    }

    /// Touches `PrivateCloudComputeLanguageModel`, a macOS/iOS 27 symbol: this test needs an OS 27 runtime
    /// (it is excluded from the macOS 26 host run, where the symbol does not exist, and runs on the iOS 27 simulator).
    @Test("ApplePrivateCloudComputeRuntime reports unavailability instead of fabricating output when PCC is not reachable")
    func applePCCRuntimeAvailability() async throws {
        let runtime = ApplePrivateCloudComputeRuntime()
        let options = GenerationOptions()
        #expect(PrivateCloudComputeProvider.isAvailable == runtime.isAvailable)
        guard !runtime.isAvailable else { return }
        await #expect(throws: PrivateCloudComputeError.serviceUnavailable) { _ = try await runtime.respond(systemInstructions: nil, prompt: "Hello", options: options) }
        await #expect(throws: PrivateCloudComputeError.serviceUnavailable) { for try await _ in runtime.stream(systemInstructions: nil, prompt: "Hello", options: options) {} }
        let provider = PrivateCloudComputeProvider(runtime: runtime)
        await #expect(throws: PrivateCloudComputeError.serviceUnavailable) { _ = try await provider.generate(prompt: [.user("Hello")], tools: [], options: options) }
    }

    // MARK: Realtime speech

    @Test("StreamingSpeechRecognizer and SpeechSynthesizer existentials drive a full recognise-then-speak turn")
    func speechProtocolExistentials() async throws {
        let recognizer: any StreamingSpeechRecognizer = GCRecognizer()
        #expect(recognizer.id == "gc-recognizer")
        #expect(recognizer.supportsOnDevice)
        await #expect(throws: RealtimeError.sessionNotStarted) { try await recognizer.append(samples: [0.1], sampleRate: 16_000) }
        #expect(try await recognizer.end() == nil)

        let stream = try await recognizer.begin()
        await #expect(throws: RealtimeError.sessionAlreadyStarted) { _ = try await recognizer.begin() }
        try await recognizer.append(samples: [0.1, 0.2], sampleRate: 16_000)
        try await recognizer.append(samples: [0.3], sampleRate: 16_000)
        let final = try await recognizer.end()
        var partials: [PartialTranscript] = []
        for try await partial in stream { partials.append(partial) }
        #expect(partials == [PartialTranscript(text: "2 samples @16000", isFinal: false), PartialTranscript(text: "3 samples @16000", isFinal: false)])
        #expect(final == PartialTranscript(text: "3 samples", isFinal: true))

        let concrete = GCSynthesizer()
        let synthesizer: any SpeechSynthesizer = concrete
        #expect(synthesizer.id == "gc-synth")
        #expect(await synthesizer.isSpeaking == false)
        try await synthesizer.speak(text: try #require(final).text)
        #expect(await synthesizer.isSpeaking)
        await synthesizer.stop()
        #expect(await synthesizer.isSpeaking == false)
        await #expect(throws: RealtimeError.inputRejected(reason: "empty")) { try await synthesizer.speak(text: "") }
        #expect(await concrete.spoken == ["3 samples"])
    }

    #if canImport(AVFoundation)
    @Test("AppleSpeechSynthesizer ignores blank text and is idle until asked to speak")
    func appleSynthesizerIdle() async throws {
        let synthesizer = AppleSpeechSynthesizer()
        #expect(synthesizer.id == "apple-avspeech")
        #expect(await synthesizer.isSpeaking == false)
        // Blank input returns without queueing an utterance.
        try await synthesizer.speak(text: "")
        try await synthesizer.speak(text: " \n\t ")
        #expect(await synthesizer.isSpeaking == false)
        await synthesizer.stop()
        #expect(await synthesizer.isSpeaking == false)
    }
    #endif

    #if canImport(Speech)
    @Test("AppleSpeechRecognizer rejects audio before a session and refuses to start without authorised on-device speech")
    func appleRecognizerWithoutSession() async throws {
        let recognizer = AppleSpeechRecognizer(locale: Locale(identifier: "en_US"))
        #expect(recognizer.id == "apple-speech")
        await #expect(throws: RealtimeError.sessionNotStarted) { try await recognizer.append(samples: [0.0, 0.1], sampleRate: 16_000) }
        #expect(try await recognizer.end() == nil)

        // Whether a session can start depends on the machine (recognizer availability, authorisation and
        // on-device support). Both outcomes are checked: a refusal must be a speechUnavailable error, and a
        // started session must enforce its lifecycle.
        do {
            _ = try await recognizer.begin()
            await #expect(throws: RealtimeError.sessionAlreadyStarted) { _ = try await recognizer.begin() }
            try await recognizer.append(samples: [Float](repeating: 0, count: 1_600), sampleRate: 16_000)
            // No speech was recognised from silence, so there is no final transcript.
            #expect(try await recognizer.end() == nil)
        } catch let error as RealtimeError {
            guard case .speechUnavailable(let reason) = error else { Issue.record("unexpected RealtimeError \(error)"); return }
            #expect([
                "No Apple speech recognizer is available.",
                "Speech recognition is not authorized by the host app.",
                "On-device recognition is unsupported on this device."
            ].contains(reason))
        }
        // Neither a refused begin nor an ended session leaves a session behind.
        await #expect(throws: RealtimeError.sessionNotStarted) { try await recognizer.append(samples: [0.0], sampleRate: 16_000) }

        // A locale with no recognizer cannot support on-device recognition.
        let unsupported = AppleSpeechRecognizer(locale: Locale(identifier: "tlh"))
        if !unsupported.supportsOnDevice {
            await #expect(throws: RealtimeError.self) { _ = try await unsupported.begin() }
        }
    }
    #endif
}
