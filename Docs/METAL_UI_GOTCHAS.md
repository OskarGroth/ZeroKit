# macOS Metal UI Gotchas & Production Engineering Playbook

This document captures the non-obvious macOS / Apple Silicon / Metal / CoreText / AppKit pitfalls discovered while building **ZeroKit** (and cross-checked against live macOS 27 QuartzCore/AppKit runtime behavior), along with the exact fixes implemented in this repository.

---

## 1. The ~193 MB Metal Driver Idle Memory Trap
- **Gotcha:** On Apple Silicon macOS, submitting **any** Metal render pass (even a tiny clear) keeps **~193 MB** of AGX GPU driver heap resident. The driver only releases it after **~1.0–1.5 s of zero Metal render passes**.
- **Silent killer:** A focused text editor's `0.56 s` caret blink timer wakes Metal ~1.8×/s forever, preventing the GPU driver from *ever* releasing that ~193 MB — even when the user isn't touching the keyboard.
- **ZeroKit fix (`ZeroKitCanvasView.swift`):**
  - `caretBlinkTimer` automatically settles solid-visible after **`caretBlinkSettleSeconds = 10.6 s`** (~10 cycles) of editing inactivity, dropping Metal wakes to **0 Hz**. Any keystroke, click, or focus change resets the timer.
  - Non-editing views pause `CADisplayLink` after `1.2 s` of inactivity (`0 Hz`, `0%` CPU/GPU).

## 2. Idle GPU VRAM & Allocator Reclamation (`MTLPurgeableState.volatile`)
- **Gotcha:** Leaving offscreen blur pyramids and multi-page `2048×2048` glyph atlases pinned as `.nonVolatile` during extended idle holds tens of MB of VRAM unnecessarily.
- **ZeroKit fix (`Compositor.swift`, `GlyphAtlas.swift`, `ZeroKitCanvasView.swift`):**
  - `1.5 s` after `CADisplayLink` pauses (or on window hide / occlusion / miniaturize), `Compositor.enterIdleMemoryReclaim()` marks transient offscreen targets (`sceneTex`, `glassMipTex`) and all `GlyphAtlas` pages `MTLPurgeableState.volatile` (retaining handles so brief reading pauses avoid 17+ MiB reallocations while letting macOS reclaim VRAM under pressure), and dispatches `malloc_zone_pressure_relief(nil, 0)` on a `.utility` queue.
  - On wake (`wakeFromIdleMemoryReclaim()` / `beginFrame()`), targets and pages flip back to `.nonVolatile`; if macOS actually reclaimed any resource (`prev == .empty`), offscreen targets are reallocated and the atlas transparently resets and re-rasterizes glyphs on demand with zero visual corruption.

## 3. Adaptive `maximumDrawableCount` (`2` at Rest ↔ `3` During Live Resize) + Queue Drain Recovery
- **Gotcha:** Keeping `CAMetalLayer.maximumDrawableCount = 3` at rest holds an extra full-resolution Retina IOSurface (~15 MB at 1280×720, ~35–45 MB at 4K/5K). Dropping permanently to `2` saves that memory, **but causes severe `nextDrawable()` stalls (up to 1 second per event!) during rapid live window resize when `presentsWithTransaction = true` is enabled** (WindowServer holds 1 drawable on display + the in-flight `CATransaction` holds the 2nd drawable).
- **ZeroKit fix (`ZeroKitCanvasView.swift`, `Compositor.swift`):**
  - Default `metalLayer.maximumDrawableCount = 2` at rest and normal scrolling, dynamically bumping to **`3`** inside `viewWillStartLiveResize()`, `isProgrammaticLiveResize`, and synchronous `.liveResize` presents — then dropping cleanly back to **`2`** when resize completes.
  - Skip attaching `drawable.addPresentedHandler` on synchronous resize frames so drawables recycle immediately.
  - Every async frame times `nextDrawable()`. If `drawableWaitMs > 0.5 * vsyncMs` while `cpuEncodeMs + gpuExecMs < 0.7 * vsyncMs`, `pendingDrawableDrainSkip = true` skips one `CADisplayLink` tick to drain any queued backlog immediately.
  - Waking from `0 Hz` idle on pointer/key input (`requestRender(immediateWake: true)`) submits immediately instead of waiting up to one full vsync for `CADisplayLink`, and `presentAtomically` cancels any pending `idleReclaimWorkItem` so idle reclamation never races a live resize.

