---
name: zerokit
description: Build native macOS & Apple Silicon Metal UIs directly on a 1-NSView Metal canvas (ZeroKitCore + ZeroKitMac) without AppKit/SwiftUI view hierarchies. Use when building GPU-rendered interfaces, Liquid Glass, virtualized 100k/100MB lists, 120Hz live resize, custom controls, or swipe/physics choreography.
---

# ZeroKit UI — Metal-First macOS UI Skill

## Philosophy
ZeroKit is a **Kit, not a UI framework** — structured as a **shared behavioral & GPU core + copy-and-own visual recipes** (Radix + shadcn/ui, for native Metal):
- **Share the core (`ZeroKitCore` + `ZeroKitMac` / `ZeroKitIOS`):** Import as a real SwiftPM dependency — **do not copy-paste or fork per app**. This headless substrate owns the invisible GPU & OS contracts (compositor, shaders, glyph atlas, one `TextEditorState`/IME engine, focus/Tab/Escape routing, lazy `NSAccessibility`/`UIAccessibility` projection, hit-testing, and scroll/spring physics) so behavioral fixes stay unified across apps.
- **Copy-and-own the recipes (`ZeroKitRecipes`):** Starting UI patterns (controls, transcripts, Markdown, calendar) you can import or copy directly into your app and reshape freely — owning 100% of visual appearance, layout, transitions, and shaders without framework lock-in.

