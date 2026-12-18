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
- **Optical evaluation per glass rect:**
  1. Continuous supercircle SDF (`n ≈ 4..5`) + inner/outer quarter-circle refraction warp.
  2. Parabolic `MaxLuma` compression + decoupled luma/chroma `FaceColorMatrix` + edge bleed (`~68.6 pt`).
  3. Key/fill specular rim + `0.5 pt` outer bevel.
- **Vibrant glass labels (`GlyphVibrancy`):**
  - Dark mode: `MTLBlendOperation.add`, `rgb = (0.95, 0.95, 0.95)` primary / `(0.30, 0.30, 0.30)` secondary, `a = 1.0`.
  - Light mode: `MTLBlendOperation.reverseSubtract`, `rgb = (1.00, 1.00, 1.00)` primary / `(0.40, 0.40, 0.40)` secondary, `a = 1.0`.
  - Fragment shader outputs `float4(in.color.rgb, cov * in.color.a)` with `srcAlpha` / `one` blend factors.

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