## 4. Cold-Start Shader Compile Stalls (`ZeroKit.metallib` + Lazy PSOs + `MTLBinaryArchive`)
- **Gotcha:** Calling `device.makeLibrary(source:)` on 1,600+ lines of MSL at launch costs **~120–140 ms** of cold startup AND leaves **~11 MB** of Apple's in-process Metal compiler heap dirty (`Malloc Small`). Eagerly creating all **11** `MTLRenderPipelineState`s at launch also wastes startup time on apps that only use 2–3 pipelines.
- **ZeroKit fix (`Scripts/compile-metallib.sh`, `ZeroKitCompiledShaders.swift`, `Compositor.swift`):**
  - Precompiles `ZeroKitShaderSource.source` with `xcrun -sdk macosx metal -O2 -ffast-math` + `metallib` into hash-verified `ZeroKitCompiledShaders.swift` (`device.makeLibrary(data:)`, `< 1 ms`, 0 MB MSL compiler heap, automatic fallback to runtime compile if MSL is edited without regenerating).
  - Creates all **11** `MTLRenderPipelineState`s **lazily on first use**, backed by a disk-cached `MTLBinaryArchive` (`~/Library/Caches/ZeroKit/pso-<hash>.metallibcache`) keyed by `(shader source hash, device.registryID, OS version)`.
  - `GlyphAtlas` starts Page 0 compact (`512×512` `.r8Unorm` = **256 KB**, scaling Page 1+ to `2048×2048` = `4 MB` on demand) and clears new pages with a tiny 1-row scratch slice instead of a 16 MB `[UInt8]` zero array (eliminating a 16 MB dirty `Malloc Large` footprint spike).

## 5. App Nap Cold-Wake Scroll Stutter vs. True Idle Energy
- **Gotcha:** macOS App Nap throttles timers and coalesces wakes after brief inactivity, causing a noticeable hitch on the first trackpad scroll after reading a page — yet holding a latency-critical App Nap exemption *indefinitely* while visible and idle prevents macOS from saving energy at rest.
- **ZeroKit fix (`ZeroKitCanvasView.swift`):**
  - Acquires `ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical])` on active interaction/wake (`requestRender()`), and **releases it cleanly** `1.5 s` after `CADisplayLink` pauses into `0 Hz` idle (`pauseDisplayLinkForIdle` / `enterIdleMemoryReclaim`) as well as on window hide / occlusion / miniaturize / detach.

## 6. True macOS CoreGraphics Font Smoothing + 4-Phase Subpixel + Dark-Mode Gamma
- **Gotcha:** Rasterizing white text onto a transparent RGBA bitmap with `setShouldSmoothFonts(false)` produces thinner, slightly uneven glyphs compared to AppKit/CoreGraphics — because CoreGraphics only engages macOS optical stem smoothing on **opaque RGB surfaces** (`black-on-white`), and naive alpha blending makes light-on-dark text look perceptually underweight.
- **ZeroKit fix (`GlyphAtlas.swift`, `RenderContext.swift`, `ZeroKitShaders.swift`):**
  - Monochrome glyphs render **black ink onto an opaque white RGB bitmap** with `setShouldSmoothFonts(true)` + `setShouldSubpixelQuantizeFonts(false)`, then invert Rec.709 luminance `(77*r + 150*g + 29*b) >> 8` into an `.r8Unorm` atlas page.
  - Horizontal glyph positions are quantized into **4 subpixel phases** (`0.00, 0.25, 0.50, 0.75 px`) with `+0.502` vertex snapping to prevent mid-word rounding splits.
  - `glyphQuadFragment` applies an adaptive dark-mode optical gamma (`gamma = mix(1.0, 0.80, smoothstep(0.20, 0.82, lum))`) so light-on-dark text matches CoreGraphics stem weight without bloating dark-on-light text, plus automatic 4-tap supersampling when `max(fwidth(uv) * atlasSize) > 1.25` (minified text).
  - CoreText fallback `CTFont`s are pinned (`pinnedFallbackFonts`) so `CFRelease(CTLine)` cannot free a fallback font and allow `malloc` to reuse its pointer address.