**Source of truth:** When ZeroKit is present in the workspace, **read the canonical source files directly** instead of relying on prose summaries:
- macOS host view, resize lock, events, IME (`ZeroKitTextInputDelegate`), drag-and-drop, EDR (`enableEDR`), live system accent & glass opacity, overlay scrollbar, `performKeyEquivalent`: `Sources/ZeroKitMac/ZeroKitCanvasView.swift`
- Headless reusable macOS text field controller (`ZeroKitTextFieldController`): `Sources/ZeroKitMac/ZeroKitTextFieldController.swift`
- Cross-canvas GPU Liquid Glass backdrop hub (`ZeroKitBackdropShare`): `Sources/ZeroKitMac/ZeroKitBackdropShare.swift`
- Pure-Metal Liquid Glass context menus (`ZeroKitContextMenuOverlay`): `Sources/ZeroKitMac/ZeroKitContextMenu.swift`
- Headless modal/sheet/popover/dialog stack manager (`ZeroKitOverlayManager`): `Sources/ZeroKitCore/Input/ZeroKitOverlayManager.swift`
- Declarative keyboard shortcut router (`ZeroKitShortcutRouter` / `ZeroKitKeyChord`), multi-select & marquee lasso engine (`ZeroKitSelectionModel`), and coalesced undo/redo history (`ZeroKitUndoStack`): `Sources/ZeroKitCore/Input/ZeroKitShortcutRouter.swift`, `ZeroKitSelectionModel.swift`, `ZeroKitUndoStack.swift`
- Headless resizable/collapsible split pane (`ZeroKitSplitLayout`), infinite-canvas camera (`ZeroKitCanvasCamera`), & magnetic alignment/smart-guide solver (`ZeroKitSnapEngine`): `Sources/ZeroKitCore/Layout/ZeroKitSplitLayout.swift`, `Sources/ZeroKitCore/Layout/ZeroKitCanvasCamera.swift`, `Sources/ZeroKitCore/Layout/ZeroKitSnapEngine.swift`
- UTF-16 piece-table large editable text buffer (`ZeroKitTextBuffer`): `Sources/ZeroKitCore/Typography/ZeroKitTextBuffer.swift`
- iOS host view (1-`UIView` ProMotion, `UIKeyInput`, haptics, Dynamic Type, `UIAccessibilityElement` modal gating, custom actions & live announcements): `Sources/ZeroKitIOS/ZeroKitIOSCanvasView.swift`
- Controller protocol: `Sources/ZeroKitMac/ZeroKitPageController.swift`
- Accessibility bridge (lazy AX tree, custom actions, `announce(_:)`, & macOS VoiceOver Custom Rotors `ZeroKitAXRotorKind`): `Sources/ZeroKitMac/ZeroKitAccessibilityBridge.swift`
- Behind-window glass, `ZeroKitPopoverViewController`, & `ZeroKitBackdropBlurView` (`CABackdropLayer.tracksLuma` cross-composition vibrancy): `Sources/ZeroKitMac/ZeroKitBehindWindowBackdrop.swift`, `ZeroKitPopoverViewController.swift`, `ZeroKitBackdropBlurView.swift`
- Frame graph, draw calls, analytical GPU vector paths (`addLine`/`addPolyline`/`addCubicBezier`/`addArc` with dashes/`addAreaFill`/`addSparkline`), Liquid Glass EDR specular catch-lights (`edrSpecularBoost`), composable design tokens (`ZeroKitTheme`, `ctx.theme`, `ctx.themeRadius`, `ctx.withTheme`), `RenderStyleTransform`, `HitRegion`, `GlyphVibrancy`, `diagnoseClick`: `Sources/ZeroKitCore/Compositor/RenderContext.swift`, `Sources/ZeroKitCore/Compositor/ZeroKitTheme.swift`
- Multi-pass Metal compositor, `CompositorRenderHooks` (`background`/`preGlass`/`postGlass`/`overlay` + `CompositorHookPhase`), EDR `.rgba16Float` mode + `encodeOffscreenHalfFloat`, multi-field `LiquidGlassMorphField` batching, & PSO binary archive: `Sources/ZeroKitCore/Compositor/Compositor.swift`
- Explicit custom MSL fragment passes (`ZeroKitShaderEffect`) & GPU compute kernels (`ZeroKitComputeKernel` + `ZeroKitStorageBuffer<T>`): `Sources/ZeroKitCore/Compositor/ZeroKitShaderEffect.swift`, `Sources/ZeroKitCore/Compositor/ZeroKitComputeKernel.swift`
- Pure core MSL shaders (Liquid Glass, SDF shapes, metaballs, analytical vector strokes/dashed arcs/area fills, shadows, 3D cards, glyphs): `Sources/ZeroKitCore/Shaders/ZeroKitShaders.swift`
- CoreText Retina glyph & SF Symbol atlas: `Sources/ZeroKitCore/Typography/GlyphAtlas.swift`
- Springs, macOS/iOS scroll rubber-banding (`ScrollPhysicsProfile`), & 120 Hz shared-element / Liquid Glass SDF morphing (`ZeroKitMorphGroup`, `LiquidGlassMorphField`): `Sources/ZeroKitCore/Physics/SpringPhysics.swift`, `Sources/ZeroKitCore/Physics/ZeroKitMorph.swift`
- Zero-collision `ZKEdgeInsets`, Flexbox + `computeAutoGrid` + `MasonryLayout` + `VirtualListLayout`: `Sources/ZeroKitCore/Layout/FlexLayout.swift`
- Headless verification & Apple-parity test library (`ZeroKitTestHarness`, `ZeroKitPixelOracle` with golden PNG diffing & diff heatmaps, `.rgba32Float` `ZeroKitShaderProbe`): `Sources/ZeroKitTestKit/ZeroKitTestHarness.swift`, `Sources/ZeroKitTestKit/ZeroKitShaderProbe.swift`
- Offline `shadcn`-style agent CLI bundled in SwiftPM (`swift run zerokit init [--template window|menubar] | add | diff | blueprints | docs | doctor | checklist`): `Sources/ZeroKitCLI/main.swift`
- Copy-and-own recipes & 15 app blueprints (zero AppKit/UIKit/SwiftUI): `Sources/ZeroKitRecipes/Blueprints/` (`FloatingSidebarShellBlueprint`, `LiquidGlassTabBarBlueprint`, `MasonryHeroLightboxBlueprint`, `CommandPalettePopoverBlueprint`, `NativeInspectorFormBlueprint`, `StreamingList100kBlueprint`, `MarqueeSelectableGridBlueprint`, `SplitInspectorBlueprint`, `InfiniteCanvasNodeGraphBlueprint`, `InfiniteCanvasWhiteboardBlueprint`, `LargeTextEditorBlueprint`, `DataTableVirtualBlueprint`, `SettingsWindowBlueprint`, `KanbanBoardBlueprint`, `FormControlsBlueprint`) + `Controls/`, `StreamingTranscript/`, `Markdown100MB/`, `Calendar36k/` + live Metal DevTools HUD (`ZeroKitInspectorOverlay`, `⌥⌘I`)
- Forensic failure log & production gotchas: `Docs/BUILD_LOG.md`, `Docs/METAL_UI_GOTCHAS.md`

