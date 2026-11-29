# ArchonVision

`ArchonVision` is the reusable visual-perception boundary for agentic apps:
bounded visual frames, local OCR, image labels, and optional screen capture.

## Core pieces

- `VisionFrame` carries bounded PNG/JPEG/HEIC bytes, source, dimensions, and
  capture metadata without exposing mutable image objects across actors.
- `AppleVisionAnalyzer` uses Apple's Vision framework on-device and returns a
  structured `VisionObservation` with text blocks, confidence, normalized
  bounding boxes, and image labels.
- `ScreenCaptureKitFrameCapturer` is the macOS screen-frame adapter. It emits
  newest-N bounded PNG frames through an async stream.

## Boundary

The package does not infer consent. The host owns Screen Recording and camera
permissions, usage descriptions, capture lifecycle disclosure, and selection of
what may be captured. Camera capture remains a host or app-extension adapter;
the package analyzes supplied frames instead of silently accessing devices.

`ScreenCaptureKitFrameCapturer` currently captures the first active display.
Hosts that need window selection, application exclusion, or multi-display
policy should wrap it and construct a narrower capture adapter rather than
broadening the default.

All OCR and classification are local. Frame bytes are not uploaded by this
package.
