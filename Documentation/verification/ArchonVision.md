# ArchonVision verification report

Branch: `devin/verification-archonvision-4b24fe25` (base `4b24fe25ff85d85d7c2a944bd361dc5407a48301`).
Status: **complete for the macOS runnable subset**, with the platform limitations listed below.

## Integration update at `6bd132d` (2026-11-29)

The original integrated simulator run exposed a real concurrency defect: parallel tests blocked every Swift cooperative worker in synchronous `VNImageRequestHandler.perform` calls. `AppleVisionAnalyzer.analyze(frame:)` now performs that synchronous Vision work on a user-initiated dispatch queue, and the analyzer test suite is serialized around shared ImageIO/Vision fixture rendering; the explicit concurrent-analysis test remains inside that suite.

New evidence after the fix:

- macOS 26.6.2 host, direct bundle: `Test run with 53 tests in 4 suites passed after 15.675 seconds`.
- iOS 27 simulator (iPhone 17, patched scratch manifest only): `Test run with 41 tests in 3 suites passed after 32.942 seconds`; `Concurrent analyses on one shared analyzer return results bound to their own frames` passed after 8.039 seconds. The iOS run has fewer tests because macOS-only ScreenCaptureKit tests are not compiled there.
- macOS 27 CI evidence is recorded in the top-level `VERIFICATION_REPORT.md`.

The environment evidence below is the original product-branch run; these integration results supersede its iOS “not run” limitation.


## Final integration update (2026-11-30)

macOS 27 CI exposed a platform accurate-OCR failure across legacy revision 3, modern revision 3 (including CPU preference), and legacy revision 2: accurate requests either return zero observations or fail with `e5rt_e5_compiler_compile call failed`. Fast recognition works. On macOS, `AppleVisionAnalyzer` first tries accurate OCR and falls back to fast OCR when accurate fails or returns no text; because concurrent accurate Vision compilation can hang on macOS 27, analyses are serialized process-wide on macOS. The concurrency contract remains tested: callers may invoke one shared analyzer concurrently and receive frame-bound results. Non-macOS platforms still use accurate modern OCR without this serialization. Classification uses modern asynchronous `ClassifyImageRequest`. Static OCR fixtures are loaded through `Bundle.module`; missing fixture bytes now throw an explicit test error instead of becoming a nil OCR expectation.

## Purpose

`ArchonVision` is ArchonKit's visual-perception boundary: bounded image frames
(`VisionFrame`), on-device OCR and image labels through Apple's Vision framework
(`AppleVisionAnalyzer`, `VisionObservation`), and an optional macOS
ScreenCaptureKit frame source (`ScreenCaptureKitFrameCapturer`). It depends only
on `ArchonCore` (not imported by its sources) and is re-exported by `ArchonFull`.

## Environment

