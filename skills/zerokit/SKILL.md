---
name: zerokit
description: Build native macOS & iOS Metal UIs directly on a 1-NSView / 1-UIView Metal canvas (ZeroKitCore + ZeroKitMac / ZeroKitIOS) without AppKit/UIKit/SwiftUI view hierarchies. Use when building GPU-rendered interfaces, Liquid Glass, virtualized 100k/100MB lists, 120Hz live resize, composable shadcn-style Metal controls, rich typography, or swipe/physics choreography.
---

# ZeroKit UI — Direct-to-Metal UI for macOS & iOS (`Radix + shadcn/ui for Metal`)

## Philosophy & 4-Layer Model (Input → Behaviors → Skins (`ZeroKitUI`) → Blocks)
Hosts deliver events, headless behaviors in `ZeroKitCore` own values, keyboard and rollback, skins only draw, and blocks compose them. **Before writing a custom-looking control, read `Docs/BEHAVIORS.md`:** store the behavior, pass it the exact rect the skin drew, persist on `.isCommitted`, and route Escape and `cancelActiveGestures()` to the live drag. Working example: `swift run zerokit add behaviors-proof <DestDir>` (`BehaviorsSkinProofBlueprint`, one state driving four skins).

ZeroKit = **Direct-to-Metal UI for macOS & iOS (`Radix + shadcn/ui for Metal`)**. Own every pixel of your app — from full-window chrome to 120 Hz canvases — while plugging cleanly into native OS services (IME, VoiceOver, menus, file panels) and AI-verifiable testing:
1. **Share the core (`ZeroKitCore` + `ZeroKitMac` / `ZeroKitIOS`):** Import as a real SwiftPM dependency — **never copy-paste or fork per app**. Owns the GPU compositor, modular shaders, specialized solid PSO, glyph/symbol atlas, typography (100% public CoreText; zero private SPI), `BackdropConfig` (`ctx.backdrop`), one `TextEditorState`/IME engine, `TextFieldGroup`, focus/Tab/Escape routing, lazy `NSAccessibility`/`UIAccessibility` projection, hit-testing, universal `--agent-inspect`, and scroll/spring physics. Low-level GPU ABI is gated behind `@_spi(ZeroKitGPU)`.
2. **Use `ZeroKitUI` (`Sources/ZeroKitUI/Components/`) either as a SwiftPM library OR copy-and-own (`zerokit add`):** Contains **15 reusable pure-`ZeroKitCore` components** (`Controls/`: `ButtonAtom`, `ToggleAtom`, `SliderAtom`, `ChoiceGroupAtom`, `TextInputAtom`, `DisclosureAtom`, `DialogPopoverAtom`, `ComboboxAtom`, `MaterialAtom`; `Chrome/`: `WindowToolbar`, `LiquidGlassTabBar`, `FloatingSidebar`, `CommandPalette`, `SplitView`, `GlassEffectContainer`) plus unified `ControlStateStore` / `LayoutScope` and stateless immediate-mode `MacOSControls.draw*` (including `drawGlassToolbarButton` / `drawGlassToolbarGroup`). **Always compose from these canonical primitives rather than hand-rolling buttons, sliders, or sidebars.** Running `swift run zerokit add <slug> <DestDir>` automatically bundles required companions (`ControlStateStore.swift`, `MacOSControls.swift`, `ButtonAtom.swift`) so copied files compile standalone against `ZeroKitCore` alone.
3. **Copy-and-own full-screen blocks (`Sources/ZeroKitBlocks/`):** Copy-and-own full-feature screen modules live in an **internal** target (NOT exported by `import ZeroKitUI`; discover live inventory via `swift run zerokit blocks list`). Scaffold a full app with `swift run zerokit init <App> <Dir> --block <slug> --theme <preset>` or copy a block into your repo with `swift run zerokit add <slug> <DestDir>` (tracked in `zerokit.json`, upgradable via `zerokit diff`, verified via `ControlContracts` + `zerokit verify`).
4. **Liquid Glass, Polarity & Atomic `Ink` discipline:**
   - Call `ctx.addLiquidGlass(rect, radiusPt:)` with default `tint: nil, border: nil` (macOS 27 analytical specular + outer bevel; `increaseContrast` border is added automatically).
   - Always resolve foregrounds with atomic `ctx.ink(_:on:)` / `ctx.glassInk(.primary)` / `ctx.glassInk(.secondary)` (`ctx.adaptiveGlassInk(...)` for behind-window chrome) and draw via `ctx.drawText(..., ink:)`, `ctx.drawSymbol(..., ink:)`, or one-call `ctx.drawLabel(_:in:style:ink:alignment:)`. Atomic `Ink` binds color + `GlyphVibrancy` together and auto-falls back cleanly under `reduceTransparency`.
   - Always read `ctx.palette.isLight` (NEVER `ctx.hostIsLightMode`) inside UI components and blocks so custom themes and historical eras stay legible.

