# Changelog

All notable changes to **ZeroKit** are documented in this file.

## [2.1.0] — 2027-01-01

ZeroKit `v2.1.0` introduces the **Headless Behaviors** architecture (`ZeroKitCore/Behaviors` — separating interaction logic from rendering so one state drives any Metal skin), the **4-skin live-reactive Behaviors Proof** across macOS & iOS, batched `TexturePool` burst uploads, `.afterGlassChrome` scroll pockets, AppKit host embedding upgrades, `OSSignposter` telemetry, and pixel-snapped 1:1 icon sprites across **188** macOS tests + live iOS Simulator `ZeroKitIOSTests`.

- **Headless Behaviors Architecture (`ZeroKitCore/Behaviors` + `Docs/BEHAVIORS.md`):**
  - Established the four-layer **Input → Behaviors → Skins (`ZeroKitUI`) → Blocks** boundary across `SliderBehavior`, `ToggleBehavior`, `ChoiceGroupBehavior`, `DisclosureBehavior`, `ComboboxBehavior`, `ResizeBehavior`, `DragSession`, `InteractionResult`, `CollectionNavigation`, `TypeaheadState`, `SelectionModel`, `FocusCoordinator`, `OverlayManager`, `TextEditorState`, and `TextFieldGroup`.
  - Unified continuous macOS/iOS control rollback, collection navigation, timed prefix typeahead, indexed selection, cached combobox filtering, SplitView slider keyboard/VoiceOver wiring, RTL tabs, and Dynamic Type centering.
  - Added copy-and-own **`BehaviorsSkinProofBlueprint`** (`swift run zerokit add behaviors-proof`, 18th block) driving **4 live-reactive Metal skins** (**Liquid Glass**, **Swiss Editorial**, **Analog Studio Rack**, and **Tektronix CRT P31**) from one shared behavior state — live in both macOS `ZeroKitShowcase` (**UI Kit → Behaviors & Skins**) and iOS Showcase (**Skins** tab).
- **Compositor, GPU Uploads, Embedding & Telemetry:**
  - **Batched `TexturePool` Burst Uploads:** Batches ready texture uploads into a single `MTLCommandBuffer` + `MTLBlitCommandEncoder` (scaling concurrent decode on Apple Silicon) to eliminate sequential GPU round-trip stalls during burst gallery loads.
  - **`.afterGlassChrome` Scroll Pocket:** Renders Layer 3 (`.glassChrome`) into `sceneTex` and refreshes the blur pyramid before applying `.afterGlassChrome` scroll edge pockets so glass controls blur cleanly under scrolled chrome.
  - **AppKit Host Embedding & External Media:** Improved AppKit host embedding, external backdrop `sceneTex` support, async offscreen rendering, remote/HLS video textures, and fail-closed `.managed` discrete-GPU readback blit synchronization with abort-safe backdrop invalidation.
  - **Pixel-Snapped 1:1 Sprites & `OSSignposter` Telemetry:** Snaps 1:1 icon sprites to backing pixels with nearest sampling (`#91`) and adds low-overhead `OSSignposter` frame & upload telemetry across `ZeroKitCore`, `ZeroKitMac`, and `ZeroKitIOS` (`#90`).
- **Showcase, Stamp Studio & CI Stability:**
  - Optimized 3D AR extrusion GPU path, added Stamp Studio over-hold bleed & calm cursor tilt, isolated ZeroKit and SwiftUI 5s Grid tests in split mode, fixed `ZeroKitTextFieldController` `textScale` double-scaling, fixed headless CI modal close-button tracking & SwiftPM module discovery, and established the mandatory blind Codex Astra PR merge gate.
- **Clean-Cut API Changes (from `v2.0.1`):**
  - Removed legacy switch-drag methods on `ControlStateStore` (`registerSwitchGeometry`, `clearSwitchGeometry`, `isDraggingSwitch`, `handleSwitchPointerDown`/`Drag`/`Up`) — replaced by `ToggleBehavior` (pass `ToggleBehavior.dragProgress` to draw calls or `resolveSwitchProgress`; `resolveLift` no longer lifts automatically during a drag).
  - Changed `SliderBehavior.handlePointerUp(cancelled:)` return type from `Bool` to `InteractionResult` (the old `Bool` is equivalent to `result.isCancelled && result.valueChanged`; to detect a committed change, use `result.isCommitted && result.valueChanged`). Default `SliderBehavior.knobWidthPt` changed from `24` to `20`.
  - `MacOSControls.drawSlider` (and the underlying `RenderContext` slider helper) now returns the exact 6 pt visual track rect rather than the enlarged hit rect — pass that rect to `SliderBehavior` and use its `hitPadding*` parameters for hit testing.
  - `SelectionModel.MoveDirection` is now a typealias for `CollectionMoveDirection`, adding `.pageUp` and `.pageDown` cases.
  - Made `ToggleBehavior.isPressed` setter `private(set)` (driven exclusively through `ToggleBehavior` pointer/key handlers).
  - `ZeroKitIOSPageController`: a touch claimed by `handleTouchBegan` no longer also fires `handleTap` on release. Handle activation in `handleTouchEnded`, or return `true` from the new `claimedTouchAllowsTap(id:pointPt:)` for passive claims such as scroll arrest.
  - `ZeroKitCanvasRepresentable` no longer changes the host window's opacity, background, or shadow by default. Pass `managesWindowAppearance: true` to restore the `v2.0.1` behavior (directly created `ZeroKitCanvasView`s are unchanged).

## [2.0.1] — 2026-12-30

ZeroKit `v2.0.1` ships **Stamp Studio** (wet-ink + metallic/holo eki stamps with live MacBook lid-angle & iPhone gyro tilt sheen), atomic `Ink` + `zerokit lint` design guardrails, comprehensive macOS/iOS/Metal/CLI reliability hardening across **160** macOS tests + live iOS Simulator `ZeroKitIOSTests`, and cleaner single-view documentation.

- **Stamp Studio (`StampStudioBlueprint` — macOS & iOS):**
  - Added pure-Metal wet-ink & gyro/lid-tilt reactive eki stamp book (`StampStudioBlueprint`, 17th copy-and-own block) with chunky kawaii eki stamp designs, non-uniform dry-tap transfer physics with per-stamp grain variation, unified metallic inks + Holo Prism diffraction, expanded iOS canvas layout, and zero-permission `MacBookLidAngleSensor` (`IOKit.hid`) tilt sheen on MacBook.
- **Atomic `Ink`, Design Guardrails & Clean-Cut API Consolidation:**
  - Unified polarity & atomic `Ink` (`ctx.ink(...)`, `ctx.glassInk(...)`, `ctx.adaptiveGlassInk()`, `drawText(_:xPt:yPt:font:ink:)`), added `RenderScene` polarity/vibrancy audits, hostile appearance-matrix GPU tests, and the `swift run zerokit lint` static guardrail.
  - Fixed `withTheme` full `BackdropConfig` restoration, monochrome `.secondary` `customFill` contrast, and standardized all `MacOSControls.draw*` labels to `rectPt:`.
  - Clean-cut breaking API cleanup (no deprecated shims): removed legacy tuple factories (`GlyphVibrancy.glassPrimary/Secondary`, `adaptiveGlassVibrancy`), `ButtonAtom.filledInk`, `TexturePool.onTextureAvailable`, legacy `MacOSControls` `rect:` labels, and unused parameters (`addCubicBezier(segments:)`, `macSegmentedControl(animatedIndex:hoveredIndex:)`, unused `isHovered:` on `ToggleAtom`/`SliderAtom`/`MacOSControls`).