**Autonomous verification loop (`swift run zerokit` + `ZeroKitTestKit` + `--agent-inspect` + universal MCP):** After editing any ZeroKit scene, shader, or control, verify deterministically without brittle pixel-only guesswork:
- Offline CLI: `swift run zerokit init <App> <Dir> --blueprint <slug> --theme <preset>`, `swift run zerokit add <slug> <Dir>`, `swift run zerokit diff <slug> <LocalFile.swift>`, `swift run zerokit doctor`, `swift run zerokit checklist`.
- Shader math oracle (`ZeroKitShaderProbe`): render live `ZeroKitShaderSource.source` helpers or custom MSL into `.rgba32Float` and assert exact signed floats in XCTest.
- Swift test harness (`import ZeroKitTestKit`): `ZeroKitTestHarness` drives headless Retina clicks, drags, phase-accurate trackpad scrolls, Tab focus cycling, IME text input, and built-in ghost-click / focus-ring / bounce-stutter / AX / 120 Hz encode invariant audits on ANY `ZeroKitPageController`.
- Headless CLI: `./ZeroKitShowcase.app/Contents/MacOS/ZeroKitShowcase --agent-inspect --tab lists --submode stream --assert-invariants` (supports `--actions` JSON for `step`, `click`, `scroll`, `resize`, `type`, `key`, `diagnose_click`, plus `--screenshot`).
- Universal MCP wrapper: `Scripts/zerokit-mcp.py` (`zerokit_inspect`, `zerokit_diagnose_click` — pass `binary` or set `ZEROKIT_APP_BINARY` to inspect any ZeroKit app, not just Showcase).

If this skill is installed standalone without the ZeroKit repo cloned, read `references/metal-invariants.md` for the critical implementation formulas.

---

## Minimal Compiling Controller