## UI Quality & Anti-Slop Discipline (Mandatory for Visual Changes)
1. **Compose from canonical primitives first:** Reach for `ButtonAtom`, `ToggleAtom`, `SliderAtom`, `ChoiceGroupAtom`, `TextInputAtom`, `MacOSControls`, `WindowToolbar`, `FloatingSidebar`, `SplitView`, or `CommandPalette` before drawing custom `addRect` + `registerHit` controls.
2. **Extend a canonical component** when it lacks a reusable capability (e.g. `ButtonAtom(..., customFill:)`), rather than hand-rolling a one-off copy.
3. **Use atomic `Ink` and measured labels:** Prefer `ctx.glassInk(...)` / `ctx.ink(_:on: .filled(bg))` and `ctx.drawLabel(_:in:style:ink:alignment:)` over manual `midY - N` / `minY + N` centering math.
4. **Run executable gates:** Run `swift run zerokit lint` (silent when clean) and `swift run zerokit verify` (runs `zerokit lint` + `swift test` + `--agent-inspect --assert-invariants`, including `RenderScene.auditInvariants()` polarity & ghost-click checks).
5. **Inspect Light AND Dark screenshots before calling UI work done:** Render and visually verify changed screens in both Light and Dark appearances (plus hover/pressed/focused states where relevant).
6. **Keep screens restrained:** No nested cards inside cards, no decorative telemetry clutter, no emoji used as UI icons (use SF Symbols), and no redundant copy competing for hierarchy.

## Host Composition: One Unified Canvas vs. Mixing AppKit/UIKit
Own each window or surface in **one unified `ZeroKitCanvasView` (macOS) / `ZeroKitIOSCanvasView` (iOS)** rather than stacking transparent ZeroKit canvases over `NSView` / `UIView` / `CALayer` / `AVPlayerLayer` hierarchies. If a surface keeps needing bridges between AppKit/UIKit and ZeroKit (host backdrop capture, multi-canvas sync, stacked transparent overlays, or fighting responder chains), switch that surface cleanly to ZeroKit instead of trying to synchronize two compositors:
- **Live video + Liquid Glass HUD (macOS & iOS):** Stream zero-copy `420v` NV12 frames straight into Metal via `VideoTextureProvider.attachExternal(slotKey:mediaID:player:item:)` + `currentTextures(for:mediaID:hostTime:)`, render them in Pass 0 with `ctx.addCard(..., videoFrame:)`, and draw `ctx.addLiquidGlass(_:radiusPt:)` overlays in the same frame (scoped with `ctx.withSubCanvas` / managed by `OverlayManager`) — zero `AVPlayerLayer`, zero `CALayer.render(in:)` CPU readback, and same-frame GPU refraction (up to 120 Hz on supported displays when actively rendering).
- **ZeroKit-over-ZeroKit panels (macOS):** Share live GPU scene textures across sibling canvases in the same window (compatible Metal device) with `ZeroKitBackdropShare` (`sharedBackdropPublisher` / `sharedBackdropSource`).
- **Floating panel over real AppKit or desktop content (macOS):** Use `ZeroKitBackdropBlurView` (`CABackdropLayer` + `tracksLuma`, setting `windowServerAware = true` for behind-window/desktop sampling) or `ZeroKitBehindWindowMode.material(_:)`.
- **Blurred / ambient media backdrops:** Live `CVMetalTextureCache` video textures have `mipmapLevelCount == 1`, so avoid single-pass mip blurs in card shaders — use `ctx.aurora` + `TexturePool.Entry.ambientPrimary` / `ambientSecondary` for procedural media-derived ambience, `ctx.addMaterial(...)` for a shared 6-mip `.rgba16Float` blur over scene content, or a custom `CompositorRenderHooks.preGlass` / `ShaderEffect` pass.