- **Metal Engine, macOS & iOS Production Hardening:**
  - **Compositor & `TexturePool`:** Centralized all live, snapshot, and offscreen Metal submissions behind a suspension-aware `CompositorSharedResources.commitCommandBufferIfActive` gate with full in-flight buffer drain on `suspendGPUWork()`, deferred live `ringSlot` advancement until commit succeeds, resolved Pass-2 blit PSO before opening encoders, unified all default & alternate-format PSO caches under double-checked locking, added `TexturePool` failure backoff (64 MiB cap, `requestCGImage` backoff guard, `updateCGImage` recovery, `deinit` cancellation), and added self-healing GPU-failure rollback + interaction/pinch/IME/Edit-menu suspension.
  - **`ZeroKitIOS`:** Fixed iPhone XDR gamma washout by defaulting iOS to `.bgra8Unorm` Display P3 (`autoEnableEDROnXDRDisplays = false`), added app-extension-safe `UIApplication` lookup, pool-lifetime background/foreground GPU suspension observer surviving canvas deallocation, non-editing hardware keyboard focus, modal outside-tap & indirect scroll gating, hard-newline + soft-wrap + RTL multiline selection fragments, and a live `ZeroKitIOSTests` test target.
  - **Blocks, Chrome, Eras & CLI:** Hardened `TerminalBlueprint` alt-screen resize & RFC 3629 streaming UTF-8 validation, `LargeTextEditorBlueprint` IME selection/redo preservation & fixed-grid Dynamic Type parity, `DiffViewerBlueprint` Swift 6 `SyntaxCacheStore`, monotonic compact viewport sizing & shortcut spacing in `CommandPalette`/`ComboboxAtom`, historical era legibility across Canvas/Vectors/Sidebar/Terminal/2009 Snow Leopard, automatic native `NSMenu` fallback on transparent overlay canvases, and `ProjectScaffolder` `ButtonAtom` inclusion + generated macOS/iOS host fixes (verified across a 62-job isolated Swift 5 & Swift 6 standalone compiler matrix).
- **Documentation & Skill Polish:**
  - Updated prose across `README.md`, `Docs/METAL_UI_GOTCHAS.md`, and `ZeroKitMac`/`ZeroKitIOS` doc comments to clear `"a single root NSView"` / `"a single Metal-backed UIView"` phrasing, and synchronized `skills/zerokit/` with the `v2.0.1` API.

## [2.0.0] — 2026-12-29

ZeroKit `v2.0.0` completes the clean 3-tier architecture (`ZeroKitCore` → `ZeroKitUI` → copy-and-own `ZeroKitBlocks`), 1:1 macOS 27.2 XDR/SDR Liquid Glass calibration, unified macOS 27 chrome and controls, and cross-platform App Store / discrete-GPU hardening across **150** automated tests.

- **Clean v2 3-Tier Architecture & Public API Surface:**
  - Renamed `ZeroKitRecipes` → **`ZeroKitUI`** (14 reusable pure-`ZeroKitCore` components: 9 Controls + 5 Window Chrome, usable either as a SwiftPM library or copy-and-owned via `zerokit add`).
  - Moved all 16 full-screen screen modules into an internal **`Sources/ZeroKitBlocks/`** target (copy-and-own via `zerokit init --block <slug>` or `zerokit add <slug> <DestDir>`, no longer bloating `import ZeroKitUI`).
  - Gated low-level GPU ABI structs/helpers behind `@_spi(ZeroKitGPU)`, consolidated canvas backdrop state into `BackdropConfig` (`ctx.backdrop`), decomposed `ZeroKitPageController` into modular capability protocols (`ZeroKitMacSceneHost`, `ZeroKitPointerInputHandling`, `ZeroKitScrollInputHandling`, `ZeroKitKeyboardInputHandling`, `ZeroKitTextInputHosting`, `ZeroKitAccessibilityHosting`, `ZeroKitDesktopChromeHosting`, `ZeroKitDragDropHosting`), and added first-class `ctx.addTexture` (squircle clipping, content/alpha modes, command-buffer lifetime retention).
  - Added cross-platform multi-field `TextFieldGroup` (macOS + iOS, `isSecure` + inspector-only `redactInInspector`), `Theme.monochrome` + `ControlSurfaceTokens` + `Theme.filledForeground`, and live `MorphGroup.setTiming` retuning + `isSettled(id:)`.
- **1:1 macOS 27.2 Liquid Glass & Automatic XDR EDR Parity:**
  - Calibrated `evaluateMode1LiquidGlass` (shared verbatim between `ZeroKitCore` and `ZeroKitShowcase`) to macOS 27.2 QuartzCore AIR: `MaxLuma` (`0.94 → 1.0` Light XDR), `CALayer.gain = 1.2` XDR scale, `glassBackground.inputClamp` (`1.06961` Light / `1.308311` Dark), `CASDFKeyFillHighlightEffect` + `vibrantColorMatrix` (`1.0 → 1.2` XDR clamp), `106°` SDR / `96°` Light XDR outer dark bevel, two-stage nested glass blur, and downward-offset toolbar shadows.
  - Added automatic XDR EDR `.rgba16Float` display detection on both `ZeroKitCanvasView` (macOS) and `ZeroKitIOSCanvasView` (iOS, `preferredDynamicRange = .high`), clamped `.plusLighter`/`.plusDarker` vibrant text/UI blending to `[0, 1]` SDR via tile-memory programmable blending on Apple Silicon, tightened `ScrollEdgePocket` (`66pt`) with strict SDR clamping, and eliminated artificial `glassTint` / `glassBorder` drift across all controls, chrome, blocks, and Showcase labs (`addLiquidGlass` defaults `tint: nil, border: nil`, auto-enabling strong borders on `increaseContrast`).
  - Fixed synchronous Metal live-resize presentation in `ZeroKitCanvasView.layout()` and stabilized window traffic lights across live resize.