```swift
import CoreGraphics
import ZeroKitCore
import ZeroKitMac
import ZeroKitRecipes
import simd

@MainActor
final class MyController: ZeroKitPageController {
    var count = 0
    var scroll = ScrollAxisState()

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        scroll.step(dt: dt)
    }

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        ctx.backdrop.style = BackdropStyle.solid.rawValue
        let card = CGRect(x: 40, y: 40, width: 320, height: 140)
        ctx.addSoftShadow(card, radiusPt: 18, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.28))
        ctx.addLiquidGlass(card, radiusPt: 18, layer: .glassChrome)

        let labelStyle = GlyphVibrancy.glassPrimary(isLightMode: isLightMode)
        ctx.drawText("Clicks: \(count)", xPt: 60, yPt: 64, role: .semibold, sizePt: 15, color: labelStyle.color, layer: .glassChrome, vibrancy: labelStyle.vibrancy)

        let btn = CGRect(x: 60, y: 112, width: 140, height: 34)
        _ = ctx.button(id: "inc", rect: btn, label: "Increment", style: .accent, isHovered: hoveredID == "inc", isFocused: focusedID == "inc", layer: .glassChrome)
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id == "inc" { count += 1 }
    }
}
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

1. **Zero AppKit/SwiftUI in your core module:** Keep layout, physics, text state, shaders, and rendering pure Swift + Metal + CoreText (`ZeroKitCore`). Isolate `NSWindow`/`NSView`/`NSEvent`/`NSTextInputClient`/`NSAccessibility`/`NSHapticFeedbackManager` in the thin host layer (`ZeroKitMac`).
2. **Synchronous live resize (`presentsWithTransaction`):** During `inLiveResize`, latch `metalLayer.presentsWithTransaction = true`, step animations at real wall-clock `dt`, and submit inside `CATransaction` (`ZeroKitCanvasView.presentAtomically`). Never swap to async presentation during drag-resize or edges will rubber-band/tear.
3. **256 px bucketed offscreen targets:** Round `sceneTex` and `glassMipTex` up to 256 px buckets (`Compositor.swift`) so dragging a window edge allocates zero new Metal textures per frame.
4. **True `0 Hz` idle, App Nap release & the ~193 MB AGX caret trap:** Pause `CADisplayLink` whenever `!isDirty && !ctrlAnimating && !scene.isAnimating`. Settle blinking text carets after ~10.6 s of inactivity, release the `.latencyCritical` App Nap exemption `1.5 s` into idle, and mark offscreen/atlas textures `MTLPurgeableState.volatile` (`Compositor.enterIdleMemoryReclaim`) so macOS reclaims GPU driver heap. Always call `compositor.atlas.beginFrame()` on both macOS and iOS hosts before each frame. Reset `lastPhysicsStepTime` on cold wake to avoid a 50 ms first-frame jump.
5. **Never allocate per-frame glyph or symbol entries during animation:** Keep `pointSize` fixed for animated SF Symbols and animate size purely on the GPU via `drawSymbol(..., drawScale:)`. Retain every `CTFont` keyed by `ObjectIdentifier` in `GlyphAtlas` so freed fallback fonts cannot alias new addresses.
6. **`.rgba16Float` NaN mip trap:** Sanitize RGB with `isfinite` before writing to `.rgba16Float` targets — a single NaN poisons the entire 6-mip 13-tap Gaussian blur pyramid into a permanent black box.
7. **Shared `O(1)` Liquid Glass pyramid:** Build one shared `0.25×` 6-mip `.rgba16Float` pyramid per frame (4×4 box downsample + 13-tap Kawase/Gaussian chain) and draw all glass surfaces in one instanced pass rather than per-view blur passes.
8. **Hardware vibrant text over glass:** Match Apple's `CAFilter(type: "vibrantColorMatrix")` with `MTLBlendOperation.add` in Dark mode (`+0.95 / +0.30`) and `reverseSubtract` in Light mode (`-1.00 / -0.40`) via `GlyphVibrancy.glassPrimary/glassSecondary`.
9. **Porter-Duff straight-alpha borders:** When drawing border-only rects (`fill.a == 0`), composite border over fill with exact Porter-Duff straight alpha (`ZeroKitShaders.swift`), never `mix(rgb, border.rgb, bA)` with `max(alpha, bA)` (which squares border alpha).
10. **Precompiled `.metallib` + lazy PSOs + `MTLBinaryArchive`:** Precompile MSL at build time (`Scripts/compile-metallib.sh` → `ZeroKitCompiledShaders.swift`) and build `MTLRenderPipelineState` lazily backed by an on-disk `MTLBinaryArchive`. Never compile MSL from source on the main thread during cold launch.
11. **O(N/256) virtualization for huge documents:** Partition variable-height lists/Markdown into 256-block summary chunks (`Sources/ZeroKitRecipes/Markdown100MB/Markdown100MBRecipe.swift`) so column reflow runs in sub-millisecond time and `0% ↔ 100%` teleports render visible blocks synchronously in the same command buffer.
12. **Trackpad gesture isolation:** Preserve `scrollAxisLock` across `phase == .ended → momentumPhase`, ignore post-flick `momentumPhase` for discrete row swipe actions, propagate `.cancelled` without committing destructive actions, and never synthesize a zero-delta movement sample on terminal `.ended`.
13. **macOS `Command` shortcuts, key precedence & IME hygiene:** Route `⌘` shortcuts in `performKeyEquivalent(with:)` (AppKit does not deliver `⌘` keys to `keyDown`), guard embedded SwiftUI/AppKit text responders, return a valid `NSRange` (never `NSNotFound`) from `selectedRange()` for CJK IMEs, cancel marked text via `setMarkedText("", selectedRangeRelative: 0..<0)` on Escape, and unmark outgoing editors before switching focus. **Exact end-to-end key precedence** (`ZeroKitCanvasView` + `ZeroKitOverlayManager` + `ZeroKitShortcutRouter`): active context menu → **IME-first Escape** (cancels marked text & restores pre-composition text before overlays/shortcuts) → `performKeyEquivalent` (`⌘`-chords) → `controller.handleKeyDown` (`ZeroKitOverlayManager.handleEscape` shielding protected modals, then `ZeroKitShortcutRouter.dispatch` with `isEditingText` gating) → `textInputDelegate` / `handleNativeKeyDown` → `Tab`/`Shift+Tab` focus loop (trapped to `zOrder >= activeModalMinZOrder`) → keyboard-focused `Space`/`Return` activation → `interpretKeyEvents` (active `TextEditorState`).
14. **Lazy, non-mutating `NSAccessibility`:** Build `ZeroKitAXElement` trees strictly on demand when VoiceOver queries `accessibilityChildren()`, cache per `sceneGeneration`, and ALWAYS call `super.setAccessibilityValue(...)` during internal sync (never the mutating override).