**Source of truth:** When ZeroKit is present in the workspace, **read the canonical source files directly** instead of relying on prose summaries:
- macOS host view, resize lock, events, IME (`ZeroKitTextInputDelegate`), drag-and-drop, automatic XDR EDR (`autoEnableEDROnXDRDisplays` / `enableEDR`), live system accent & glass opacity, overlay scrollbar, `performKeyEquivalent`, and full-bleed unified-toolbar chrome (`ZeroKitWindow.enableUnifiedToolbarChrome(bandHeightPt:)`): `Sources/ZeroKitMac/ZeroKitCanvasView.swift`, `Sources/ZeroKitMac/ZeroKitCanvasView+TextAndAX.swift`, `Sources/ZeroKitMac/ZeroKitSwiftUIBridge.swift`
- Universal first-party headless inspector (`ZeroKitAgentInspect.runIfRequested`, programmatic `inspect`, and multi-scene `runScenes(_:)` supporting `--scene <name|all>` and `--hover`): `Sources/ZeroKitMac/ZeroKitAgentInspect.swift`
- Headless reusable macOS single-line & wrapped multiline `<textarea>` text field controller (`ZeroKitTextFieldController`, backed by `TextEditorLayout`) plus cross-platform multi-field `TextFieldGroup` (macOS `ZeroKitTextFieldGroupMac.swift` + iOS `ZeroKitIOSTextFieldGroupDelegate`, supporting `isSecure` and inspector-only `redactInInspector`): `Sources/ZeroKitCore/Behaviors/TextFieldGroup.swift`, `Sources/ZeroKitMac/ZeroKitTextFieldController.swift`, `Sources/ZeroKitMac/ZeroKitTextFieldGroupMac.swift`, `Sources/ZeroKitIOS/ZeroKitTextFieldGroupIOS.swift`
- Cross-canvas GPU Liquid Glass backdrop hub (`ZeroKitBackdropShare`): `Sources/ZeroKitMac/ZeroKitBackdropShare.swift`
- Pure-Metal Liquid Glass context & anchored menus (`ZeroKitContextMenuOverlay`, `openAnchoredGlassMenu`): `Sources/ZeroKitMac/ZeroKitContextMenu.swift`
- Unified cross-platform scene controller (`ZeroKitSceneController`, `ZeroKitFrameInput`, bridged across macOS & iOS via `setSceneController(_:)`): `Sources/ZeroKitCore/Input/ZeroKitController.swift`
- Shared interaction kernel (`FocusCoordinator.resolveKey` roving focus groups, RTL & buffered typeahead shared identically across Mac, iOS, TestKit, and AgentInspect; `CollectionNavigation` + `TypeaheadState` index movement for any list or grid; pure-value headless `SliderBehavior`, `ToggleBehavior`, `ChoiceGroupBehavior`, `DisclosureBehavior`, `ComboboxBehavior`, `ResizeBehavior` (divider and column resize with double-click reset and Escape rollback), `CheckState`, `ControlOrientation`; `OverlayManager` with `PopoverAlignment` + `availableSizePt` shrink): `Sources/ZeroKitCore/Behaviors/FocusCoordinator.swift`, `CollectionNavigation.swift`, `ControlBehaviors.swift`, `ResizeBehavior.swift`, `DragSession.swift`, `InteractionResult.swift`, `ZeroKitOverlayManager.swift` (reference: `Docs/BEHAVIORS.md`)
- Zero-copy biplanar 420v NV12 hardware video bridge (seamless `AVPlayerLooper` slots + caller-owned `attachExternal` & non-looping `start(..., loop: false)`): `Sources/ZeroKitCore/Media/VideoTextureProvider.swift`
- Declarative keyboard shortcut router (`ShortcutRouter` / `KeyChord`), multi-select & marquee lasso engine (`SelectionModel`), and coalesced undo/redo history (`UndoStack`): `Sources/ZeroKitCore/Input/ZeroKitShortcutRouter.swift`, `Sources/ZeroKitCore/Behaviors/ZeroKitSelectionModel.swift`, `Sources/ZeroKitCore/Input/ZeroKitUndoStack.swift`
- Headless resizable/collapsible split pane (`SplitLayout`), infinite-canvas camera (`CanvasCamera`), & magnetic alignment/smart-guide solver (`SnapEngine`): `Sources/ZeroKitCore/Layout/ZeroKitSplitLayout.swift`, `ZeroKitCanvasCamera.swift`, `ZeroKitSnapEngine.swift`
- First-class typography (`FontDescriptor`, custom `.ttf`/`.otf` `FontRegistry`, real SF Mono / New York / SF Pro Rounded, `tnum` tabular digits, `AttributedText` rich spans & clickable links, `CanvasSymbolRenderingMode` multi-tone RGBA SF Symbols) & `O(log P)` indexed UTF-16 piece-table (`TextBuffer`): `Sources/ZeroKitCore/Typography/ZeroKitTypography.swift`, `Sources/ZeroKitCore/Typography/GlyphAtlas.swift`, `Sources/ZeroKitCore/Typography/ZeroKitTextBuffer.swift`
- Production iOS host view (1-`UIView` ProMotion, full `UITextInput` CJK IME + `UIEditMenuInteraction`, `.rgba16Float` EDR, iPadOS hover & hardware keyboard, background GPU-submission halt + memory-warning reclaim, haptics, Dynamic Type, persistent container-ordered VoiceOver): `Sources/ZeroKitIOS/ZeroKitIOSCanvasView.swift`, `Sources/ZeroKitIOS/ZeroKitIOSCanvasView+InputAndAX.swift`
- Modular macOS controller capability protocols (`ZeroKitMacSceneHost`, `ZeroKitPointerInputHandling`, `ZeroKitScrollInputHandling`, `ZeroKitKeyboardInputHandling`, `ZeroKitTextInputHosting` with 1-line `textFieldGroup` auto-wiring, `ZeroKitAccessibilityHosting`, `ZeroKitDesktopChromeHosting`, `ZeroKitDragDropHosting`, composed as `ZeroKitPageController`) & font/symbol resolvers (`MacFontResolver`, `MacSymbolRasterizer`): `Sources/ZeroKitMac/ZeroKitPageController.swift`
- Accessibility bridge (lazy AX tree, custom actions, `announce(_:)`, & macOS VoiceOver Custom Rotors `ZeroKitAXRotorKind`): `Sources/ZeroKitMac/ZeroKitAccessibilityBridge.swift`
- Behind-window glass, `ZeroKitPopoverViewController`, & `ZeroKitBackdropBlurView` (`SurfaceMaterial` bridge via `apply(_:)` + `ZeroKitBehindWindowMode.material(_:)` + `CABackdropLayer.tracksLuma` cross-composition vibrancy): `Sources/ZeroKitMac/ZeroKitBehindWindowBackdrop.swift`, `ZeroKitPopoverViewController.swift`, `ZeroKitBackdropBlurView.swift`
- Frame graph, draw calls, first-class textured rounded-rect quads (`ctx.addTexture(..., contentMode:, alphaMode:, retainedRefs:)` with squircle clipping, `withOrderedGroup`, & `cmdBuf.addCompletedHandler` lifetime retention), programmable optical `SurfaceMaterial` & `MaterialBlendMode` (`ctx.addMaterial(...)` Mode 12 + `SurfaceMaterial.lerp`), scoped `withClip` / `withOpacity` / `withOrderedGroup` / `withTransform(scale:)`, analytical GPU vectors (`addLine`/`addPolyline`/`addCubicBezier`/`addArc` with dashes/`addProgressRing`/`addAreaFill`/`addSparkline`/`addTriangle`/`addConvexPolygon`), Liquid Glass EDR specular catch-lights, `HitRegion`, `GlyphVibrancy`, `diagnoseClick`: `Sources/ZeroKitCore/Compositor/SurfaceMaterial.swift`, `RenderContext.swift`, `RenderContextTypes.swift`, `RenderContext+Vectors.swift` (and composable design tokens `Theme`, `Theme.monochrome`, `ControlSurfaceTokens`, `ColorPalette`, `Ink`, `OKLab`, `concentricRadius`, `ctx.theme` in `Sources/ZeroKitUI/DesignSystem/`)
- Multi-pass Metal compositor, `CompositorSharedResources` (specialized zero-texture `uiSolidFragment` PSO, hardened `FrameTimingRing`), XDR-safe `CompositorRenderHooks` (`pass.activePixelFormat`, `pass.isEDR`, `pass.makeLoadRenderPassDescriptor()`, `pass.validateTargetFormat`, `CompositorFormatPipelineCache`, `CompositorFormatTextureCache`), exact macOS 27.2 XDR EDR `.rgba16Float` (`appleGlassXDRFactor`), `snapshotSceneTexture()`, & PSO binary archive: `Sources/ZeroKitCore/Compositor/Compositor.swift`, `CompositorSharedResources.swift`
- Precompiled custom MSL fragment passes (`ShaderEffect`) & GPU compute kernels (`ComputeKernel` + `StorageBuffer<Element: BitwiseCopyable>`): `Sources/ZeroKitCore/Compositor/ZeroKitShaderEffect.swift`, `Sources/ZeroKitCore/Compositor/ZeroKitComputeKernel.swift`
- Modular core MSL shaders (`ZeroKitShaderSource`, IEEE-safe `-fno-fast-math`, `uiSolidFragment`, `uiLiquidGlassFragment`, `uiLensFragmentSource`, SDF shapes, 2-seed cubic Bézier & Mode 11 vectors, shadows, lean textured quads, glyphs): `Sources/ZeroKitCore/Shaders/ZeroKitShaders.swift` (and `ZeroKitUI` instanced 3D `MediaCard`, `BezierRibbon`, `LiquidField`, & `Aurora` shaders in `Sources/ZeroKitUI/Shaders/ZeroKitUIShaders.swift`)
- Springs (`Spring1D.retune(response:dampingFraction:)`), macOS/iOS scroll rubber-banding (`ScrollPhysicsProfile`, `applyShelfScrollWithAlignedSnap`), & 120 Hz shared-element / bidirectional hero transitions (`MorphGroup` with live `setTiming` retuning + `isSettled(id:)`, `HeroTransition`, `LiquidGlassMorphField`): `Sources/ZeroKitCore/Physics/SpringPhysics.swift`, `Sources/ZeroKitCore/Physics/ZeroKitMorph.swift`
- Zero-collision `LayoutInsets` & `DirectionalInsets`, Flexbox v2 (`flex-wrap`, intrinsic CoreText sizing, `isRTL`) + `computeAutoGrid` + `MasonryLayout` + `VirtualListLayout`: `Sources/ZeroKitCore/Layout/FlexLayout.swift`
- Headless verification & executable interaction contract suite (`TestHarness`, `ControlContracts`, platform-pure `PixelOracle` with golden PNG diffing & diff heatmaps, `.rgba32Float` `ShaderProbe`): `Sources/ZeroKitTestKit/ZeroKitTestHarness.swift`, `ControlContracts.swift`, `ZeroKitPixelOracle.swift`, `ZeroKitShaderProbe.swift`
- Manifest-driven (`zerokit.json`) `shadcn`-style SwiftPM CLI (`swift run zerokit init [--template window|menubar] | add [--dry-run] [--json] | diff | lint [--json] | components | blocks | verify | docs | doctor | checklist`): `Sources/ZeroKitCLI/ZeroKitCLI.swift`, `BlueprintRegistry.swift`, `ProjectScaffolder.swift`, `ZeroKitManifest.swift`
- Standalone copy-and-own components (`Sources/ZeroKitUI/Components/Controls/` & `Chrome/`), unified `ControlStateStore` + `LayoutScope` (`ControlStateStore.swift`), stateless immediate-mode macOS 27 controls (`MacOSControls.draw*` with popover-safe `LiftLayer` glass lenses in `MacOSControls.swift`), and full-screen blocks (`Sources/ZeroKitBlocks/`, internal target; run `swift run zerokit blocks list`): zero AppKit/UIKit/SwiftUI!
- Forensic failure log & production gotchas: `Docs/BUILD_LOG.md`, `Docs/METAL_UI_GOTCHAS.md`