- **Unified `ZeroKitUI` Controls, Window Chrome & Master-Detail Showcase:**
  - Added 1:1 macOS 27 window chrome primitives: **`WindowToolbar`** (3-zone traffic-light clearance, grouped glass buttons, gliding tab bar, inactive flattening, `isWindowDragRegion`, scroll-edge pocket), **`LiquidGlassTabBar`**, **`FloatingSidebar`** (120 Hz collapsible spring rail + gliding active row), **`CommandPalette`**, and **`SplitView`** (now powered by `MacOSControls.drawSlider` + `ControlStateStore`), alongside `ZeroKitWindow.enableUnifiedToolbarChrome(bandHeightPt:)`.
  - Added stateless immediate-mode `MacOSControls.draw*` (including `drawGlassToolbarButton`, `drawGlassToolbarGroup`, and popover-safe `LiftLayer` glass knobs), unified focus-ring discipline (`suppressDefaultFocusRing`), and optical text/symbol centering across `ButtonAtom`, `ChoiceGroupAtom`, and `MacOSControls`.
  - Unified `ZeroKitShowcase`'s Controls and Blocks into the single master-detail **`UI Kit`** tab (13 live demos under a macOS 27 `FloatingSidebar`: `Native Controls`, `Component Kit`, `Form Controls`, `Materials Studio`, `Split Inspector`, `Settings & Themes`, `Data Table 100k`, `Charts 100k`, `Kanban Board`, `Diff Viewer`, `Terminal`, `100k Editor`, and `Node Graph`), fixed Canvas Light/Dark HUD `GlyphVibrancy` legibility, and aligned Era Scrubber & Command Palette onto `.shellOverlay`.
- **CLI Scaffolding, App Store Hygiene & Platform Hardening:**
  - Fixed standalone `zerokit init` / `zerokit add` companion bundling (`ControlStateStore.swift`, `MacOSControls.swift`, `ButtonAtom.swift`), `--theme monochrome` scaffolding, and `#if canImport(ZeroKitUI)` portability guards across blocks.
  - Added discrete Intel GPU `.managed` texture storage + blit synchronization (`MTLDevice.zkCPUAccessibleTextureStorageMode`) across all CPU-accessible Metal textures in `ZeroKitCore`.
  - Removed the private CoreText `NSCTFontUIUsageAttribute` fallback from `ZeroKitTypography.swift` (zero private CoreText/QuartzCore strings in `ZeroKitCore` or `ZeroKitIOS`) and rejected errored Metal command buffers (`cmdBuf.status == .completed && cmdBuf.error == nil`) in `Compositor` offscreen encoders.

## [1.3.0] — 2026-12-27

- **Live Luminance-Driven Liquid Glass Vibrancy (`tracksLuma` + `lumaSubrect` + Redesigned 3-Mode Glass Tab):**
  - Added `ZeroKitCABackdropFactory.setLumaSubrect(_:on:)` and `ZeroKitCanvasView.behindWindowLumaSubrectPt` so WindowServer `CABackdropLayer.tracksLuma` can sample luminance strictly behind a specific floating pill/toolbar instead of averaging the entire window (0 Screen Recording permissions).
  - Eliminated synchronous `window.invalidateShadow()` stalls on translucent `.material` → `.material` polarity flips and wired live `onBehindWindowLumaChanged` polarity transitions between `plusL` (`.plusLighter`) and `plusD` (`.plusDarker`) behind-window `SurfaceMaterial` layers.
  - Redesigned `ZeroKitShowcase`'s **Glass** tab into a clean 3-mode switcher (**`Photo Glass`** | **`Desktop Glass`** | **`Luma Vibrancy`**), featuring a native Apple-calibrated `addLiquidGlass` HUD pill over both live macOS desktop glass and a trackpad-scrollable vertical **Photo Feed** with 120 Hz smoothing and a static reference pill.
- **20 Copy-and-Own Blueprints — Added `DiffViewerBlueprint` & `TerminalBlueprint`:**
  - Added `DiffViewerBlueprint` (`swift run zerokit add diff-viewer`, `Blueprints → Diff`): Mode 5 Bezier zipper diff ribbons, pure-Swift zero-regex `DiffSyntaxHighlighter`, hunk accept/reject with `UndoStack`, and side-by-side / unified modes.
  - Added `TerminalBlueprint` (`swift run zerokit add terminal`, `Blueprints → Term`): AppKit-free VT100/ANSI 256-color & TrueColor cell-grid `ZeroKitTerminalEmulator` with `OSC 133` prompt/command block markers.
- **Production Substrate Upgrades (`ZeroKitCore` + `ZeroKitRecipes` + `ZeroKitTestKit`):**
  - Upgraded `VirtualListLayout` to an `O(log N)` Double Fenwick BIT (`updateHeight(at:to:)`) + `VirtualListScrollAnchor` concurrent-scroll-safe anchor compensation.
  - Added AppKit-free macOS navigation gesture recognizers: `TrackpadSwipeBackRecognizer` (origin-gated two-finger horizontal swipe-back honoring `isDirectionInvertedFromDevice` and yielding to horizontal scroll regions) and `ForceTouchStageLatch`.
  - Added pure-UTF-8 `MarkdownStreamingSplitter` wired into `StreamingTranscriptRecipe` so streaming markdown only re-parses the active tail block.
  - Added live-PID `ZeroKitAXProcessProbe` (`AXUIElementCreateApplication(getpid())` IPC verification) in `ZeroKitTestKit`.
- **Cross-Platform Security, Input & Accessibility Hardening (4 Blind Codex Astra Audit Passes):**
  - **Reduce Transparency `tracksLuma` Hygiene (`ZeroKitBackdropBlurView` + `ZeroKitPopoverViewController`):** Disables `tracksLuma`, rejects late in-flight WindowServer callbacks (`isEnabled`), clears stale polarity under Reduce Transparency and inactive-window material fallbacks, fires `onLumaCleared` strictly post-`CATransaction.commit()`, and propagates clearing into popover canvases.
  - **End-to-End Secure Text Entry (`isSecureTextEntry` / `HitRegion.isSecure`):** Bullet masking, clipboard `copy`/`cut` blocking, IME marked-text suppression, and `AXSecureTextField` / VoiceOver value redaction across `ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`, and `ZeroKitComponents.drawTextField`.
  - **iOS `UITextInput` & VoiceOver Correctness (`ZeroKitIOS`):** Removed UIKit-originated `_inputDelegate` echo loops (added `notifyProgrammaticTextChange`), snapped cursor arithmetic to Unicode scalar boundaries, added multiline/RTL `selectionRects(for:)` + `firstRect(for:)`, and fixed `accessibilityScroll` boundary clamping + deferred `.pageScrolled` posting.
- **Native Parity, CI Stability & Multi-Agent Repo Hygiene:**
  - Added outbound macOS drag & drop (`NSDraggingSource`), debounced virtualized AX range announcements, iOS swipe row `accessibilityCustomActions`, `AGENTS.md` multi-agent worktree/PR rules, and cold-start GPU warmup in `TestHarness.auditInvariants` (**123 / 123** tests passing on macOS `arm64`, `x86_64`, and iOS 17+ Simulator).

## [1.2.1] — 2026-12-26

