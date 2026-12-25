# Changelog

All notable changes to **ZeroKit** are documented in this file.

## [0.2.0] — 2026-12-25

ZeroKit `v0.2.0` establishes ZeroKit's positioning as **Radix + shadcn/ui for Native Metal (macOS & iOS)**: a shared, zero-framework GPU & behavioral core (`ZeroKitCore` + `ZeroKitMac` / `ZeroKitIOS` + `ZeroKitTestKit`) paired with copy-and-own pure-`ZeroKitCore` blueprints (`ZeroKitRecipes` + `zerokit` CLI), battle-tested across both `ZeroKitShowcase` and production shipping apps.

### Highlights

- **Composable Design Tokens & Perceptual Color (`ZeroKitTheme`, `ZeroKitOKLab`):**
  - Added `ZeroKitTheme` presets (`.apple`, `.graphite`, `.editorial`, `.midnightOLED`, `.highContrast`), `ctx.theme`, `ctx.themeRadius(_:)`, `ctx.themeGlassStrength(_:)`, `ctx.withTheme(_:_:)`, `ZeroKitTheme.concentricRadius(outerPt:insetPt:minPt:)`, WCAG 2.1 contrast helpers (`contrastRatio`, `accessibleForeground(on:)`), and `ZeroKitOKLab` (`sRGBToOKLab`, `okLabToSRGB`, `lerpRGB`, `lerpRGBA`, `shiftLightness`).
- **Live WindowServer `tracksLuma` Cross-Composition Vibrancy:**
  - Wired QuartzCore `CABackdropLayer.tracksLuma` (`ZeroKitBackdropLumaObserver` + `ZeroKitCanvasView.tracksBehindWindowLuma` + `ZeroKitBackdropBlurView.tracksLuma`) directly into `RenderContext.behindWindowLuma`, `adaptiveGlassIsLight`, `adaptiveGlassVibrancy(primary:)`, and `adaptiveGlassTint(...)` — bridging the WindowServer composition gap into the Metal pipeline with 0 Screen Recording permissions, hysteresis anti-flicker, and `0 Hz` idle preservation.
- **Mode 11 Analytical GPU Vectors & Explicit Compute:**
  - Added `addLine`, `addPolyline`, `addCubicBezier`, `addArc` (with dashes), `addProgressRing` (determinate + auto-spinning indeterminate + stop square), `addAreaFill`, `addSparkline`, `addTriangle`, and zero-seam `addConvexPolygon` (canonical half-open internal diagonal ownership + full `withRigidBody` transform support).
  - Added `ZeroKitComputeKernel` + `ZeroKitStorageBuffer<T: BitwiseCopyable>`, `ZeroKitShaderEffect`, and optional EDR `.rgba16Float` headroom (`enableEDR` + `edrSpecularBoost`).
- **Universal macOS `arm64` + `x86_64` Archive Safety:**
  - Guarded `[Float16]` readback in `Compositor` behind `#if arch(arm64)` with a bit-exact pure-Swift IEEE-754 binary16 decoder (`Compositor.decodeFloat16Bits(_:)`) so universal macOS `xcodebuild archive` builds cleanly on both architectures.
- **Production macOS App Hosts & Ergonomics (`ZeroKitMac`):**
  - Added `ZeroKitPopoverViewController` (`.transparentOverlay`, `autoBecomeFirstResponder`, coalesced dynamic height sync with `hostingPopover?.contentSize`, custom `canvasFactory`, `onRequestDismiss`).
  - Added `ZeroKitBackdropBlurView` (pure-AppKit WindowServer `CABackdropLayer` + `CAFilter` Gaussian blur/saturation, top-to-bottom feathered `CAGradientLayer` mask, darkening scrim, live unmasked Reduce Transparency fallback, `tracksLuma`, Swift 6-clean observer cleanup).
  - Added `ZeroKitCanvasView.openAnchoredGlassMenu(_:anchorRectPt:openAbove:)` with exact `ZeroKitContextMenuOverlay.measureMenuFit` viewport overflow & submenu-depth native AppKit fallback.
  - Added opt-in automatic keyboard focus rings (`ctx.drawsDefaultFocusRing`, modal Z-order gated, shell-layer aware, idempotent `finishScene()`), auto-scaled text measurement (`ctx.measureWidth` / `ctx.wrapLines` / `ctx.lineHeightPt`), semantic color helpers, and `ScrollAxisState.applyShelfScrollWithAlignedSnap`.
- **14 Copy-and-Own Pure-`ZeroKitCore` Blueprints + Offline `shadcn`-Style CLI (`zerokit`):**
  - Added `swift run zerokit init [--remote --ref <ref>] [--platform <macos|ios|both>]`, batch `zerokit add`, `zerokit diff`, `zerokit blueprints list --json`, `zerokit docs`, and `zerokit doctor`.
  - Added interactive **Blueprints Gallery** tab and global `⌥⌘I` **`ZeroKitInspectorOverlay`** Metal DevTools HUD in `ZeroKitShowcase`.
- **Golden Visual Regression Diffing (`ZeroKitTestKit`) & GitHub Actions CI:**
  - Added `ZeroKitPixelOracle.diffImages(...)` and `verifyGoldenPNG(...)` (plus `ZeroKitTestHarness.verifyGoldenPNG(...)`) with high-contrast magenta/crimson diff-heatmap PNG export and `ZEROKIT_RECORD_GOLDENS=1` recording mode.
  - Added `.github/workflows/ci.yml` covering `arm64`, `x86_64`, Swift 6 strict-concurrency, `zerokit doctor`, iOS Simulator, and `zerokit init` smoke builds.

## [0.1.0] — 2026-12-20

- Initial public release of ZeroKit (`ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`, `ZeroKitShowcase`, 40-Year Apple UI Time Machine, Shatter, 3D AR, Liquid Glass calibration, and core Metal compositor).