**Autonomous verification loop (`swift run zerokit` + `ZeroKitTestKit` + universal `ZeroKitAgentInspect` + MCP):** After editing any ZeroKit scene, shader, or control, verify deterministically without brittle pixel-only guesswork:
- Offline CLI (`zerokit.json`-aware): `swift run zerokit init <App> <Dir> --block <slug> --theme <preset>`, `swift run zerokit add <slug> <DestDir>`, `swift run zerokit diff`, `swift run zerokit lint [--json]`, `swift run zerokit verify --json`, `swift run zerokit doctor`, `swift run zerokit checklist`.
- Shader math oracle (`ShaderProbe`): render live `ZeroKitShaderSource.source` helpers or custom MSL into `.rgba32Float` and assert exact signed floats in XCTest.
- Swift test harness (`import ZeroKitTestKit`): `TestHarness` drives headless Retina clicks, drags, phase-accurate trackpad scrolls, Tab focus cycling, IME text input, and built-in ghost-click / focus-ring / bounce-stutter / AX / 120 Hz encode invariant audits on ANY `ZeroKitPageController` or `ZeroKitSceneController`.
- Universal headless CLI (built into every app via `ZeroKitAgentInspect.runIfRequested` in `main`): `swift run MyApp --agent-inspect --assert-invariants --screenshot /tmp/out.png` (supports `--actions` JSON for `step`, `click`, `hover`, `drag`, `scroll`, `resize`, `type`, `key`, `diagnose_click`, `record`; each `actionLog` entry lists the semantic `changes` it caused, and a drag no control claims reports `"accepted": false`).
- Universal MCP wrapper: `Scripts/zerokit-mcp.py` (`zerokit_inspect`, `zerokit_diagnose_click` — pass `binary` or set `ZEROKIT_APP_BINARY` to inspect any ZeroKit app, not just Showcase).