- **100k-Candle Real-Time Trading Chart (`SeriesDecimator` + `TradingChartBlueprint`, Blueprint #18):**
  - Added pure-`ZeroKitCore` zero-allocation `SeriesDecimator` (`OHLCVSample`, `DecimatedBucket`, `decimateOHLCV`, `buildMipLevel`) preserving exact wick high/low extremes across arbitrarily dense series.
  - Added copy-and-own `TradingChartBlueprint` (`swift run zerokit add trading-chart` / `zerokit init --blueprint trading-chart`, live in `Blueprints → Charts`): 100,000 OHLCV candles with 2-level (`16×` / `256×`) exact min/max mip decimation, Candles / Area / Line modes, EMA 20 & 50 analytical polylines, synchronized Volume histogram, drag-pan inertia, cursor-anchored pinch/scroll zoom, `100` / `1k` / `10k` / `100k` smooth zoom presets, optional live streaming ticks (`0 Hz` idle when paused), magnetic dashed crosshair, tabular `tnum` price pills, and floating Liquid Glass OHLCV tooltip (`0.8 ms` GPU inside `1 NSView`).
- **Kanban 120 Hz Landing Choreography Polish:**
  - Tuned landing & neighbor reflow springs (`stiffness: 240, damping: 23`), eliminated the 1-frame post-release target stall, added smooth `lift`-blended Liquid Glass → surface settle crossfade, and smooth drop-slot fade-out after release.
- **Launch Polish & Notarized Release:**
  - Reframed README around `Not a Black-Box Framework — A Copy-and-Own Metal Stack`, updated Honest Boundaries for `v1.2`, added real 3D Layer X-Ray agent verification clip, and shipped notarized `ZeroKitShowcase-macOS-arm64.zip` (`114 / 114` tests passing).

## [1.2.0] — 2026-12-26

- **Programmable Optical Material System (`SurfaceMaterial` + `MaterialBlendMode` + Mode 12 Metal + `CABackdropLayer`):**
  - Added pure-`ZeroKitCore` `SurfaceMaterial` and `MaterialBlendMode` (`.normal`, `.plusLighter`, `.plusDarker`, `.colorDodge`, `.colorBurn`, `.softLight`, `.overlay`, `.multiply`, `.screen`) with continuous `blurRadiusPt`, `saturation`, `brightness`, optional Liquid Glass edge `refraction`, `noiseGrain`, two-stage CoreUI `luminosityFill` + `tintFill`, Control Center dual `innerRim` + `outerRim` nested separation, automatic opaque Reduce Transparency and inactive-window fallbacks, fluent modifiers, 120 Hz OKLab `SurfaceMaterial.lerp(_:_:t:)`, and 11 Light/Dark calibrated recipes (`.ultraThin`, `.thin`, `.regular`, `.thick`, `.sidebar`, `.popover`, `.menu`, `.hudWindow`, `.controlCenter`, `.controlCenterNested`, `.liquidGlass`).
  - Added **Mode 12** optical material fragment shader (`RenderContext.addMaterial(...)`) across both `ZeroKitShaders` and `ShowcaseShaders` using the shared 6-mip Gaussian blur pyramid (zero extra render passes, smooth `0→2pt` full-res transition, premultiplied/transparent backdrop alpha preservation).
  - Bridged the exact same `SurfaceMaterial` struct onto macOS behind-window QuartzCore `CABackdropLayer` via `ZeroKitBackdropBlurView.apply(_:cornerRadius:isWindowActive:)` (with automatic window-key observation) and `ZeroKitBehindWindowMode.material(_:)`.
  - Added copy-and-own `MaterialAtom` (`swift run zerokit add material`) and interactive `MaterialStudioBlueprint` (`swift run zerokit add material-studio` + `Blueprints → Materials` in `ZeroKitShowcase`).
- **Clean Swift API Naming Standard (Zero SDK Collisions, Full `v1.0.2` / `v1.1.0` Compatibility):**
  - Removed `ZK*` abbreviations and redundant `ZeroKit*` prefixes on pure domain/layout/input/physics/typography/recipe/test-kit types (`Theme`, `ColorPalette`, `OKLab`, `OverlayManager`, `FocusCoordinator`, `ControlContracts`, `ShortcutRouter`, `SelectionModel`, `UndoStack`, `SplitLayout`, `CanvasCamera`, `SnapEngine`, `TextBuffer`, `MorphGroup`, `HeroTransition`, `ShaderEffect`, `ComputeKernel`, `StorageBuffer`, `LayoutInsets`, `DirectionalInsets`, `FontDesign`, `FontDescriptor`, `FontRegistry`, `CanvasSymbolRenderingMode`, `AttributedText`, `TextSpan`, `Components`, `ButtonVariant`, `ControlStateStore`, `LayoutScope`, `TestHarness`, `PixelOracle`, `ShaderProbe`, plus all 9 `Atoms/`), renamed `UIPrimitives.ButtonStyle` → `ControlButtonStyle` to eliminate a `SwiftUI.ButtonStyle` collision, and retained silent `public typealias`es + 2-arg overloads for seamless backwards compatibility.
- **Kanban 120 Hz Spring Choreography & Era-Accurate Outer Tab Bar:**
  - Upgraded `KanbanBoardBlueprint` with live full-card target gap opening, source column collapse, lifted drag scale/shadow/velocity-driven tilt, velocity-preserving spring landing on drop, cross-column Undo/Redo flight, card pop-in, zero-lag scroll compensation, `reduceMotion` snapping, and `0 Hz` idle settle.
  - Updated `ZeroKitShowcase`'s outer synced top tab & utility bars with period-authentic selection chrome across **1984 System 1** (1-bit inverted black + white text + crisp dividers), **1997 Mac OS 8 Platinum** (sunken dark slate bevel + white text), and **2001 OS X Aqua** (glossy blue gel pill + upper specular reflection + white text).
- **Production App Upstreams (`ZeroKitCore` + `ZeroKitMac`):**
  - Auto-flip & viewport clamp in `ZeroKitCanvasView.openAnchoredGlassMenu` (`computeAnchoredMenuY`).
  - Bucket-safe `CompositorPassContext.validMaxUV` for sampling 256px-bucketed `sceneTexture` safely.
  - Dual-layer physical card shadows (contact + ambient), `4.4σ + offsetY` quad margin, 2-tap TPDF shadow dither, and exact binary coverage for axis-aligned `0pt`-radius cards (eliminating 1px Porter-Duff creases on abutting full-bleed strips).
  - First-class `ZeroKitFileDropDelegate` + `acceptedDropTypes`, `windowPointToCanvasPt` / `screenPointToCanvasPt`, and deeper fallback glass floor for `ZeroKitContextMenuOverlay` under `.transparentOverlay`.
  - **113 / 113** automated `ZeroKitTests` passing across macOS `arm64`, `x86_64`, and iOS 17+ Simulator.

## [1.1.0] — 2026-12-26

- **Shared Interaction Kernel, Headless Control Behaviors & Copy-and-Own Atomic Registry:**
  - Added unified `FocusCoordinator` (canonical Tab order, roving `focusGroupID`, prefix typeahead, modal Z-order trapping) shared across `ZeroKitMac`, `ZeroKitIOS`, `ZeroKitTestKit`, and `ZeroKitAgentInspect`.
  - Added pure-value headless control behaviors (`SliderBehavior`, `ToggleBehavior`, `ChoiceGroupBehavior`, `DisclosureBehavior`, `ComboboxBehavior`), wrapped multiline `<textarea>` support in `ZeroKitTextFieldController`, multi-scene `ZeroKitAgentInspect.runScenes(_:)`, caller-owned zero-copy 420v NV12 `VideoTextureProvider.attachExternal`, executable `ControlContracts`, and standalone `Atoms/` + `zerokit atoms list` / `zerokit add` / `zerokit verify --json`.

## [1.0.2] — 2026-12-26

- **Interactive `ComponentsGalleryBlueprint` (Blueprint #16 — `Blueprints → Components & Type`):**
  - Added pure-`ZeroKitCore` `ComponentsGalleryBlueprint` (`swift run zerokit add components` / `zerokit init --blueprint components`, auto-copying companion `ZeroKitComponents.swift` for standalone builds) and made it the featured default view of `ZeroKitShowcase`'s **Blueprints** tab — exposing all 8 composable `ZeroKitComponents` controls (`ZKCard`, all 5 `ZKButton` variants including refractive `.glass` over a vivid optical swatch, `ZKSwitch`, `ZKSlider` with live corner-radius preview, `ZKSegmented`, `ZKPopUp` wired to pure-Metal `openAnchoredGlassMenu`, live-editable `ZKTextField` wired to macOS `NSTextInputClient`, and spring-clipped `ZKDisclosure`) alongside `ZeroKitTypography` (live Apple SF Pro, SF Mono, New York, and SF Pro Rounded specimens, OpenType `tnum` tabular vs proportional figures, `ZeroKitAttributedText` mixed spans & clickable links, and all 4 multi-tone RGBA SF Symbol rendering modes).
- **Platform Font Weight Snapping, HIG Button Contrast, & Synced `SKILL.md`:**
  - Fixed `MacFontResolver` (`ZeroKitMac`) and `IOSFontResolver` (`ZeroKitIOS`) to snap non-standard intermediate weights (e.g. `0.10`) to the nearest standard `NSFont.Weight` / `UIFont.Weight` before calling `withDesign(...)`, preventing silent fallback from New York serif to SF Pro.
  - Updated `ZeroKitComponents.drawButton` (`.primary` / `.destructive`) and `BlueprintsGalleryLab` active pills to use crisp Apple HIG white ink on saturated blue/red fills while preserving automatic dark ink on bright accents (`relativeLuminance > 0.50`).
  - Synced `skills/zerokit/SKILL.md` with all `v0.3.0`–`v1.0.2` APIs (`ZeroKitAgentInspect`, `ZeroKitTypography`, `ZeroKitComponents`, `ZeroKitSceneController`, full iOS `UITextInput`/EDR, `zerokit.json`, and 16 blueprints) and added `testWave22ComponentsGalleryBlueprintAndShowcaseIntegration` (**100/100** tests passing).

## [1.0.1] — 2026-12-26

- **`ZeroKitAgentInspect` Custom Canvas & `actionID` Parity:** Added `makeCanvas` support (custom `ShaderLibraryOverride` / `CompositorRenderHooks`) and `actionID` hover/click parity in `ZeroKitAgentInspect`.

## [1.0.0] — 2026-12-25

ZeroKit `v1.0.0` completes the 4-wave production architecture milestone (`v0.3.0` → `v0.4.0` → `v0.5.0` → `v1.0.0`): **Direct-to-Metal UI for macOS & iOS (`Radix + shadcn/ui for Metal`)** — verified across 99 automated tests, universal `arm64` + `x86_64` macOS builds, iOS Simulator, and an Apple-engineer-grade randomized multi-trial benchmark harness.

- **Apple-Engineer-Proof Benchmark Lab (`Benchmarks/MarkdownBench` + `Benchmarks/run.sh`):**
  - Rewrote `BenchAppKit` to remove all Auto Layout constraints in favor of manual `layout()` with flipped code-block containers, single-source-of-truth text-width geometry, `usesAutomaticRowHeights = false`, non-animated pixel-aligned visible row height reconciliation (`NSAnimationContext` `duration = 0`, never touching `tableView.bounds` inside `heightOfRow:`), and a bounded `NSCache` of styled `NSAttributedString`s (`AppKitMarkdownStyleCache`).
  - Upgraded `Benchmarks/run.sh` to a **balanced Latin-square 3-trial median runner** persisting full hardware, macOS, Swift toolchain, display Hz, git commit + dirty state, fixture SHA-256 hashes, Latin-square schedule, per-phase GPU avg/p95 ms, structured failure statuses, and raw per-trial JSON into `Benchmarks/RESULTS.md` and `Benchmarks/results.json`.
  - Added identical Darwin `clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)` main-thread CPU timing alongside unadjusted wall time across all three runners (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`), recorded terminal phase-crossing stalls before phase transitions, and snapshotted ZeroKit GPU timing and blank-frame counts cleanly at phase boundaries.
- **Hardened Missed-Refresh-Interval Accounting (`FrameTimingRing` + `Compositor` + `BenchShared.FrameStats`):**
  - Upgraded `FrameTimingRing.recordPresented(slot:time:expectedVsyncMs:)` and `FrameStats.compute` with finite/monotonic/overflow-safe estimated missed refresh interval accounting (`sum(floor(dt/vsync - 0.5))` for intervals `>= 1.5 * vsync`), generation-checked pipelined presentation slot attribution, `FrameTimingRing.reset()`, and `isIdleFinalFrame` gating in `Compositor.encode` so intentional 1.2s idle-suspend final frames never record false drops.
  - Added `testWave21FrameTimingRingExactMissedVSyncAccounting` covering 60/120 Hz stalls, exact `1.5x` boundaries, NaN/Inf/out-of-order rejection, active >5s stalls, idle baseline reset, and `reset()` (99/99 tests passing).

## [0.5.0] — 2026-12-25

- **Unified Composable `shadcn` Control Kit (`ZeroKitRecipes/Controls/ZeroKitComponents.swift`):**
  - Added canonical pure-`ZeroKitCore` macOS 27 / iOS 27 Liquid Glass components backed by `ZeroKitControlStateStore` (120 Hz spring store with guaranteed 0 Hz idle settle) and `ZeroKitLayoutScope`: `ZKCard`, `ZKButton` (`.primary`, `.secondary`, `.destructive`, `.ghost`, `.glass`), `ZKSwitch` (`ZeroKitOKLab` perceptual off→accent blend), `ZKSlider`, `ZKSegmented` (concentric spring pill), `ZKPopUp`, `ZKDisclosure` (120 Hz spring clip + opacity reveal), and `ZKTextField`.
- **Unified Cross-Platform Controller (`ZeroKitSceneController`) & Production `ZeroKitIOS` Parity:**
  - Added pure-`ZeroKitCore` `ZeroKitSceneController`, `ZeroKitFrameInput`, and `ZeroKitEdgeInsets` bridged by both `ZeroKitMacSceneControllerAdapter` (`ZeroKitCanvasView.setSceneController(_:)`) and `ZeroKitIOSSceneControllerAdapter` (`ZeroKitIOSCanvasView.setSceneController(_:)`) so apps can author one Metal scene and host it identically on macOS and iOS.
  - Upgraded `ZeroKitIOSCanvasView` with full `UITextInput` (CJK IME marked text, selection ranges, caret/firstRect geometry, `UITextInputStringTokenizer`, `UIEditMenuInteraction` Cut/Copy/Paste/Select All via `ZeroKitIOSMarkedTextInputDelegate`), opt-in `.rgba16Float` EDR (`enableEDR`), iPadOS `UIHoverGestureRecognizer` + hardware keyboard `pressesBegan` -> `KeyEvent`, and container-aware VoiceOver projection with persistent `UIAccessibilityElement` identity, `accessibilityActivate()`, and `accessibilityScroll(_:)`.
  - Split platform-pure `ZeroKitPixelOracle` out of `ZeroKitTestHarness.swift` and made `ZeroKitTestKit`'s `ZeroKitMac` dependency macOS-conditional so pixel/golden verification compiles cleanly on iOS as well.
- **Manifest-Driven CLI (`zerokit.json`), Resilient Discovery, & Real Generated Tests (`ZeroKitCLI`):**
  - `zerokit init` now writes a `zerokit.json` project manifest tracking installed blueprints + SHA-256 hashes, uses `@main` entrypoints so generated `Tests/` targets `@testable import` and verify the **real generated `AppController` / `MenuBarPopoverController`** (not a placeholder button), and wires smooth vertical touch scrolling into iOS `SettingsWindowBlueprint` starters.
  - `zerokit add` and `zerokit diff` are now `zerokit.json`-aware (omit `<DestDir>` or diff all tracked blueprints automatically) and `repoRootURL()` resolves cleanly via `ZEROKIT_ROOT`, `#filePath`, executable ancestors, or CWD.

## [0.4.0] — 2026-12-25

- **Modular Single-Source-of-Truth MSL Shaders & Specialized `uiSolidFragment` PSO:**
  - Modularized `ZeroKitShaderSource` into composable public sections (`sharedHeaderAndMath`, `sharedCorePasses`, `uiSolidFragmentSource`, `coreBody`) and deduplicated `ShowcaseShaders.swift` to inherit Core's shared structs, SDF math, Liquid Glass math, 6-mip blur pyramid, scroll-edge pocket, aurora, cutout, and solid UI shaders directly (**-739 duplicated MSL lines**).
  - Added a lean specialized `uiSolidFragment` PSO (`CompositorSharedResources.uiSolidPipeline`) with zero texture bindings and minimal register pressure, automatically batch-routed in `Compositor.encodeLayer` for Mode 0 solid/gradient/border UI runs whenever `RenderScene.allowFastSolidUIPath` is enabled.
  - Added zero-runtime-compile precompiled `MTLLibrary` & `MTLBinaryArchive` initializers to `ZeroKitShaderEffect` and `ZeroKitComputeKernel`.
- **First-Class Typography, Custom Fonts, Multi-Tone SF Symbols, & Rich Attributed Text (`ZeroKitTypography`):**
  - Added `ZeroKitFontDescriptor` (custom `.ttf`/`.otf` family names, real Apple **SF Mono**, **New York**, & **SF Pro Rounded** system designs, variable-font axes, italic, and OpenType tabular numerals `tnum`) and process-scoped `ZeroKitFontRegistry` (`registerFont(at:)` / `registerFont(data:)`).
  - Added pure-`ZeroKitCore` `ZeroKitAttributedText`, `ZeroKitTextSpan`, `ZeroKitAttributedLayout`, and `RenderContext.drawAttributedText(...)` with mixed fonts, colors, inline background pills, underlines, strikethroughs, and hit-testable link rects.
  - Added `ZeroKitSymbolRenderingMode` (`.monochrome`, `.hierarchical`, `.palette`, `.multicolor`) with `StyledSymbolRasterizer` wired in both `ZeroKitMac` (`MacSymbolRasterizer`) and `ZeroKitIOS` (`IOSSymbolRasterizer`) onto `.rgba8Unorm` color atlas pages.
- **O(log P) Indexed Piece Table & Lab3 Cache Hygiene:**
  - Upgraded `ZeroKitTextBuffer` (`locate`, `substring`, `lineStartOffset`, `lineAndColumn`) from linear piece scans to a lazily-maintained O(log P) cumulative prefix-sum index.
  - Fixed `Lab3_Markdown100MB`'s `measuredHeights` eviction loop so evicted blocks invalidate `chunks[c].exactSynced` and resync chunk prefix heights cleanly.
- **Clean Monolith Decompositions (Zero Breaking API Changes):**
  - Split `Compositor.swift` (`Compositor.swift` + `CompositorSharedResources.swift`), `RenderContext.swift` (`RenderContextTypes.swift` + `RenderContext.swift` + `RenderContext+Vectors.swift`), `ZeroKitCanvasView.swift` (`ZeroKitCanvasView.swift` + `ZeroKitCanvasView+TextAndAX.swift`), and `ZeroKitCLI` (`ZeroKitCLI.swift` + `BlueprintRegistry.swift` + `ProjectScaffolder.swift`).

## [0.3.0] — 2026-12-25

- **Universal First-Party `ZeroKitAgentInspect` (`ZeroKitMac` + `zerokit init`):**
  - Promoted `--agent-inspect` out of `ZeroKitShowcaseApp` into `ZeroKitMac` (`ZeroKitAgentInspect.runIfRequested` & programmatic `ZeroKitAgentInspect.inspect`), giving every macOS ZeroKit app headless 2× Retina PNG capture, scripted action playback (`step`, `click`, `diagnose_click`, `hover`, `drag`, `scroll`, `key` with IME-first Escape, `type`, `resize`, `record`), live `NSAccessibility` tree serialization, ghost-click occlusion diagnostics, and invariant assertions in one line.
  - Wired `ZeroKitAgentInspect.runIfRequested` into every `zerokit init` macOS starter (`window` and `menubar`) and added CI smoke verification.
  - Refactored `ZeroKitShowcaseApp/main.swift` to delegate to `ZeroKitAgentInspect.inspect`, removing ~400 lines of duplicated harness code.
- **P0 Safety, Lifecycle, & GPU Correctness Fixes:**
  - **Read-Only Markdown Protection (`Markdown100MBRecipe`):** Separated read-only user file indexing (`indexExistingFile(at:)`) from synthetic corpus generation so passing an existing caller `url:` never overwrites user files.
  - **iOS Lifecycle & Memory Hardening (`ZeroKitIOSCanvasView`):** Added `UIApplication.willResignActiveNotification`, `didEnterBackgroundNotification`, `didBecomeActiveNotification`, and `didReceiveMemoryWarningNotification` observers to halt all Metal command-buffer submissions in background, reclaim idle VRAM, release `RenderScene` geometry storage after encode, and remove Showcase's hardcoded `/ 1.55` Calendar pinch divisor from `ZeroKitIOSCanvasView`.
  - **Zero-Crash `Compositor` & SwiftUI Bridges:** Eliminated `fatalError`, `try!`, and force-unwrapped ring-buffer allocations in `Compositor` / `CompositorSharedResources`, included `cardVertexFunction` & `cardFragmentFunction` in `CacheKey` + PSO archive hashing, validated `scene.atlasGeneration == atlas.generation` on all `encode*` entrypoints, prevented committing blank frames if offscreen target allocation fails, and replaced `try!` in `ZeroKitCanvasRepresentable` & `ZeroKitIOSCanvasRepresentable` with graceful fallback views.
  - **No Ghost-Click Desync on Skipped Frames:** Gated `lastScene` publication, `sceneGeneration`, `isDirty = false`, and AX invalidation in both `ZeroKitCanvasView` and `ZeroKitIOSCanvasView` on `nextDrawable()` + `wasSubmitted == true`.
  - **IEEE-Safe Shaders & 2-Seed Cubic Bézier SDF:** Removed `-ffast-math` from `Scripts/compile-metallib.sh` and runtime fallback `MTLCompileOptions`, added bitwise `zkSanitize4` NaN/Inf guards across `.rgba16Float` Liquid Glass blur passes, and upgraded Mode 11 SubMode 4 Cubic Bézier SDF to refine the top 2 separated branch minima (eliminating wrong-branch misses on tight self-looping curves).
  - **Grapheme-Cluster Editing & RTL IME:** Added O(1) bounded-window grapheme cluster boundary helpers on `ZeroKitTextBuffer` wired into `LargeTextEditorBlueprint`, and fixed RTL IME `firstRect(forCharacterRange:)` width calculation in `ZeroKitCanvasView`.
  - **App Store Manifest & Toolchain Hygiene:** Added `Sources/ZeroKitCore/PrivacyInfo.xcprivacy` (`NSPrivacyAccessedAPICategorySystemBootTime` / `35F9.1`), aligned `Package.swift` to `swift-tools-version: 6.0` (Swift 5 language mode) for `BitwiseCopyable`, and refreshed `README.md` and `Sources/ZeroKitRecipes/README.md`.

## [0.2.5] — 2026-12-25

- **`withCardTransform` Perspective Parity (`RenderContext`):**
  - Matched `RenderContext.withCardTransform`'s `focalPx` (`max(5.2 * max(halfW, halfH), 900.0 * scale)`) and default `maxTiltRad` (`0.085`) 1:1 with `cardSurfaceVertex` so 3D-tilted card overlays lock onto the exact card plane without perspective skew.
- **`addCard` Media Fade, Clock-Epoch Guard, & Placeholder Alpha (`RenderContext` + Shaders):**
  - Added `mediaFade`, `mediaLoadedAt`, `mediaFadeNow`, `mediaFadeDuration`, and `skipMediaFade` to `RenderContext.addCard(...)`, backed by `RenderContext.resolveMediaFade(...)` with automatic mixed-epoch protection (`CACurrentMediaTime` uptime vs `CFAbsoluteTimeGetCurrent` from `TexturePool`).
  - Honored `tint.w` (`placeholderColor.w`) in `cardSurfaceFragment` across both `ZeroKitShaders.swift` and `ShowcaseShaders.swift` (fading cleanly to `1.0` as loaded artwork fades in).
- **`ZeroKitHeroTransition` Convenience Methods & `ZeroKitBackdropBlurView` 120 Hz Live Resize:**
  - Added `reverseInPlace(id:toRect:toRadiusPt:reduceMotion:)` and `recatchForward(id:toRect:toRadiusPt:reduceMotion:)` on `ZeroKitHeroTransition`.
  - Added an `inLiveResize` GPU `CATransform3D` mask-stretch fast path inside `ZeroKitBackdropBlurView` (`viewWillStartLiveResize` / `viewDidEndLiveResize`), avoiding per-frame WindowServer `CAGradientLayer` mask re-rasterization during live window resize.
- **Settings Liquid Glass Tint Sync:**
  - Synced `SettingsWindowBlueprint`'s Liquid Glass Tint slider with macOS System Settings' live `ctx.glassTintAmount`, wired live overrides across `ZeroKitShowcase`, and added a one-click `System` reset pill.

## [0.2.4] — 2026-12-25

- **Atomic Ordered Draw Groups & Dedicated `.pageTransition` Layer:**
  - Added `RenderLayer.pageTransition` (Layer 6, between `.overlay` and `.menuOverlay`/`.shellGlassChrome`) and widened `StagePerspective3D.layerMask` from `UInt8` to `UInt16` so shell layers retain full 3D perspective support.
  - Added `RenderContext.withOrderedGroup(layer:_:)` (`OrderedDrawGroupSlice`) with a lazy per-layer boundary stack so overlapping multi-card hero transitions composite `(UI → Cards → Glyphs)` strictly as atomic units without bleeding Card A's glyphs over Card B's surface, while preserving zero-overhead batching on standard layers and strict boundary isolation across nested/cross-layer groups.
  - Hardened `Compositor.encodeOffscreen*` and `encodeLayer` against geometry-released `RenderScene`s.
- **Velocity-Preserving Morphs & Bidirectional Multi-Flight `ZeroKitHeroTransition`:**
  - Preserved exact Double-precision `positionD` + `velocityD` across all 6 channels in `ZeroKitMorphGroup.resolve(..., seedFrom:)` for physically continuous cross-ID handoffs.
  - Added pure-`ZeroKitCore` bidirectional (`0 ↔ 1`), multi-flight interruptible `ZeroKitHeroTransition` state machine supporting simultaneous dismissing + presenting flights sorted back-to-front, mid-flight retargets preserving position & momentum, interactive dismiss scrubbing with stale-callback guards, optional Pass 0 `outgoingSnapshot`, non-finite geometry sanitization, and automatic settled-flight cleanup.
- **Smooth Scroll-Edge Pocket Horizontal Feather & Tahoe Floating Sidebar Support:**
  - Replaced the hard vertical `discard_fragment()` seam on inset scroll-edge pockets with a smoothstep horizontal feather (`edgeFeatherPx`, reusing `ScrollEdgePocketUniformsGPU.pad0` at 0 extra GPU bytes) and fixed the light-mode `smoothstep` edge order in both `ZeroKitShaders.swift` and `ShowcaseShaders.swift`.
  - Added `horizontalFeatherPt: Float = 16.0` to `ScrollEdgePocketConfig` / `setScrollEdgePocket` / `configureTopScrollEdgeEffect` and `floatingSidebar: Bool = false` to `configureTopScrollEdgeEffect(...)` (defaulting `leadingInsetPt = 0` for floating sidebars).
- **Built-In Slow-Motion Debugging (`ZeroKitDebug.animationTimeScale` & `debugTimeScale`):**
  - Added thread-safe `ZeroKitDebug.animationTimeScale`, `ZeroKitDebug.scaledPhysicsDelta(_:viewScale:)`, and per-view `debugTimeScale` on `ZeroKitCanvasView` (macOS, including live resize) and `ZeroKitIOSCanvasView` (iOS), removing the `1/240s` clamp floor inside `Spring1D.step` and `ScrollAxisState.step` so slow-motion (`3×`–`100×`) and fast-forward scale with exact proportionality.
- **7 New macOS Accent Appearance Themes & Unified macOS 27 Form Controls:**
  - Added 7 macOS System Accent-inspired full Dark/Light themes to `ZeroKitTheme.allPresets` (`irisPurple`, `sakuraPink`, `crimsonRed`, `amberOrange`, `solarGold`, `emeraldGreen`, `pacificTeal` — 12 presets total), harmonious theme-tinted living backdrops, live Command Palette & `zerokit init --theme` support, and theme accent propagation into `MacOSControlMetrics`.
  - Upgraded `FormControlsBlueprint` and `SettingsWindowBlueprint` toggles & sliders to calibrated macOS 27 oblong capsule geometry with refractive Liquid Glass `LiftLayer` drag lenses, and fixed Showcase synced-era top tab bar text/pill polarity on light eras (1984 Classic / 1997 Platinum / 2001 Aqua) in Dark Mode.
  - Upgraded `ctx.addCubicBezier` to Mode 11 SubMode 4 single-quad analytical GPU SDF with capped sub-linear zoom scaling in `InfiniteCanvasNodeGraphBlueprint`, added CJK/IME + right-click context menu to `LargeTextEditorBlueprint`, and added footer Inspector trigger + Accessibility diagnostics to `ZeroKitInspectorOverlay`.

## [0.2.3] — 2026-12-25

- **`RenderContext` Layering, Scoped Clip/Opacity, & GPU Rigid-Body Scaling:**
  - Fixed `RenderContext.addCard` (plus `addAppleWindowMaterial`, `addCrystalSphere3D`, `addSkySmoke`, `addLiquidField`, `addLiquidMetaball`, `addBezierRibbon`, `LiquidGlassMorphField.draw`, and `addMacSpinner`) defaulting to non-optional concrete layers that overrode `ctx.activeLayer` / `ctx.withLayer(...)`.
  - Added scoped `ctx.withClip(_:_:)` (intersecting with active clips across primitives, `appendCardCommand`/`appendUIInstance`, cutouts, `withSubCanvas`, and `HitRegion`s, and pruning fully clipped glass from the blur pyramid) and `ctx.withOpacity(_:_:)` (multiplying across UI, glass, cards, Retina text, SF Symbols, progress rings, and suppressing hidden default focus rings).
  - Added `scale: Float = 1.0` to `ctx.withRigidBody(offsetPt:pivotPt:angleRad:scale:_:)` with zero extra GPU struct bytes (`xform = (pivotPx, scale*sinA, scale*cosA)`), closed-form nested similarity composition, exact local-space rotated clipping (`isClippedDual` + `HitRegion.localClipRectPt`), consistent sub-`0.001` scale collapse, Mode 4/Mode 10 liquid SDF tracking + `subCanvasOffsetPt`, and `HitRegion.screenBoundingRectPt`/`screenCenterPt` parity across macOS & iOS interaction/AX consumers.
- **Double-Click Titlebar Zoom Guard (`ZeroKitCanvasView`):**
  - Added window- and gesture-scoped recent control click tracking (`recordInteractiveControlClick` / `shouldSuppressWindowDragDoubleClick`) so rapidly double-clicking a gliding or disappearing titlebar/toolbar button never triggers accidental `window.performZoom(nil)` / `miniaturize(nil)`.
- **One-Shot Navigation Snapshots (`snapshotSceneTexture`):**
  - Added `Compositor.snapshotSceneTexture()` (zero-stall Pass 0 `sceneTex` GPU blit), `Compositor.snapshotSceneTexture(from:)` (standalone Pass 0 render with strong semaphore capture, full `collectRetainedRefs`, and defensive geometry/atlas-generation guards), and `ZeroKitCanvasView.snapshotSceneTexture()` (automatic fallback rebuild when `lastScene?.releaseGeometryStorage()` ran on production onscreen frames).
- **Test Harness & Agent Inspector Parity:**
  - Aligned `ZeroKitTestHarness.pressKey` and `ZeroKitShowcase --agent-inspect` with `ZeroKitCanvasView`'s IME-first Escape precedence and modal Z-order filtering.

## [0.2.2] — 2026-12-25

- **Multi-Window GPU Resource Sharing (`ZeroKitSharedPool`):**
  - Hardened `CompositorSharedResources` (aliased as `ZeroKitSharedPool`) with lock-protected idle-volatile transitions, synchronized `GlyphAtlas` `symbolRasterizer` / `cachedGlyphCount` access, shared `TexturePool` (`sharedTexturePool(maxBudgetMB:)`), `poolStats()` telemetry, `makeIsolated(for:)`, and explicit `sharedPool:` injection across `Compositor`, `ZeroKitCanvasView`, `ZeroKitIOSCanvasView`, and `ZeroKitPopoverViewController`.
  - Fixed `TexturePool` cancellation deadlock (`Task.cancel()` moved outside lock) and iOS `ZeroKitIOSCanvasView` `wakeFromIdleMemoryReclaim()` reactivation.
- **`FlexLayout` v2 (`flex-wrap`, Intrinsic CoreText Sizing, & Automatic RTL Mirroring):**
  - Added `FlexWrap.wrap` (horizontal & vertical multi-line wrapping with `crossGap`), iterative CSS Flexbox §9.7 min/max constraint redistribution, `LayoutBox.text(...)` / `LayoutTextSpec` intrinsic text measurement via `RenderContext.computeLayout(_:in:isRTL:)` (matching `drawWrappedText` line-height/spacing & Dynamic Type `textScale`), and automatic `isRTL` mirroring across rows, wrapped lines, vertical columns, and grids.

## [0.2.1] — 2026-12-25

- **Blueprint #15 (`FormControlsBlueprint`):** Added copy-and-own pure-`ZeroKitCore` native form controls & spring-animated `DisclosureCard` (grouped `FormCard`, `Spring1D` + `ZeroKitOKLab` toggles, continuous/stepped slider with VoiceOver `handleSliderStep`, spring-gliding segmented picker, PopUp trigger exposing `lastPopUpAnchorRectPt`, primary/secondary/destructive buttons, bounded vertical `ScrollAxisState` with focus auto-scroll, and automatic `ctx.drawsDefaultFocusRing`). Also live in `ZeroKitShowcase`'s **Blueprints** gallery.
- **Menu Bar + Popover Starter (`zerokit init --template menubar`):** Scaffolds a standalone compiling 120 Hz Metal macOS menu bar utility wiring `NSStatusBar` + `NSPopover`, `ZeroKitPopoverViewController(backdropBlurView:)`, live `ZeroKitBackdropBlurView(tracksLuma: true, windowServerAware: true)`, anchored pure-Metal menus (`openAnchoredGlassMenu`), dynamic popover height sync, and an owned copy of `FormControlsBlueprint`.
- **`ZeroKitPopoverViewController(backdropBlurView:)`:** Optionally mounts `ZeroKitBackdropBlurView` directly behind `ZeroKitCanvasView` inside a container view and automatically forwards `tracksLuma` luminance readings to `canvasView.setExternalBehindWindowLuma(...)`.
- **`LiquidGlassMorphField` & Lab 7 Polish:** Fixed bottom drop-shadow clipping via asymmetric Mode 10 shadow-aware auto-bounds (`>= 40 pt` bottom padding) and made both `Multi-Field SDF #1` and `Field #2` interactive with expanding luminous capillary ripples.
- **Xcode 26.3 CI Hardening:** Broke 4 chained `SIMD4<Float>` / SwiftUI `ForEach` expressions to prevent Swift type-checker timeouts on `macos-15` runners, fixed `zerokit doctor --json` schema parsing, added workflow concurrency cancellation, and hardened GPU-less CI test fallbacks.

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