| Item | Value |
| --- | --- |
| Host OS | macOS 26.6.2 (older than the package's `.macOS(.v27)` minimum) |
| Toolchain | Xcode 27.0 RC, Apple Swift 6.4 (swiftlang-6.4.0.34.1) |
| Display / permission | One 1600x1200 display; ScreenCaptureKit capture permitted for the test host |

## Commands and evidence

```sh
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonVision
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer swift build --target ArchonVisionTests
DEVELOPER_DIR=/Applications/Xcode-27.0-RC.app/Contents/Developer xcrun xctest .build/out/Products/Debug/ArchonVisionTests.xctest
```

Final results from this session:

- `swift build --target ArchonVision`: `Build complete!`
- `swift build --target ArchonVisionTests`: `Build complete!`
- `xcrun xctest ArchonVisionTests.xctest`: `✔ Test run with 53 tests in 4 suites passed after 16.811 seconds.`
  This was 53 test functions, 7 of them parameterized (36 argument cases), with 0 skipped and 0 failed.
- The suite passed 3 more times in a row (16.7 to 16.9 s each), so the live-capture tests did not flake.
- The whole bundle ran, including every live ScreenCaptureKit test. No test was skipped.
- `swift symbolgraph-extract -module-name ArchonVision -minimum-access-level public` gave **101 public
  symbols**: 72 declared in source, plus 29 added by the compiler or SDK (`Codable`, `Equatable`,
  `Hashable`, `RawRepresentable`, `LocalizedError` defaults, and two CoreVideo attachment helpers).

## Bug fixed

**AppleVisionAnalyzer label settings were not clamped after init, so a negative label count crashed analysis.**

| | |
| --- | --- |
| Reproducing test | `Regression: a negative maximumLabels assigned after init does not trap during analysis`; also `Mutating configuration properties applies the same clamping as the initializer` |
| Expected | Setting `maximumLabels`/`minimumLabelConfidence` after init clamps them like the initializer does (`>= 0`, `0...1`), and `analyze` returns no labels when the limit is 0. |
| Actual (before fix) | `var analyzer = AppleVisionAnalyzer(); analyzer.maximumLabels = -1` was stored as-is. `analyze(frame:)` then crashed the process with `Swift/Collection.swift:1329: Fatal error: Can't take a prefix of negative length from a collection` (xctest exit 133). Out-of-range confidence values were also stored unclamped (3 failed expectations). |
| Fix | `Sources/ArchonVision/VisionAnalyzer.swift`: `didSet` clamping on both public `var`s, matching the initializer. |

## API coverage matrix

Legend: **B** = behavior asserted. **V** = value-level only: the case or description is asserted,
but the code path that throws it cannot be triggered on this host (see limitations). **N** = not
covered (reason given).

### VisionFrameSource

| API | Coverage | Tests |
| --- | --- | --- |
| `enum VisionFrameSource`; cases `camera`, `screen`, `stillImage`, `video`, `other` | B | VisionFrameSource exposes exactly five stable raw values |
| `rawValue`, `init?(rawValue:)` (synth.), `init(from:)`, `encode(to:)`, `hash(into:)`, `hashValue`, `!=` | B | same (invalid raw values, invalid JSON, Set/hash, inequality) |
| `rawAttachmentValueRepresentation`, `makeFromRawAttachmentValue(_:)` (CoreVideo SDK extension, not ArchonVision code) | N | Uses `CoreVideo.CVAttachmentRawValue`, which exists only in macOS 27. A test referencing it would not let the bundle load on this host (`Symbol not found: _$s9CoreVideo20CVAttachmentRawValueVMa`), so it was removed. |

### VisionFrame

| API | Coverage | Tests |
| --- | --- | --- |
| `init(id:source:mimeType:data:capturedAt:pixelWidth:pixelHeight:metadata:)`, `id`, `source`, `mimeType`, `data`, `capturedAt`, `pixelWidth`, `pixelHeight`, `metadata` | B | VisionFrame stores every initializer argument verbatim; VisionFrame defaults generate unique IDs, current timestamps, nil dimensions, empty metadata |
| `init(from:)` (Codable), `==`/`!=` | B | VisionFrame Codable round-trip preserves all fields and equality; Decoding a VisionFrame does not validate; validated() must still be called |
| `static maximumByteCount` | B | validated() enforces the 20 MiB byte limit at the exact boundary |
| `validated()` | B | validated() returns the identical frame for every supported MIME type, case-insensitively; validated() rejects unsupported MIME types with the exact reason (10 cases); validated() enforces the 20 MiB byte limit at the exact boundary; validated() checks emptiness before size and MIME type; validated() rejects non-positive dimensions and accepts nil or positive ones; validated() does not cross-check declared dimensions or MIME type against the bytes; Frame validation rejects empty or unsupported payloads (original) |

### VisionError / ScreenCaptureError

| API | Coverage | Tests |
| --- | --- | --- |
| `VisionError.invalidFrame(reason:)` | B | Each validation failure asserts the exact reason string, directly and through `analyze` |
| `VisionError.unsupportedImageData` | B | Undecodable bytes throw unsupportedImageData (4 cases); A 20 MiB payload at the byte limit passes validation and fails decoding, not validation; Apple Vision analyzer rejects malformed image bytes (original) |
| `VisionError.analyzerUnavailable(_:)` | V | Only thrown when `Vision` cannot be imported, which never happens on Apple platforms. Description and equality are asserted. |
| `VisionError.errorDescription`, `localizedDescription`, `failureReason`, `recoverySuggestion`, `helpAnchor`, `!=` | B | VisionError cases have exact LocalizedError descriptions and value equality |
| `ScreenCaptureError.alreadyStarted` | B | A second start() while running throws alreadyStarted and leaves capture running; Concurrent start() calls admit exactly one capture session |
| `ScreenCaptureError.noDisplay`, `.frameEncodingFailed` | V | Need a host with no display, or a PNG encoding failure. Neither can be caused on demand without mocking ScreenCaptureKit/AppKit. |
| `ScreenCaptureError.notStarted` | V | No API throws it (`stop()` on an idle capturer is a no-op, and that is tested). Kept as a public value. |
| `ScreenCaptureError.errorDescription`, `localizedDescription`, `failureReason`, `recoverySuggestion`, `helpAnchor`, `!=` | B | ScreenCaptureError cases have exact LocalizedError descriptions and value equality |

### Observation value types

| API | Coverage | Tests |
| --- | --- | --- |
| `VisionNormalizedRect` + `init`, `x`, `y`, `width`, `height`, `init(from:)`, `!=` | B | VisionNormalizedRect stores coordinates verbatim, including out-of-range values |
| `RecognizedTextBlock` + `init`, `id`, `text`, `confidence`, `boundingBox`, `init(from:)`, `!=` | B | RecognizedTextBlock stores fields, defaults unique IDs, and round-trips through Codable |
| `ImageLabel` + `init`, `id`, `identifier`, `confidence`, `init(from:)`, `!=` | B | ImageLabel stores fields, defaults unique IDs, and round-trips through Codable |
| `VisionObservation` + `init`, `id`, `frameID`, `analyzedAt`, `textBlocks`, `labels`, `init(from:)`, `!=` | B | VisionObservation stores fields, defaults, and round-trips through Codable; Observations produced by analysis round-trip through Codable |
| `VisionObservation.recognizedText` | B | recognizedText is empty for no blocks, verbatim for one, newline-joined in array order for many; Observation text joins OCR blocks in reading order (original) |

### VisionFrameAnalyzer / AppleVisionAnalyzer

| API | Coverage | Tests |
| --- | --- | --- |
| `protocol VisionFrameAnalyzer`, `analyze(frame:)` requirement | B | Host-defined VisionFrameAnalyzer conformers compose with AppleVisionAnalyzer; Concurrent analyses on one shared analyzer return results bound to their own frames (via `any VisionFrameAnalyzer`) |
| `AppleVisionAnalyzer.init(...)` defaults and clamping | B | Default configuration is fast OCR, language correction on, 8 labels, 0.2 confidence floor; Initializer clamps maximumLabels to >= 0 and minimumLabelConfidence to 0...1 |
| `RecognitionLevel.fast`, `.accurate`, `!=`; `recognitionLevel` | B | OCR at each recognition level recognizes rendered text with normalized geometry and confidence (2 cases) |
| `usesLanguageCorrection` | B (weak) | Language correction can be disabled without breaking recognition. Only shows that both settings still recognize the text; the effect of correction itself is not asserted. |
| `maximumLabels`, `minimumLabelConfidence` (get/set) | B | Mutating configuration properties applies the same clamping as the initializer; Regression: a negative maximumLabels assigned after init...; Image labels honour maximumLabels, minimumLabelConfidence, and descending order |
| `analyze(frame:)`: normal | B | OCR at each recognition level...; Multi-line OCR returns one block per line with bottom-left-origin geometry; JPEG and HEIC encoded frames are decoded and analyzed (2 cases); Apple Vision analyzer produces structured observation for valid image data (original); Analysis is deterministic for the same frame and configuration |
| `analyze(frame:)`: boundary | B | Blank images of at least 3x3 pixels produce no text and well-formed observations; Images with a dimension of 2 pixels or less surface the underlying Vision framework error (4 cases); Declared MIME type is not used for decoding... |
| `analyze(frame:)`: invalid input | B | Analysis validates the frame before decoding and surfaces the exact validation error; Undecodable bytes throw unsupportedImageData |
| `analyze(frame:)`: concurrency / cancellation | B | Concurrent analyses on one shared analyzer...; Cancelling an in-flight analysis leaves the analyzer reusable |

### ScreenCaptureKitFrameCapturer (macOS only)

| API | Coverage | Tests |
| --- | --- | --- |
| `init()`, `frames` | B | Sample buffers from foreign streams or non-screen outputs are dropped; frames finish on deinit |
| `start(framesPerSecond:maximumDimension:)`: normal | B | start() emits validated PNG screen frames bounded by maximumDimension, then stop() halts |
| `start`: `maximumDimension` clamp 320...4096, no upscaling | B | maximumDimension is clamped to 320...4096 and never upscales (Int.min, 0, 100, 319, 320, 5000, Int.max) |
| `start`: `framesPerSecond` clamp 1...10 | B (partial) | Out-of-range framesPerSecond values are clamped instead of failing (Int.min, -1, 0, 1, 10, 11, Int.max). Shows each value is accepted and frames arrive; the real frame rate was not measured. |
| `start`/`stop` state machine | B | A second start() while running throws alreadyStarted...; Concurrent start() calls admit exactly one capture session (1 success, 3 `alreadyStarted`); Capture can be restarted after stop() on the same frames stream (3 cycles); stop() racing an in-flight start() leaves the capturer consistent and restartable (5 timings; startup errors must be `CancellationError`) |
| `stop()` | B | stop() on an idle capturer is an idempotent no-op; all lifecycle tests above |
| `stream(_:didOutputSampleBuffer:of:)` (SCStreamOutput) | B | Foreign-stream and `.audio`/`.microphone` buffers are dropped, both while idle and while capturing (Foreign-stream samples are dropped even while a real capture is running). Real captured buffers are encoded and checked through `start()`. |
| Cross-product | B | Integration: a captured screen frame is analyzable by AppleVisionAnalyzer |

**Totals: 101 symbols inventoried, 99 covered.** 94 have behavior asserted (**B**) and 5 are
value-level only (**V**: `analyzerUnavailable`, `noDisplay`, `frameEncodingFailed`, `notStarted`,
plus their throw paths). 2 are not covered (**N**: the macOS-27-only CoreVideo helpers).

## Edge cases proven

- The 20 MiB limit is exact: `maximumByteCount` bytes pass and `+1` fails. A 20 MiB payload that
  passes validation but is not an image fails with `unsupportedImageData`.
- `validated()` checks in this order: empty data, size, MIME type, width, height.
- The MIME check ignores case but not whitespace or parameters (`"image/png "` and
  `"image/png;charset=binary"` are rejected). `image/jpg`, `image/gif`, `image/webp` and
  `image/tiff` are rejected.
- Decoding a frame with `Codable` does not validate it. `analyze` validates again before decoding.
- The declared MIME type and pixel dimensions are not checked against the bytes. ImageIO detects
  the real format, so PNG bytes labelled `image/jpeg` still analyze.
- The modern Vision API rejects images with any side of 2 px or less by throwing its Swift
  `Vision.VisionError` type, which `analyze` passes through unchanged. Images of 3x3 px and larger
  work.
- Labels are sorted by confidence (highest first), filtered at or above the threshold, and capped
  at the limit (0 means no labels). The same input gives the same text and labels.
- Captured frames are valid PNGs whose real decoded size matches `pixelWidth`/`pixelHeight`, and
  are scaled down to fit `maximumDimension` (e.g. 1600x1200 → 640x480 at 640, 320x240 at the
  320 minimum).
- Calling `stop()` during `start()` never leaves the capturer stuck. Startup either completes or
  throws `CancellationError`, and a new `start()` afterwards always works.

## Limitations

- **Host OS vs macOS 27:** the bundle was built for macOS 27 and run on 26.6.2. ArchonVision itself
  loads on this host. The CoreVideo attachment helpers that are only in the macOS 27 SDK cannot be
  tested here (see matrix).
- **iOS:** the analyzer and model tests now pass on the iOS 27 simulator using the patched scratch manifest described in the integration update. On iOS the ScreenCaptureKit capturer is not compiled, so its macOS-only tests have no iOS counterpart.
- **ScreenCaptureKit:** these tests use the real capture stack, with no mocks. They need a display
  and Screen Recording permission. On hosts without them, the live tests are reported as skipped
  with the reason "requires a display and Screen Recording permission"; on this VM all of them ran
  and passed. `noDisplay` and `frameEncodingFailed` cannot be caused without mocking the system
  frameworks, so they are covered only as values.
- **Cancellation:** OCR/classification use cancellation-aware modern Vision requests. A cancelled call
  can either complete, throw `CancellationError`, or throw Vision's exact request-cancelled error;
  the test accepts only those outcomes and verifies that the analyzer still works afterwards. Accurate
  recognition uses accurate-first/fast fallback on macOS because accurate OCR is unreliable on macOS 27; analyses are serialized on that platform to avoid the concurrent Vision compiler hang.
- **Not mocked:** nothing in ArchonVision is mocked. OCR text images are static PNG/JPEG/HEIC fixtures loaded through `Bundle.module`;
  blank/dimension images are still generated in the test process. The only stand-ins are a foreign `SCStream`
  (built from an empty `SCContentFilter`) and a hand-built `CMSampleBuffer`, used to show that
  output from other streams is ignored.
- **Other products:** the test target depends only on `ArchonVision`, and `Package.swift` cannot be
  changed here, so the `ArchonFull` re-export and agent-level use are not tested from this target.

## Notes for other products (not fixed here)

- In `Package.swift`, the `archonkit` package has an unhandled file,
  `Tests/ArchonSearchTests/Fixtures/answer-quality.json`, which triggers a build warning on every
  build. It belongs to ArchonSearchTests and is outside this scope.