## 7. Synchronous Zero-Lag Live Resize (`presentsWithTransaction`) & `rootLayer` Composition
- **Gotcha:** Calling `renderNow()` in `setFrameSize:` *without* `CAMetalLayer.presentsWithTransaction = true` lets Metal presentation race ahead/behind WindowServer's window frame update, causing rubber-edge tearing during rapid drag-resize.
- **ZeroKit fix (`ZeroKitCanvasView.swift`):**
  - Mounts `ZeroKitCanvasView` with a plain `CALayer` (`rootLayer`) backing layer and adds `metalLayer` as a sublayer (`zPosition = 10`) so optional behind-window `CABackdropLayer` surfaces can sit directly underneath while keeping strictly a single root `NSView`.
  - Latches `metalLayer.presentsWithTransaction = true` continuously during both manual (`viewWillStartLiveResize`) and scripted resize sweeps, deduplicates back-to-back `setFrameSize` + `updateLayer` calls for identical pixel sizes, and allocates offscreen render targets in **256 px buckets** (zero VRAM reallocs inside resize buckets).

## 8. Third-Party CJK IME Compatibility (`NSTextInputClient.selectedRange`)
- **Gotcha:** Returning `NSRange(location: NSNotFound, length: 0)` from `NSTextInputClient.selectedRange()` causes third-party CJK input methods (Sogou, WeType, Rime, and occasionally Apple Pinyin) to drop candidate windows on focus transitions.
- **ZeroKit fix (`ZeroKitCanvasView.swift`):**
  - `selectedRange()` always returns a valid `NSRange` (`location: 0, length: 0` when no editor is active) — never `NSNotFound`.

## 9. Real-Screen Frame Pacing (`CAMetalDrawable.presentedTime`)
- **Gotcha:** `MTLCommandBuffer.gpuEndTime - gpuStartTime` only measures GPU execution time, hiding WindowServer stalls and `nextDrawable()` backpressure.
- **ZeroKit fix (`Compositor.swift`):**
  - Zero-allocation 128-frame `FrameTimingRing` records `drawableWaitMs`, `cpuMs`, `gpuMs`, and real display-scanout deltas via `drawable.addPresentedHandler { $0.presentedTime }` to compute true P50 / P95 / P99 frame intervals and dropped-frame counts.

## 10. Sub-LSB Liquid Glass Metal Pipeline (`0.21–0.41 / 255` MAE vs macOS 27)
- **Gotcha:** Naive blur + white tint + border stroke never matches macOS 26/27 `.glassEffect(.regular)`.
- **ZeroKit fix (`Compositor.swift`, `ZeroKitShaders.swift`):**
  - Single shared `0.25×` `.rgba16Float` **6-mip** pyramid (`mip 0..5`): 4-tap bilinear `4×4` box copy into Mip 0 followed by 5 passes of a 13-tap Gaussian downsample kernel (`offsets 1.960085 / 3.920676`), with `0.80×` blur-radius-to-LOD scaling (`O(1)` 8 total render passes regardless of card count vs `~80–110` passes `O(N)` and `2.4–2.7×` less VRAM than per-view WindowServer layer compositing).
  - `BlurFill` (`r = 8`) unrefracted 2-tap diagonal mip lookup blended via `0.9 * min/max(base, bf) + 0.5 * bf`.
  - Parabolic `MaxLuma` soft compression + 30% chroma boost in gamma-encoded sRGB, followed by a **decoupled luminance/chrominance `FaceColorMatrix`** (`(W - B)` scales luma while `S` scales chroma directly so Light Mode never washes out).
  - Continuous supercircle SDF, inner + outer quarter-circle refraction, `EdgeBleed` (`68.6 pt`), `RingShadow`, outer `0.5 pt` dark bevel, and vibrant key/fill specular rim applied after combining face + outer bevel darkening (`0.31 / 255` average MAE across 6 live macOS 27 Dark & Light scenes).

