# ZeroKit Metal & macOS Invariants (Standalone Quick Reference)

Use this file only when the ZeroKit repository is not cloned locally. When ZeroKit is present, read the source files named in `SKILL.md` directly.

## 1. Synchronous Live Resize (`ZeroKitCanvasView.swift`)
- On `viewWillStartLiveResize`: latch `metalLayer.presentsWithTransaction = true` and `maximumDrawableCount = 3`.
- In `setFrameSize` / `updateLayer`: wrap `renderSingleFrame(presentsWithTransaction: true)` inside `CATransaction.begin(); CATransaction.setDisableActions(true); ... CATransaction.commit()`.
- On `viewDidEndLiveResize`: restore `presentsWithTransaction = false`, `maximumDrawableCount = 2`, and trim oversized offscreen buckets.

## 2. Shared Liquid Glass Optical Pipeline (`Compositor.swift` + `ZeroKitShaders.swift`)
- **Mip pyramid (`0.25×` `.rgba16Float`, 6 mips):**
  - Mip 0: `4×4` box copy from `sceneTex` with `isfinite` NaN clamp.
  - Mips 1..5: 13-tap Gaussian downsample.
  - Sample LOD: `blurLOD = log2(max(1.0, blurRadiusPt * 0.80))`.
- **Optical evaluation per glass rect (exact macOS 27.2 QuartzCore parity):**
  1. Continuous supercircle SDF (`n ≈ 4..5`) + inner/outer quarter-circle refraction warp.
  2. Parabolic `MaxLuma` compression (`0.94 -> 1.0` Light on XDR, `0.60` Dark) + decoupled luma/chroma `FaceColorMatrix` + edge bleed (`~68.6 pt`) + `glassBackground.inputClamp` (`1.0` SDR -> `1.06961` Light / `1.308311` Dark XDR).
  3. Pure `CASDFKeyFillHighlightEffect` (`keyAngle = 0`, `fillAngle = π`, `spread = 80°`, `curvature = 0.75` radial falloff) blended through `vibrantColorMatrix` (`inputClamp = 1.0` SDR -> `1.2` XDR at `inputMaxHeadroom = 1.2`) + `0.5 pt` outer `-0.25` bevel (`106°` SDR -> `96°` Light XDR, `75°` Dark).
- **XDR `.rgba16Float` hook safety (`CompositorRenderHooks`):**
  - `ZeroKitCanvasView` auto-enables `.rgba16Float` on XDR displays (`autoEnableEDROnXDRDisplays`). Never hardcode `.bgra8Unorm` in custom render hooks — key pipelines and scratch textures on `pass.activePixelFormat` via `CompositorFormatPipelineCache` and `CompositorFormatTextureCache`.
- **Vibrant glass labels (`GlyphVibrancy`):**
  - Dark mode: `MTLBlendOperation.add`, `rgb = (0.95, 0.95, 0.95)` primary / `(0.30, 0.30, 0.30)` secondary, `a = 1.0`.
  - Light mode: `MTLBlendOperation.reverseSubtract`, `rgb = (1.00, 1.00, 1.00)` primary / `(0.40, 0.40, 0.40)` secondary, `a = 1.0`.
  - Fragment shader outputs `float4(in.color.rgb, cov * in.color.a)` with `srcAlpha` / `one` blend factors (and clamps vibrant output to `[0, 1]` SDR on `.rgba16Float` via Apple Silicon tile-memory programmable blending).
  - Always pass an atomic `Ink` via `ctx.glassInk(.primary)` / `ctx.glassInk(.secondary)` (or `ctx.adaptiveGlassInk()` over transparent behind-window blur) — raw `.none` vibrancy with white text will disappear on Light Mode glass.