If this skill is installed standalone without the ZeroKit repo cloned, read `references/metal-invariants.md` for the critical implementation formulas.

---

## Minimal Cross-Platform Controller (`ZeroKitSceneController` + Atoms)

```swift
import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import simd

@MainActor
final class MyScene: ZeroKitSceneController {
    let controls = ControlStateStore()
    var count = 0
    var enabled = ToggleBehavior(id: "sw_en", isOn: true)
    var switchTrack: CGRect = .zero

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        controls.step(dt: dt)
    }

    func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {
        ctx.backdrop.style = .solid
        ctx.drawsDefaultFocusRing = true
        let root = LayoutBox(id: "root", axis: .vertical, gap: 12, padding: .all(24), width: 340, children: [
            LayoutBox(id: "card", axis: .vertical, gap: 10, padding: .all(14), align: .stretch, children: [
                LayoutBox(id: "sw", height: 34),
                LayoutBox(id: "btn", height: 36)
            ])
        ])
        let ui = LayoutScope(ctx: ctx, root: root, in: CGRect(origin: .zero, size: input.viewportPt))
        ctx.addRect(ui.rect("card"), radiusPt: ctx.themeRadius(14), fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.75, layer: .baseChrome)
        // Drawing only reads behaviors; `state:` adds presentation springs. Store the returned track for hit-testing.
        switchTrack = ToggleAtom.drawSwitch(into: ctx, behavior: enabled, label: "Enabled", rectPt: ui.rect("sw"), state: controls, isFocused: input.focusedID == enabled.id, layer: .baseChrome)
        ButtonAtom.draw(into: ctx, id: "btn_inc", title: "Clicks: \(count)", symbol: "bolt.fill", variant: .primary, rectPt: ui.rect("btn"), isHovered: input.hoveredID == "btn_inc", isFocused: input.focusedID == "btn_inc", isDisabled: !enabled.isOn, layer: .baseChrome)
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id == enabled.id { enabled.toggle() } // Row click, keyboard, VoiceOver
        if id == "btn_inc", enabled.isOn { count += 1 }
    }

    // Returning `true` claims the pointer on macOS and iOS: `handleAction` will not also fire.
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        enabled.handlePointerDown(at: pointPt, hitRect: switchTrack)
    }
    func handlePointerDrag(pointPt: CGPoint) {
        enabled.handlePointerDrag(to: pointPt, travelPt: MacOSControls.switchThumbTravelPt)
    }
    func handlePointerUp(pointPt: CGPoint, cancelled: Bool) {
        enabled.handlePointerUp(cancelled: cancelled) // `.isCommitted` → persist or record undo
    }
}
// Host on macOS: canvasView.setSceneController(MyScene())
// Host on iOS:   iosCanvasView.setSceneController(MyScene())
// Enable universal --agent-inspect in main(): ZeroKitAgentInspect.runIfRequested(makeController: { ZeroKitMacSceneControllerAdapter(MyScene()) })
```