## 11. Never Scissor Mip-Pyramid Passes with `loadAction = .dontCare` (`.rgba16Float` NaN Poisoning)
- **Gotcha:** Scissoring Mips `0–1` of an `.rgba16Float` blur pyramid while `loadAction = .dontCare` leaves uninitialized `NaN`s in the unscissored border pixels. When Mips `2–5` run a 13-tap wide Gaussian downsample across the full mip, a single `NaN` spreads exponentially into `EdgeBleed`, turning the entire Liquid Glass surface solid black.
- **ZeroKit fix (`Compositor.swift`, `ZeroKitShaders.swift`):** Render all 6 pyramid levels full-mip (`0.25×` resolution costs ~`0.2 ms` total GPU) and sanitize outputs with `select(float4(0,0,0,1), ..., isfinite(...))` in `appleBlurCopyFragment` and `appleBlurDownsampleFragment`.

## 12. Liquid Glass Label Vibrancy (`CAFilter(type: "vibrantColorMatrix")`)
- **Gotcha:** Standard `sourceOver` alpha-blending neutral gray text over Liquid Glass kills the glass backdrop's saturation (`(1 - alpha) * dst`), making labels look dull and pasted-on compared to SwiftUI's `.glassEffect(.regular)`.
- **Observed macOS 27 runtime behavior (`CGDrawingLayer` inside `SwiftUI.SDFLayer`):** macOS attaches `CAFilter(type: "vibrantColorMatrix", inputBackdropAware: 1, inputClamp: 1)` to every text & SF Symbol layer inside `.glassEffect`:
  - **Dark Aqua:** Primary = `clamp(dst + 0.95·cov, 0, 1)`, `.secondary` = `clamp(dst + 0.30·cov, 0, 1)`.
  - **Light Aqua:** Primary = `clamp(dst - 1.00·cov, 0, 1)`, `.secondary` = `clamp(dst - 0.40·cov, 0, 1)`.
- **ZeroKit fix (`RenderContext.swift`, `Compositor.swift`, `ZeroKitShaders.swift`):** Hardware-blended `GlyphVibrancy` pipelines (`.plusLighter` via `MTLBlendOperation.add`, `.plusDarker` via `MTLBlendOperation.reverseSubtract`, disabling dark-mode optical gamma on `.plusDarker` ink) — zero extra texture reads, `0.0 / 255` exact match to live macOS 27 captures.

## 13. SwiftPM `LC_BUILD_VERSION` SDK Fallback on macOS 26/27
- **Gotcha:** `swift build` on a package targeting `.macOS(.v14)` stamps `LC_BUILD_VERSION sdk = 14.0`, causing AppKit/SwiftUI controls inside the executable to fall back to legacy macOS 14/15 compatibility chrome instead of modern macOS 26/27 controls (e.g. `54×24` pill switches, `20×16` capsule sliders, `24 pt` buttons).
- **ZeroKit fix (`Scripts/build-app.sh`):** Stamps the host SDK version with `vtool -set-build-version macos 14.0 "$SDK_VER" -replace` before ad-hoc signing `ZeroKitShowcase.app`.

