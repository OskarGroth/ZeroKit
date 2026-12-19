# ZeroKit Build Log — Real Failures, Root Causes & Invariants

ZeroKit was built in 3 days with frontier coding agents, not by accepting one-shot generated code, but by running tight **observe → diagnose → codify invariant → lock with automated test** loops. Below are six real bugs that surfaced during the build, how they failed silently in early agent passes, and the exact invariants now locked in code and `Tests/ZeroKitTests/ZeroKitTests.swift`.

---

## 1. `.rgba16Float` NaN Mip-Pyramid Black-Box Poisoning
- **Failure:** Early Liquid Glass builds randomly rendered solid black rectangles across glass cards after a window resize.
- **Root cause:** Mips `0–1` of the `0.25×` `.rgba16Float` blur pyramid were scissored to the dirty card rect while `loadAction = .dontCare`. Uninitialized border texels contained `NaN`, and the 13-tap wide Gaussian downsample across Mips `2–5` spread a single `NaN` exponentially into `EdgeBleed`.
- **Invariant & fix:** Render all 6 pyramid levels full-mip (`Compositor.swift`) and sanitize RGB with `isfinite` before writing to `.rgba16Float` targets (`ZeroKitShaders.swift`). Full-mip `0.25×` costs ~`0.2 ms` GPU and eliminates NaN propagation permanently.
- **Locked by:** `testMultiPassLiquidGlassOffscreenRenderAndDarkLightLuminance`, `testAppleLiquidGlassCalibrationAndPixelParity`.

## 2. The ~193 MB AGX Metal Driver Heap Held Forever by a Blinking Caret
- **Failure:** Physical memory footprint (`task_vm_info.phys_footprint`) stayed ~`193 MB` higher than expected even when the user stopped touching the app on the `Text` tab.
- **Root cause:** On Apple Silicon, Apple's AGX Metal driver releases its ~193 MB active heap only after ~1.0–1.5 s of **zero** Metal render passes. A focused text editor's `0.56 s` caret blink timer woke Metal ~1.8×/s forever, preventing the driver from ever reclaiming heap. Separately, keeping an App Nap `.latencyCritical` token alive while visible and idle prevented macOS from idling cleanly.
- **Invariant & fix:** Settle the caret solid-visible after `10.6 s` of editing inactivity, pause `CADisplayLink` to `0 Hz`, release the App Nap exemption `1.5 s` after idle suspension, and mark offscreen targets + glyph atlas pages `MTLPurgeableState.volatile` (`ZeroKitCanvasView.swift`, `Compositor.swift`).
- **Locked by:** `testPostBurstRingBufferHysteresisShrink` + live idle memory reclaim verification.

## 3. Live Window Drag-Resize `nextDrawable()` Stalls (`2 ↔ 3` Drawable Latching)
- **Failure:** Lowering `CAMetalLayer.maximumDrawableCount` from `3` to `2` saved an extra 4K IOSurface at rest (~35–45 MB), but immediately caused up to `400–1000 ms` main-thread stalls during rapid drag-resize.
- **Root cause:** With `presentsWithTransaction = true`, WindowServer holds drawable #1 on display while the in-flight `CATransaction` holds drawable #2, starving `nextDrawable()`.
- **Invariant & fix:** Keep `maximumDrawableCount = 2` at rest, dynamically latch `3` inside `viewWillStartLiveResize()` / programmatic resize sweeps, and allocate offscreen render targets in **256 px buckets** so intra-bucket resize performs zero Metal texture reallocations (`ZeroKitCanvasView.swift`, `Compositor.swift`).
- **Locked by:** `test256pxBucketedTargetsZeroReallocDuringRapidResize`, `testCanvasViewSynchronousLiveResizeLockAndAXProjection`.

## 4. SwiftPM `LC_BUILD_VERSION` Fallback Hiding macOS 26/27 Controls
- **Failure:** Native SwiftUI comparison controls inside `Controls` rendered as legacy macOS 14/15 switches and sliders even when built on macOS 27.
- **Root cause:** `Package.swift` targets `.macOS(.v14)`, so SwiftPM stamped `LC_BUILD_VERSION sdk = 14.0` into the Mach-O binary, opting AppKit/SwiftUI out of macOS 26/27 Liquid Glass control metrics.
- **Invariant & fix:** Stamp the host SDK version with `vtool -set-build-version macos 14.0 "$SDK_VER" -replace` before ad-hoc signing in `Scripts/build-app.sh`.

## 5. Solid-Rect Shader Fast Path Short-Circuiting Procedural Materials
- **Failure:** After unifying the 4-era Time Machine Dock into a single GPU SDF draw call (`specialMaterial == 9.0`) with `radiusPt = 0, borderWidthPt = 0`, the Dock rendered flat solid RGB colors instead of the perspective 3D glass shelf.
- **Root cause:** `uiRectFragment` in `ZeroKitShaders.swift` had an early-exit solid-fill fast path `if (mode <= 0.5 && radius < 0.25 && borderW <= 0.05)` that returned `in.fillColor` before checking `specialMaterial` (`in.params2.y`).
- **Invariant & fix:** Guarded the fast path with `&& in.params2.y < 0.5`, immediately restoring all procedural SDF materials while preserving zero-branch performance for plain solid fills.
- **Locked by:** `testTimeMachineClickabilityMenusAndContinuousDock` + multi-pass Retina visual verification.

## 6. Cross-Model Blind Audit Catch: iOS Glyph Atlas Recycling Stall
- **Failure:** Discovered during a blind read-only cross-model audit before launch: `ZeroKitIOSCanvasView.renderSingleFrame()` never called `compositor.atlas.beginFrame()`, unlike the macOS host view.
- **Root cause:** `GlyphAtlas` executes deferred page recycling and volatile-purge recovery inside `beginFrame()`. Without calling it on iOS, hitting the 8-page hard cap in long sessions would silently stop allocating new glyphs.
- **Invariant & fix:** Wired `compositor.atlas.beginFrame()` into `ZeroKitIOSCanvasView.renderSingleFrame()` and added Low Power Mode `CADisplayLink` frame-rate scaling (`60 Hz` vs `120 Hz`).