- **Discrete GPU & Offscreen Command-Buffer Hygiene (`Compositor.swift`):**
  - Allocate CPU-read/write textures with `device.zkCPUAccessibleTextureStorageMode` (`.managed` on discrete macOS GPUs with `blit.synchronize(resource:)`, `.shared` on unified-memory Apple Silicon / iOS).
  - After `cmdBuf.waitUntilCompleted()` in offscreen encoders, always verify `cmdBuf.status == .completed && cmdBuf.error == nil` before reading pixels or returning textures.

## 3. Idle Power & Memory (`Compositor.swift` + `ZeroKitCanvasView.swift`)
- When `!isDirty && !ctrlAnimating && !scene.isAnimating`: pause `CADisplayLink` (true `0 Hz`).
- Stop blinking text carets after `10.6 s` idle so the Metal command queue goes silent and the AGX driver frees its idle heap.
- After idle grace period, call `setPurgeableState(.volatile)` on `sceneTex`, `glassMipTex`, and `GlyphAtlas` pages; restore `.nonVolatile` before next draw (recreating textures/re-rasterizing glyphs if the OS returned `.empty`).
- Reset `lastPhysicsStepTime = CACurrentMediaTime()` whenever unpausing `displayLink`.

## 4. Safe Bitmap Uploads & Parallel Indexing
- Always create `CGContext(data: buf.baseAddress, ...)` and complete all `CGContext` drawing *inside* `pixels.withUnsafeMutableBytes { buf in ... }` before returning.
- Never write into a shared Swift `Array` across `DispatchQueue.concurrentPerform` iterations; give each worker its own isolated reference slot and merge sequentially afterward.

## 5. Accessibility & IME (`ZeroKitAccessibilityBridge.swift` + `ZeroKitCanvasView.swift`)
- Internal AX synchronization must call `super.setAccessibilityValue(...)`, never the mutating `setAccessibilityValue(_:)` override.
- Guard `range.location != NSNotFound && range.location >= 0` before any `range.location + range.length` arithmetic.
- Always return a clamped valid `NSRange(location: ..., length: ...)` from `selectedRange()` — returning `NSNotFound` breaks CJK IME candidate positioning.
- Cancel IME composition on Escape with `setMarkedText("", selectedRangeRelative: 0..<0)` so pre-composition text is restored intact.

## 6. Host Composition (One Unified Canvas vs. Mixing AppKit/UIKit)
- Own each window or surface in **one unified `ZeroKitCanvasView` (macOS) / `ZeroKitIOSCanvasView` (iOS)** — avoid stacking transparent ZeroKit overlays over `NSView` / `UIView` / `CALayer` / `AVPlayerLayer` hierarchies or bridging compositors via `CALayer.render(in:)` CPU readbacks. If a surface relies heavily on AppKit/UIKit↔ZeroKit bridges, migrate that surface cleanly to ZeroKit.
- **Live video + Liquid Glass HUD:** Stream zero-copy `420v` NV12 frames via `VideoTextureProvider.attachExternal(slotKey:mediaID:player:item:)` + `currentTextures(for:mediaID:hostTime:)`, render in Pass 0 with `ctx.addCard(..., videoFrame:)`, and draw `ctx.addLiquidGlass(_:radiusPt:)` overlays in the same frame (scoped via `ctx.withSubCanvas` / managed by `OverlayManager`).
- **Cross-canvas or behind-window glass (macOS):** Use `ZeroKitBackdropShare` for ZeroKit-over-ZeroKit sibling canvases in the same window, and `ZeroKitBackdropBlurView` (`windowServerAware = true` for behind-window/desktop sampling) or `ZeroKitBehindWindowMode.material(_:)` when non-ZeroKit AppKit or desktop content sits underneath.
- **Blurred / ambient media backdrops:** Live `CVMetalTextureCache` video textures have `mipmapLevelCount == 1`; use `ctx.aurora` + `TexturePool.Entry.ambientPrimary`/`ambientSecondary` (procedural media-derived ambience), `ctx.addMaterial(...)` (6-mip `.rgba16Float` pyramid), or `CompositorRenderHooks.preGlass` / `ShaderEffect` rather than single-pass mip blurs in card shaders.