## 14. Scrollbar Knob Scrubbing Under Exact-Height Patching (`dragMaxOffset` Freeze)
- **Gotcha:** Virtualized variable-height lists that refine estimated block heights on render (`patchMeasuredHeight`) mutate `totalContentHeight` and `scroll.maxOffset` mid-frame. Recomputing `scroll.offset = scroll.maxOffset * frac` on subsequent held-pointer `mouseDragged` events causes a visible post-scrub shift whenever the user keeps holding the knob down.
- **ZeroKit fix (`Lab3_Markdown100MB.swift`):** Freeze `dragMaxOffset` on `pointerDown`, track exact `thumbGrabOffset` over `track.height - thumb.height`, and ignore sub-`0.01 pt` zero-delta held-pointer drag events.

## 15. Zero-Drift Scroll Anchoring in Streaming / Mutating Transcripts
- **Gotcha:** In streaming AI agent transcripts, tokens append at the bottom while parallel tool cards complete and expand **above** the user's current scroll viewport. Anchoring naively to the first partially clipped item at `scroll.offset` causes visible text jumps whenever an expanded card grows below that edge item.
- **ZeroKit fix (`Lab3_StreamingTranscript.swift`):** Prefer anchoring the first visible prose/diff entry inside the viewport (`captureScrollAnchor()`), record its pre-mutation screen-Y, recompute heights with a single shared span-wrapping pass for measurement and rendering, and apply the exact offset delta before drawing (`0.0 pt` drift verified by `testStreamingTranscriptZeroDriftAnchorAndDiffActions`).

## 16. Host Composition: Avoid Stacking Transparent ZeroKit Canvases Over AppKit/UIKit or `AVPlayerLayer`
- **Gotcha:** Layering a transparent `ZeroKitCanvasView` / `ZeroKitIOSCanvasView` on top of host AppKit/UIKit views (`NSView`, `UIView`, `CALayer`, or `AVPlayerLayer`) splits rendering across two compositors. Liquid Glass cannot refract sibling `CALayer`/`AVPlayerLayer` pixels on the GPU without expensive `CALayer.render(in:)` CPU readbacks or fragile capture bridges, live resize and focus/responder chains drift out of sync, and non-mipmapped `CVMetalTextureCache` video frames (`mipmapLevelCount == 1`) alias severely if blurred via single-pass mip sampling inside a card shader.
- **ZeroKit architecture (`VideoTextureProvider.swift`, `ZeroKitBackdropShare.swift`, `ZeroKitBackdropBlurView.swift`):**
  - **Prefer one unified canvas per surface:** When a screen keeps needing bridges between AppKit/UIKit and ZeroKit, move that surface cleanly into a single `ZeroKitCanvasView` / `ZeroKitIOSCanvasView`.
  - **Live video + Liquid Glass overlays:** Attach caller-owned playback with `VideoTextureProvider.attachExternal(slotKey:mediaID:player:item:)`, pull zero-copy `420v` NV12 textures with `currentTextures(for:mediaID:hostTime:)`, render them in Pass 0 via `ctx.addCard(..., videoFrame:)`, and draw `ctx.addLiquidGlass(_:radiusPt:)` overlays in the same frame (scoped with `ctx.withSubCanvas` / managed by `OverlayManager`) — zero `AVPlayerLayer` and zero CPU readback.
  - **ZeroKit-over-ZeroKit panels (macOS):** Use `ZeroKitBackdropShare` (`sharedBackdropPublisher` / `sharedBackdropSource`) for cross-canvas GPU Liquid Glass refraction across sibling canvases in the same window.
  - **Floating chrome over true AppKit/desktop content (macOS):** Use `ZeroKitBackdropBlurView` (`CABackdropLayer` + `tracksLuma`, setting `windowServerAware = true` for behind-window/desktop sampling) or `ZeroKitBehindWindowMode.material(_:)`.
  - **Ambient / blurred media backdrops:** Use `ctx.aurora` + `TexturePool.Entry.ambientPrimary` / `ambientSecondary` for procedural media-derived ambience, `ctx.addMaterial(...)` for a shared 6-mip `.rgba16Float` blur over scene content, or a custom `CompositorRenderHooks.preGlass` / `ShaderEffect` pass.