### Custom Metal Render Passes (`CompositorRenderHooks`)

Inject custom Metal passes into `ZeroKitCanvasView.renderHooks` or `ZeroKitIOSCanvasView.renderHooks` so Liquid Glass refracts your own 3D/compute scene with zero texture copies:

```swift
canvasView.renderHooks = CompositorRenderHooks(
    preGlass: { pass in
        // Drawn into pass.sceneTexture (or targetTexture) BEFORE the 6-mip Liquid Glass blur pyramid.
        let dst = pass.sceneTexture ?? pass.targetTexture
        return customRenderer.encode(into: dst, commandBuffer: pass.commandBuffer, viewportPx: pass.viewportPx)
    },
    postGlass: { pass in 0 }, // After Liquid Glass & chrome, before overlays
    overlay:   { pass in 0 }  // Final pass on top of pass.targetTexture
)
```

---

## The 14 Non-Negotiable macOS / Metal Invariants

Violating any of these causes frame drops, resize jitter, memory leaks, or broken macOS integration:

1. **Zero AppKit/UIKit/SwiftUI in your core module:** Keep layout, physics, text state, shaders, and rendering pure Swift + Metal + CoreText (`ZeroKitCore` / `ZeroKitUI`). Isolate `NSWindow`/`NSView`/`NSEvent`/`NSTextInputClient`/`NSAccessibility` in `ZeroKitMac` and `UIView`/`UITextInput`/`UIAccessibility` in `ZeroKitIOS`.
2. **Synchronous live resize (`presentsWithTransaction`):** During `inLiveResize`, latch `metalLayer.presentsWithTransaction = true`, step animations at real wall-clock `dt`, and submit inside `CATransaction` (`ZeroKitCanvasView.presentAtomically`). Never swap to async presentation during drag-resize or edges will rubber-band/tear.
3. **256 px bucketed offscreen targets:** Round `sceneTex` and `glassMipTex` up to 256 px buckets (`Compositor.swift`) so dragging a window edge allocates zero new Metal textures per frame.
4. **True `0 Hz` idle, App Nap release & the ~193 MB AGX caret trap:** Pause `CADisplayLink` whenever `!isDirty && !ctrlAnimating && !scene.isAnimating`. Settle blinking text carets after ~10.6 s of inactivity, release the `.latencyCritical` App Nap exemption `1.5 s` into idle, and mark offscreen/atlas textures `MTLPurgeableState.volatile` (`Compositor.enterIdleMemoryReclaim`) so macOS reclaims GPU driver heap. Always call `compositor.atlas.beginFrame()` on both macOS and iOS hosts before each frame. Reset `lastPhysicsStepTime` on cold wake to avoid a 50 ms first-frame jump.
5. **Never allocate per-frame glyph or symbol entries during animation:** Keep `pointSize` fixed for animated SF Symbols and animate size purely on the GPU via `drawSymbol(..., drawScale:)`. Retain every `CTFont` keyed by `ObjectIdentifier` in `GlyphAtlas` so freed fallback fonts cannot alias new addresses.
6. **`.rgba16Float` NaN mip trap, `-fno-fast-math`, & XDR hook format safety:** Compile shaders with `-fno-fast-math` (`Scripts/compile-metallib.sh`) and sanitize RGB with bitwise `zkSanitize4` / `isfinite` before writing to `.rgba16Float` targets — a single NaN poisons the entire 6-mip 13-tap Gaussian blur pyramid into a permanent black box. Because `ZeroKitCanvasView` auto-enables `.rgba16Float` on XDR displays (`autoEnableEDROnXDRDisplays`), custom `CompositorRenderHooks` must never hardcode `.bgra8Unorm`: always key PSOs and scratch textures on `pass.activePixelFormat` via `CompositorFormatPipelineCache` and `CompositorFormatTextureCache`.
7. **Shared `O(1)` Liquid Glass pyramid:** Build one shared `0.25×` 6-mip `.rgba16Float` pyramid per frame (4×4 box downsample + 13-tap Kawase/Gaussian chain) and draw all glass surfaces in one instanced pass rather than per-view blur passes.
8. **Hardware vibrant text over glass (atomic `Ink` & SDR-clamped on XDR):** Match Apple's `CAFilter(type: "vibrantColorMatrix")` with `MTLBlendOperation.add` in Dark mode (`+0.95 / +0.30`) and `reverseSubtract` in Light mode (`-1.00 / -0.40`). **Always use atomic `ctx.glassInk(.primary)` / `ctx.glassInk(.secondary)` (`ctx.ink(_:on: .glass)`)** with `ctx.drawText(..., ink:)`, `ctx.drawSymbol(..., ink:)`, or `ctx.drawLabel(...)` — color and vibrancy stay paired inseparably, polarity follows `ctx.palette.isLight`, and `reduceTransparency` falls back automatically to crisp solid ink. On `.rgba16Float` XDR targets, `ZeroKitCore` clamps vibrant glyphs to `[0, 1]` SDR via tile-memory programmable blending so labels stay crisp without HDR bloom.
9. **Porter-Duff straight-alpha borders & discrete-GPU storage hygiene:** When drawing border-only rects (`fill.a == 0`), composite border over fill with exact Porter-Duff straight alpha (`ZeroKitShaders.swift`), never `mix(rgb, border.rgb, bA)` with `max(alpha, bA)`. For any CPU-accessible Metal texture, use `device.zkCPUAccessibleTextureStorageMode` (`.managed` + blit synchronize on discrete macOS GPUs, `.shared` on Apple Silicon/iOS), and reject errored command buffers (`cmdBuf.status == .completed && cmdBuf.error == nil`) in offscreen renderers.
10. **Precompiled `.metallib` + lazy PSOs + `MTLBinaryArchive`:** Precompile MSL at build time (`Scripts/compile-metallib.sh` → `ZeroKitCompiledShaders.swift`) and build `MTLRenderPipelineState` lazily backed by an on-disk `MTLBinaryArchive`. Never compile MSL from source on the main thread during cold launch.
11. **O(N/256) virtualization for huge documents:** Partition variable-height lists/Markdown into 256-block summary chunks (`Sources/ZeroKitShowcase/Labs/Markdown100MBRecipe.swift`) so column reflow runs in sub-millisecond time and `0% ↔ 100%` teleports render visible blocks synchronously in the same command buffer.
12. **Trackpad gesture isolation:** Preserve `scrollAxisLock` across `phase == .ended → momentumPhase`, ignore post-flick `momentumPhase` for discrete row swipe actions, propagate `.cancelled` without committing destructive actions, and never synthesize a zero-delta movement sample on terminal `.ended`.
13. **macOS `Command` shortcuts, key precedence & IME hygiene:** Route `⌘` shortcuts in `performKeyEquivalent(with:)` (AppKit does not deliver `⌘` keys to `keyDown`), guard embedded SwiftUI/AppKit text responders, return a valid `NSRange` (never `NSNotFound`) from `selectedRange()` for CJK IMEs, cancel marked text via `setMarkedText("", selectedRangeRelative: 0..<0)` on Escape, and unmark outgoing editors before switching focus. **Exact end-to-end key precedence** (`ZeroKitCanvasView` + `OverlayManager` + `ShortcutRouter`): active context menu → **IME-first Escape** (cancels marked text & restores pre-composition text before overlays/shortcuts) → `performKeyEquivalent` (`⌘`-chords) → `controller.handleKeyDown` (`OverlayManager.handleEscape` shielding protected modals, then `ShortcutRouter.dispatch` with `isEditingText` gating) → `textInputDelegate` / `handleNativeKeyDown` → `Tab`/`Shift+Tab` focus loop (trapped to `zOrder >= activeModalMinZOrder`) → keyboard-focused `Space`/`Return` activation → `interpretKeyEvents` (active `TextEditorState`).
14. **Lazy, non-mutating `NSAccessibility`:** Build `ZeroKitAXElement` trees strictly on demand when VoiceOver queries `accessibilityChildren()`, cache per `sceneGeneration`, and ALWAYS call `super.setAccessibilityValue(...)` during internal sync (never the mutating override).
