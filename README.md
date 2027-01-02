[![ZeroKit — Direct-to-Metal UI for macOS & iOS](Docs/Media/og-cover.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

[![ZeroKit CI](https://github.com/OskarGroth/ZeroKit/actions/workflows/ci.yml/badge.svg)](https://github.com/OskarGroth/ZeroKit/actions/workflows/ci.yml)
[![Release v2.1.0](https://img.shields.io/badge/release-v2.1.0-blue)](CHANGELOG.md)
[![Platforms](https://img.shields.io/badge/platforms-macOS%2014%2B%20%7C%20iOS%2017%2B-lightgrey)](Package.swift)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

*What does software engineering look like when humans are no longer writing the code?*

<details>
<summary><strong>Watch 60 FPS Hero Reel (25s)</strong></summary>

https://github.com/user-attachments/assets/550066bb-12ec-4f20-a69f-3d07d5acdcdf

</details>

> **Full writeup & 60 FPS demo videos:** [ZeroKit: Direct-to-Metal UI for the Agentic Era →](https://oskargroth.com/blog/zerokit-metal-ui)  
> **Try it now (no Xcode required):** [Download notarized macOS `ZeroKitShowcase.app` →](https://github.com/OskarGroth/ZeroKit/releases) · [Join iOS TestFlight Beta →](https://testflight.apple.com/join/KbfQB9hA) · [`v2.1.0` Changelog →](CHANGELOG.md)

**ZeroKit is Direct-to-Metal UI for macOS & iOS (`Radix + shadcn/ui` for Metal).**  
Own every pixel of your app, from full-window chrome to 120 Hz canvases, while plugging cleanly into native OS services (IME, VoiceOver, menus, file panels) and AI-verifiable testing.

For decades, UI frameworks existed so developers could ship apps without writing and maintaining a renderer, layout engine, and control library from scratch. Going straight to the GPU only made sense for large teams building games or creative suites. Everyone else stayed inside SwiftUI, AppKit, UIKit, Electron, or React Native and lived with their scrolling, resize, and visual ceilings.

Coding agents are changing that math. **What would you actually build with if the engineering cost were near zero?**

While building [Superspace](https://superspace.sh), I started straight with a custom Metal renderer instead of fighting retained view hierarchies at 120 Hz. It worked remarkably well, so I spent a few days with coding agents seeing how far a single developer could push direct-to-Metal UI in a standalone showcase. **ZeroKit** is the result: native-feeling macOS and iOS UI where the entire window UI is drawn directly to Metal inside **a single root `NSView`** (or **a single `UIView`** on iPhone) instead of a nested AppKit/SwiftUI view hierarchy, with lazy accessibility projection and `0 Hz` at idle.

### Why This Changes Things

For the past few years, the trend has been moving *up* the abstraction stack, with teams trading native frameworks for Electron or React Native to ship faster. Abundant intelligence pulls that trend in the opposite direction: when writing, testing, and maintaining low-level rendering code stops being the bottleneck, you can go hyper-native, or straight to Metal.

1. **You own the pixels.** No fighting a black-box layout engine like SwiftUI, no cell-recycling or bitmap-caching hacks just to hold 120 Hz, and no wall between everyday controls and custom optics, physics, or 3D. That opens up a level of creative freedom you simply can't reach inside standard framework boxes.
2. **You stop waiting on OS releases and official APIs.** Want Liquid Glass on macOS 14 and iOS 17, custom full-window chrome, or a 120 Hz canvas tuned to your exact data model? Own the pixels directly while still delegating to native OS services (IME, VoiceOver, file panels, Dictionary Look Up, Share sheets) and embedding inside SwiftUI or AppKit/UIKit views wherever hybrid hosting makes sense.
3. **Custom GPU UI stops rotting.** Historically, custom GPU UIs fell apart because you couldn't inspect hit targets in CI or tell when an invisible layer quietly swallowed a click. ZeroKit builds verification and design guardrails directly into the renderer: every app ships with a headless agent inspector (`--agent-inspect` and MCP), live Metal DevTools (`⌥⌘I`), `zerokit lint` polarity/contrast guardrails, Retina pixel diffing, real macOS accessibility checks, and `188` automated tests covering clicks, layout, optics, IME, and shaders. Coding agents can scaffold components, inspect their own output, and keep the UI healthy without guessing from screenshots.

### Not a Black-Box Framework — A Copy-and-Own Metal Stack

ZeroKit is intentionally **not** another opaque, batteries-included UI framework you fight the moment you hit its limits.

The hard substrate (`ZeroKitCore`, thin single-view macOS/iOS hosts, and headless verification) is small, readable, zero-dependency Swift and Metal. Every visual control, material recipe, and full-screen blueprint on top is copy-and-own source code that your coding agent can read in seconds, adapt to your product, and verify with `--agent-inspect` and `swift test`.

---

### See It in Action

#### 1. Live Luminance-Driven Liquid Glass Vibrancy (`Glass → Luma Vibrancy`)
![Live Luminance-Driven Liquid Glass Vibrancy](Docs/Media/luma-vibrancy-glass.gif)

**100% pure Metal inside a single Metal-backed `NSView` (zero SwiftUI, zero AppKit, zero `NSGlassEffectView`).** Floating Liquid Glass surfaces read the luminance underneath and smoothly switch between light and dark vibrancy at 120 Hz as dark photos or bright white pages scroll beneath. Behind the window, macOS WindowServer tracks desktop luminance natively with **zero Screen Recording permissions**.

#### 2. Programmable Optical Materials (`UI Kit → Materials Studio`)
![Programmable Optical SurfaceMaterial Studio](Docs/Media/material-studio.gif)

One programmable `SurfaceMaterial` value type covers frosted window blur, macOS Control Center nested tiles, and refractive Liquid Glass. Tweak blur, saturation, tint, and refraction live, animate smoothly between presets at 120 Hz, and apply the exact same material inside Metal or behind the macOS window.

#### 3. 100 MB Markdown & 120 Hz Streaming Transcript (`Lists`)
![100 MB Markdown and 120 Hz Streaming Transcript](Docs/Media/lists-100mb-stream.gif)

**`1.0 ms` GPU scrub · `0.0 pt` streaming anchor drift · `0` blanks · `91 MiB` RAM** inside a single root `NSView`. On the exact same 100 MB file, SwiftUI `LazyVStack` drops to `12.2 fps` scrub, `2.7 fps` resize, and `2.3 GiB` RAM ([full 3-way benchmark below](#benchmarks-10-mb--100-mb-markdown)).

#### 4. Agent Cold-Start & Self-Verification Loop (`zerokit init → add → 3D X-Ray → verify`)
![ZeroKit Agent Cold-Start and Self-Verification Loop](Docs/Media/agent-cold-start-verify.gif)

Coding agents scaffold a standalone Metal app, copy in editable controls (`button`, `slider`, `material`), catch an invisible overlay blocking clicks using 3D Click X-Ray instead of guessing from screenshots, fix it in one line, and verify clicks, accessibility, and frame budget headlessly with `zerokit verify --json` (`0.13 ms` CPU encode, `0` blocked clicks, `0 Hz` idle).

#### 5. 100,000-Candle Direct-to-Metal Trading Chart (`UI Kit → Charts 100k`)
![100,000-Candle Direct-to-Metal Trading Chart](Docs/Media/trading-chart-100k.gif)

**`100,000` candlesticks · `0.8 ms` GPU · `0 Hz` idle.** Pan and zoom smoothly from all `100k` bars down to individual candles with zero spike loss (backed by an exact min/max pyramid), complete with EMA 20/50 overlays, volume bars, magnetic crosshair, and a Liquid Glass tooltip. Copy it into your app with `swift run zerokit add trading-chart`.

---

### Architecture (`Radix + shadcn/ui` for Metal)

Share the rendering and behavior engine as a SwiftPM dependency, and copy-and-own the visual controls and blueprints directly into your app:

| Module | Role | What It Provides |
|---|---|---|
| **[`ZeroKitCore`](Sources/ZeroKitCore/)** | Pure Swift + Metal engine (zero AppKit/UIKit/SwiftUI; macOS 14+ & iOS 17+) | 120 Hz Metal compositor (`0 Hz` at idle), calibrated Liquid Glass, lifted refractive lenses (`LiftLayer` Pass 1.75 ROI) & multi-edge scroll pockets, `CustomQuadPipeline`, GPU vector curves, compute shaders, HDR/EDR output, Flex layout, virtualized lists & time-series decimation, CoreText text & rich spans, OKLab color math, focus, selection, undo, overlays, gestures, and zero-copy video textures |
| **[`ZeroKitMac`](Sources/ZeroKitMac/) & [`ZeroKitIOS`](Sources/ZeroKitIOS/)** | Thin single-`NSView` / single-`UIView` platform hosts | ProMotion & synchronous live resize, behind-window macOS blur & live desktop luminance tracking, single & multiline CJK IME, trackpad/touch gestures, drag-and-drop, popovers & glass context menus, lazy VoiceOver projection, and SwiftUI/AppKit embedding |
| **[`ZeroKitUI`](Sources/ZeroKitUI/)** | Design system, headless behaviors, effects & copy-and-own components (pure Swift + Metal, zero AppKit/UIKit/SwiftUI) | `Theme` (13 presets), `ColorPalette`, `Ink`, `TextStyle`, headless interaction behaviors, `MediaCard` / `DataWidgets` / `LiquidField` / `AuroraBackdrop` / `BezierRibbon`, **15 reusable components** (9 controls + 6 window chrome including `GlassEffectContainer`), unified `ControlStateStore`, and stateless `MacOSControls.draw*` |
| **[`ZeroKitAutomation`](Sources/ZeroKitAutomation/)** | Headless inspection, recording & design auditing | `--agent-inspect` (`ZeroKitAgentInspect`), `InspectorOverlay`, `ZeroKitMovieRecorder`, `RenderScene.auditInvariants(...)`, sensitivity redaction, and `ZeroKitAXProcessProbe` |
| **[`ZeroKitBlocks`](Sources/ZeroKitBlocks/)** | Copy-and-own full-screen blocks (internal target, NOT exported by `ZeroKitUI`) | **18 full-screen modules** (Behaviors & Skins proof, Material Studio, 100k Trading Chart, Living Diff Viewer, VT100 Terminal, Kanban, Infinite Canvas Whiteboard, 100k Table & Editor, Settings & Themes, Node Graph, Stamp Studio, etc.) scaffolded directly into your app via `zerokit init --block` or `zerokit add` (depend on `ZeroKitCore` + `ZeroKitUI`) |
| **[`ZeroKitTestKit`](Sources/ZeroKitTestKit/) & [`ZeroKitCLI`](Sources/ZeroKitCLI/)** | Headless verification & `shadcn`-style CLI | Headless `TestHarness`, `ControlContracts`, `PixelOracle`, `ShaderProbe`, and the `zerokit` CLI (`init`, `add`, `diff`, `components`, `blocks`, `verify`, `lint`, `perf`, `build`, `ios`, `doctor`, `docs`, `checklist`) |

Interaction flows through four layers: **Input → Behaviors (`ZeroKitUI`) → Skins (`ZeroKitUI`) → Blocks**. Hosts deliver events, headless behaviors own values, keyboard and rollback, skins only draw, and blocks compose them into screens. [`Docs/BEHAVIORS.md`](Docs/BEHAVIORS.md) has the ownership rules, a reference for every behavior, and one slider and toggle drawn by two different skins. To see four skins share one state, run `swift run zerokit add behaviors-proof <DestDir>`.

#### How Components & Blocks Are Meant to Be Used

1. **Depend on the substrate (`ZeroKitCore` + `ZeroKitUI` + `ZeroKitMac` / `ZeroKitIOS`):** Import these via SwiftPM — don't copy-paste or fork the compositor, shaders, typography, focus/IME, or accessibility engine. Add `ZeroKitAutomation` for `--agent-inspect`, `InspectorOverlay`, or movie capture.
2. **Use `ZeroKitUI` either as a SwiftPM library or copy-and-own (`zerokit add`):** Add `"ZeroKitUI"` to your target to import the Design System, behaviors, effects, and 15 canonical controls and chrome primitives directly, **or** run `swift run zerokit add button window-toolbar sidebar <DestDir>` to copy `.swift` files (plus declared companions) into your repo so you can customize every pixel and animation while still sharing `ZeroKitCore` + `ZeroKitUI` foundations.
3. **Copy-and-own full screens from `ZeroKitBlocks` (`zerokit init --block` / `zerokit add`):** Blocks live in an internal target (`Sources/ZeroKitBlocks/`) and are intentionally **not** exported by `import ZeroKitUI`. Copy them into an app target that imports `ZeroKitCore` + `ZeroKitUI`, edit freely, and inspect upstream improvements later with `swift run zerokit diff`.
4. **Keep Liquid Glass pure & legible:** Call `ctx.addLiquidGlass(rect, radiusPt:)` with default `tint: nil, border: nil` (macOS 27 analytical specular + outer bevel, with automatic `increaseContrast` borders), and always pair text/symbols on glass with atomic `Ink` via `ctx.glassInk(.primary)` / `ctx.glassInk(.secondary)` (or `ctx.adaptiveGlassInk()` over transparent behind-window blur).

<details>
<summary><strong>Full Module &amp; API Reference</strong></summary>

- **`ZeroKitCore`:** `Compositor` (`0 Hz` idle, specialized solid & liquid-glass PSOs, Pass 1.75 ROI lifted lenses, multi-edge `ScrollEdgePocketEdge`, 8-slot multi-texture `TexturedQuadInstanceGPU` & extensible `CustomQuadPipeline` v2 ABI, exact macOS 27.2 XDR `.rgba16Float` glass, `CompositorRenderHooks` with bucket-safe `validMaxUV`, `activePixelFormat`, `CompositorFormatPipelineCache`, & `CompositorFormatTextureCache`), `RenderContext`, `SurfaceMaterial` & `MaterialBlendMode`, analytical GPU vectors, `ShaderEffect`, `ComputeKernel`, `StorageBuffer`, `SeriesDecimator`, `VirtualListLayout` (`O(log N)` Fenwick BIT + concurrent-scroll-safe anchor), `ZeroKitPointerTracker` / `ZeroKitInputLatencyTracker` / `ZeroKitSensitivityRegistry`, `OKLab`, `FontRegistry` & `AttributedText`, `FocusCoordinator`, `TextEditorState`, `TextFieldGroup`, `FlexLayout` v2, `TexturePool`, zero-copy 420v `VideoTextureProvider`.
- **`ZeroKitUI`:** `Theme` (13 presets), `ColorPalette`, `Ink`, `TextStyle`, focus rings, headless [behaviors](Docs/BEHAVIORS.md) (`SliderBehavior`, `ToggleBehavior`, `ChoiceGroupBehavior`, `DisclosureBehavior`, `ComboboxBehavior`, `ResizeBehavior`, `DragSession`, `InteractionResult`, `CollectionNavigation`, `TypeaheadState`, `SelectionModel`, `OverlayManager`, `SplitLayout`, `ShortcutRouter`, `UndoStack`, `TextBuffer`, `MorphGroup`, `HeroTransition`, `HoverAnimator`), `MediaCard`, `DataWidgets`, `SurfaceMaterialPresets`, custom GPU effects (`addLiquidField`, `addAuroraBackdrop`, `addBezierRibbon`), 15 reusable components (`ButtonAtom`, `ToggleAtom`, `SliderAtom`, `ChoiceGroupAtom`, `TextInputAtom`, `DisclosureAtom`, `DialogPopoverAtom`, `ComboboxAtom`, `MaterialAtom`, `WindowToolbar`, `LiquidGlassTabBar`, `FloatingSidebar`, `CommandPalette`, `SplitView`, `GlassEffectContainer`), unified `ControlStateStore` + `LayoutScope`, and stateless immediate-mode `MacOSControls.draw*` (plus 18 copy-and-own full-screen blocks in `Sources/ZeroKitBlocks/`, cataloged in [`Sources/ZeroKitUI/README.md`](Sources/ZeroKitUI/README.md)).
- **`ZeroKitMac` & `ZeroKitIOS`:** `ZeroKitCanvasView` (auto-XDR `.rgba16Float` detection), `ZeroKitWindow` (`enableUnifiedToolbarChrome(bandHeightPt:)` full-bleed unified toolbar & titlebar interception), `ZeroKitIOSCanvasView`, `ZeroKitBackdropBlurView` (`CABackdropLayer` + `tracksLuma` + `lumaSubrect`), `TrackpadSwipeBackRecognizer`, `ForceTouchStageLatch`, `ZeroKitTextFieldController` & `UITextInput`, `ZeroKitContextMenuOverlay` & `openAnchoredGlassMenu`, `ZeroKitPopoverViewController`, `NSAccessibility` / `UIAccessibility` projection + VoiceOver rotors, `ZeroKitCanvasRepresentable` & `ZeroKitIOSCanvasRepresentable`.
- **`ZeroKitAutomation`:** `ZeroKitAgentInspect` (`runIfRequested` + multi-scene `runScenes`), `InspectorOverlay`, `ZeroKitMovieRecorder`, `RenderScene.auditInvariants(...)` (polarity, opaque-vibrancy & contrast checks), and `ZeroKitAXProcessProbe`.
- **`ZeroKitTestKit` & `ZeroKitCLI`:** `TestHarness`, `ControlContracts`, `PixelOracle.verifyGoldenPNG`, `ShaderProbe`, and `zerokit.json`-driven CLI (`init | add | diff | components | blocks | verify | lint | perf | build | ios | docs | doctor | checklist`).
- **`ZeroKitShowcase` (App-Specific Labs):** `AppleUIEra` (Purist post-emit Time Machine 1984–2026), `StagePerspective3D`, `DoubleScrollAxis`, and `MarkdownStreamingSplitter`.

</details>

```bash
# Scaffold a standalone compiling single-NSView macOS (or --platform ios / both) Metal app in one command:
swift run zerokit init MyStudio ../MyStudio --block material-studio --theme apple --platform both
# Scaffold a 120 Hz Metal Menu Bar + Popover utility:
swift run zerokit init MyBar ../MyBar --template menubar --theme graphite
# External GitHub dependency (no local checkout needed):
swift run zerokit init MyStudio ../MyStudio --block settings --remote --ref main

# Copy individual components or full-screen blocks into your app to own 100% of pixels, layout & shaders:
swift run zerokit components list
swift run zerokit blocks list
swift run zerokit add button window-toolbar sidebar material ../MyStudio/Sources/MyStudioCore/Components --dry-run --json
swift run zerokit add button window-toolbar sidebar material ../MyStudio/Sources/MyStudioCore/Components

# Verify your project's tests + headless GPU/AX invariants and static design guardrails:
swift run zerokit verify ../MyStudio --json
swift run zerokit lint ../MyStudio

# Benchmark Metal rendering, bundle a standalone .app, or build & boot on iOS Simulator:
swift run zerokit perf --scenario all --json
swift run zerokit build ../MyStudio --release
swift run zerokit ios sim ../MyStudio

# Inspect upstream component/block improvements against your customized local copy:
swift run zerokit diff window-toolbar ../MyStudio/Sources/MyStudioCore/Components/WindowToolbar.swift
```

- **`Sources/ZeroKitShowcase/` & `Examples/iOSShowcase/`:** Standalone 9-tab macOS and iOS showcase apps demonstrating how custom shaders and 3D render passes plug into `ZeroKitCore`.
- **Pair it with your coding agent:** Copy [`skills/zerokit/`](skills/zerokit/) into `~/.claude/skills/`, `~/.gemini/config/skills/`, or `.agents/skills/`, and wire up [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py) so your agent can visually verify its own changes.

#### Custom Metal Render Passes (`CompositorRenderHooks`)

Render your own 3D scene, particle simulation, or custom shader directly into ZeroKit's offscreen scene texture before the blur pyramid runs. Liquid Glass refracts and blurs your custom pass automatically:

```swift
let psoCache = CompositorFormatPipelineCache()
canvasView.renderHooks = CompositorRenderHooks(
    preGlass: { pass in
        // Runs before the 6-mip Liquid Glass blur pyramid; Liquid Glass refracts whatever you draw here.
        // Key custom PSOs on `pass.activePixelFormat` so hooks seamlessly survive SDR (.bgra8Unorm) ↔ XDR (.rgba16Float).
        let target = pass.activeTargetTexture
        let pso = try? psoCache.pipeline(for: pass) { fmt in try myRenderer.makePipeline(pixelFormat: fmt) }
        return pso.map { myStarfieldRenderer.encode(into: target, pipeline: $0, commandBuffer: pass.commandBuffer, viewportPx: pass.viewportPx) } ?? 0
    },
    postGlass: { pass in 0 }, // Runs after glass & card chrome, before foreground overlays
    overlay:   { pass in 0 }  // Runs last on top of the final target texture
)
```

---

## Inside the Showcase

The best way to get a feel for it is to open `ZeroKitShowcase.app` (9 tabs on macOS, plus extras under `⌘K`) and the iOS companion (`ZeroKitIOSShowcase.app`) and explore.

### 1. 40-Year Apple UI Time Machine (`Time Machine`)

[![40-Year Apple UI Time Machine](Docs/Media/readme-time-machine.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

An entire interactive macOS desktop living inside a single root `NSView` that continuously morphs across six eras (**1984 System 1 → 1997 Mac OS 8 → 2001 Aqua → 2009 Snow Leopard → 2014 Yosemite → 2026 Liquid Glass**), including an option to morph the outer app window itself.

---

### 2. Shatter Window (`Motion → Shatter`)

[![Shatter Window Demo](Docs/Media/readme-shatter.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Crack the app's own window apart and drop every live control (tabs, buttons, footer, even the traffic lights) onto your macOS desktop as rigid bodies. Nothing turns into a static screenshot: you can pick up, fling, and click controls while they tumble across your wallpaper, then snap the window back together.

---

### 3. 2D, 3D Open Book & 3D AR Typography (`Motion → Reflow`)

[![Editorial Reflow 2D, 3D Book, and 3D AR](Docs/Media/social.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Live editable editorial typography that reflows around a refractive glass orb at 120 Hz, and morphs smoothly into a 3D open book or hardware Z-buffered 3D AR letters floating over a desk while staying clickable, selectable, and editable the entire time. (Scrub the era slider and the crystal sphere morphs into each era's spinning Apple beachball.)

---

### 4. Liquid Toolbar, GPU Vectors & HDR (`Motion → Liquid`, `Motion → Vector & EDR`)

[![Liquid Toolbar and Mitosis Controls](Docs/Media/readme-liquid.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

An elastic Liquid Glass toolbar and satellite controls rendered from a single smooth signed-distance field, alongside crisp GPU-rendered vector curves (solid and dashed arcs, gradient-filled 120 Hz sparklines, draggable Cubic Beziers with `⌘Z` undo) and HDR/EDR specular catch-lights on XDR displays.

---

### 5. 100 MB Markdown & 120 Hz Streaming Transcript (`Lists`)

[![100 MB Markdown and 120 Hz Streaming Transcript](Docs/Media/readme-lists.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Built for the two list workloads that usually make native frameworks sweat: instant scrubbing and live resize on `100 MB` Markdown (`~497k` blocks, alongside a live SwiftUI twin and a 3-way native benchmark), plus a `Stream` coding-agent transcript that streams tokens and expanding tool/diff cards while holding **`0.0 pt` scroll-anchor drift** as you read or select text above.

---

### 6. Masonry Grid, 1M-Cell Sheet & 36.5k-Event Calendar (`Grid`)

[![Calendar 36.5k in ZeroKit](Docs/Media/readme-calendar.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Three dense 2D spatial canvases on the same tab: a **2,000-item** spring-reflowing photo and video gallery with a live SwiftUI Scroll + Resize duel, a **1,048,576-cell** live formula spreadsheet, and **Calendar 36.5k** — 36,500 overlapping events across 12 calendars and 365 days with continuous pan, `1D ↔ 14D` zoom, animated filter reflow, and drag-to-reschedule with **zero cell recycling** and **0 MB of cached event bitmaps**.

---

### 7. Liquid Glass Blind Test & Unified UI Kit (`Glass` & `UI Kit`)

[![ZeroKit Metal vs Apple SwiftUI Liquid Glass](Docs/Media/readme-glass-parity.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Put pure-Metal Liquid Glass directly next to Apple's live `.glassEffect(.regular)` in a randomized **Blind Test** calibrated to macOS 27.2 QuartzCore XDR/SDR math (`MaxLuma`, `vibrantColorMatrix` 1.2 clamp, `106°`/`96°` outer dark bevel, and two-stage nested glass blur).

[![ZeroKit Unified UI Kit Workspace](Docs/Media/readme-uikit.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Explore all **15 live control, component, and block demos** inside the unified master-detail **`UI Kit`** tab (driven by `WindowToolbar` + `FloatingSidebar` inside a single root `NSView`): **Native Controls** (mirrored live against SwiftUI), **Component Kit** (5 `ButtonAtom` variants, toggles, sliders, pop-ups, `ZeroKitTypography` SF Pro/Mono/New York/Rounded, `tnum`, `AttributedText`, multi-tone SF Symbols), **Form Controls**, **Materials Studio**, **Stamp Studio** (wet Kubelka-Munk & mica metallic inks with hold-duration saturation, over-press bleed, and cursor/gyro sheen), **Split Inspector**, **Behaviors & Skins** (one state, four synchronized skins), **Settings & Themes** (13 presets including Monochrome), **Data Table 100k**, **Charts 100k**, **Kanban Board**, **Diff Viewer**, **Terminal**, **100k Editor**, and **Node Graph**.

[![ZeroKit Living Diff Viewer](Docs/Media/readme-diff.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Every full-screen block — like the **Living Diff Viewer** (Mode 5 GPU Bezier zipper ribbons, zero-regex syntax highlighting, per-hunk Accept/Reject undo) and **VT100 Terminal** (256-color/TrueColor + `OSC 133`) — can be copied straight into your own app with `swift run zerokit add diff-viewer`.

---

### 8. Infinite Canvas Whiteboard (`Canvas` on macOS & `Glass → Canvas` on iOS)

[![ZeroKit Infinite Canvas Whiteboard](Docs/Media/readme-canvas.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

A pure-Metal, tldraw-style infinite canvas built from ZeroKit's headless building blocks: adaptive dot grid, 2D trackpad pan and cursor-anchored pinch zoom, Select, Hand, Rect, Ellipse, Sticky Note, Bound Bezier Arrow, and Freehand Ink tools (`V H R O N A P`), magnetic Figma-style smart alignment guides, 8-handle resize, inline double-click native text editing, hardware-vibrant Light/Dark Liquid Glass HUD pills and minimap, JSON import/export, a one-click `+500` culling stress test, and an optional real-time GPU wave shader refracted through every glass card at 120 Hz.

---

### 9. Agent Verification, Shader Probing, CLI & Multilingual Text (`Agent`, `zerokit` CLI, `Motion → Swipe`, `Text`)

- **Agent & Testing:** Peel the live UI into 3D layers (`Click X-Ray`) to spot invisible overlays blocking clicks, run headless Retina visual and accessibility checks, and unit-test Metal shaders directly in floating-point precision.
- **Offline Agent CLI:** Run `swift run zerokit doctor`, `checklist`, `docs`, `components list`, `blocks list`, `init --block <slug>`, `add <slug> <DestDir>`, `diff`, `lint`, `verify --json`, `perf`, `build`, or `ios <doctor|sim|test|release>` straight from any SwiftPM workspace.
- **Swipe & Multilingual Text:** Tactile rubber-banding swipe actions and a CoreText-shaped Metal text editor with dead keys, CJK IME, Arabic RTL, Emoji, `⌘F` search, and live VoiceOver inspection.

---

### 10. iOS Companion — Same `ZeroKitCore`, Single `UIView` (`ZeroKitIOS`)

<img src="Docs/Media/readme-ios.jpg" alt="ZeroKit iOS Showcase rendered inside a single Metal-backed UIView" width="320" />

`ZeroKitCore` has **zero `import AppKit`, `UIKit`, or `SwiftUI`**. The exact same Swift + Metal engine compiles unchanged for iOS 17+ and drives a single-`UIView` iOS app (`Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift`) with 120 Hz ProMotion, `0 Hz` idle suspend, multi-touch, haptics, and VoiceOver projection. [Try it on your iPhone via TestFlight →](https://testflight.apple.com/join/KbfQB9hA) or build locally:

```bash
./Scripts/build-ios-sim.sh
```

---

## Benchmarks: 10 MB & 100 MB Markdown

To keep the numbers fair and reproducible, this repo builds three standalone Release apps from scratch (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) with no injected libraries or third-party binaries. Each runs a balanced 3-trial median opening the exact same seeded Markdown files (`~497k` blocks at 100 MB), using identical Darwin main-thread CPU timing and missed-frame tracking across all three frameworks.

`BenchAppKit` is **hand-tuned** (zero Auto Layout constraints, manual `layout()`, `usesAutomaticRowHeights = false`, manual pixel-aligned height measurement, and a bounded `NSCache` of styled `NSAttributedString`s) so AppKit runs at its realistic best rather than as an Auto Layout strawman.

Run the standalone benchmark suite yourself with `./Benchmarks/run.sh` (or try the quick visual demo inside **Lists → Benchmark**). Raw per-trial JSON, wall times, Latin-square schedule, and machine details live in [`Benchmarks/RESULTS.md`](Benchmarks/RESULTS.md) and [`Benchmarks/results.json`](Benchmarks/results.json).

### 100 MB Synthetic Markdown — Balanced Latin-Square 3-Trial Median (Apple M5 Max 64 GB, macOS 27.0.1, 60 Hz display)

| Framework | Cold Open → Frame | Scrub FPS (CPU p50 / p95) | Scrub Est. Drops | Blanks | Resize FPS (CPU p95) | Resize Est. Drops | Scrub GPU avg / p95 | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (Single `NSView` Metal)** | **90.7 ms** | **59.5** (**1.26 / 2.69 ms**) | 1 | **0 / 179** | **59.7** (2.65 ms) | **0** | **1.00 / 1.42 ms** | 91.0 MiB |
| AppKit (`NSTableView`, Tuned) | 109.4 ms | 59.3 (3.07 / 4.13 ms) | **0** | 0 / 178 | **59.7** (**2.44 ms**) | **0** | — | **72.9 MiB** |
| SwiftUI (`LazyVStack`) | 115.6 ms | 12.2 (25.55 / 48.59 ms) | 220 | — | 2.7 (2044.23 ms) | 170 | — | 2348.6 MiB |

### 10 MB Synthetic Markdown — Balanced Latin-Square 3-Trial Median (Apple M5 Max 64 GB, macOS 27.0.1, 60 Hz display)

| Framework | Cold Open → Frame | Scrub FPS (CPU p50 / p95) | Scrub Est. Drops | Blanks | Resize FPS (CPU p95) | Resize Est. Drops | Scrub GPU avg / p95 | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (Single `NSView` Metal)** | 83.8 ms | 59.6 (**1.16 / 2.70 ms**) | **0** | **0 / 179** | **59.7** (2.70 ms) | **0** | **1.16 / 1.47 ms** | 77.8 MiB |
| AppKit (`NSTableView`, Tuned) | **72.5 ms** | **59.9** (2.97 / 4.31 ms) | **0** | 0 / 180 | **59.7** (**2.40 ms**) | **0** | — | **53.7 MiB** |
| SwiftUI (`LazyVStack`) | 82.9 ms | 32.6 (7.70 / 99.53 ms) | 84 | — | 59.0 (10.12 ms) | 2 | — | 148.9 MiB |

*Trade-offs: Measured at 60 Hz on an external display (not a sustained 120 Hz ProMotion claim), a hand-tuned, zero-Auto-Layout `NSTableView` holds 59.3–59.9 FPS with lower settled RAM (`72.9 MiB` vs `91.0 MiB` for ZeroKit's GPU glyph atlas and ring buffers) and slightly lower resize CPU (`2.44 ms` vs `2.65 ms`). Against that best-case AppKit baseline, ZeroKit still uses **2.4× less median scrub CPU (`1.26 ms` vs `3.07 ms`) and `1.00 ms` GPU** inside **a single root `NSView`** with zero cell recycling, while unlocking custom Liquid Glass optics, physics, compute shaders, and AI-verifiable testing that AppKit cannot express. SwiftUI (`ScrollView + LazyVStack`, used because `SwiftUI.List` over 497k rows crosses 3 GB RAM before Frame 1) drops to `12.2 fps` scrub, `2.7 fps` resize, and `2.29 GiB` RAM.*

---

## Where Native Still Wins

ZeroKit was built to prove out the hard primitives, not to check every AppKit and UIKit box. If you take this architecture into a shipping app, here is what's solid today vs. where to hand off to native views or extend next:

| Area | Built in ZeroKit Today | Where to Hand Off or Extend Next |
|---|---|---|
| **GPU Compositing & Optics** | Shared 6-mip Liquid Glass blur pyramid, programmable surface materials (in-canvas Metal and behind-window desktop blur with live luminance tracking), synchronous live resize, multi-window shared GPU resource pool, `0 Hz` idle suspend, and App Nap VRAM reclaim | Multi-GPU eGPU adapter selection |
| **Virtualization & Streaming** | Instant chunk-reflowing 100 MB Markdown (`0.38 ms` reflow), 120 Hz streaming transcripts with `0.0 pt` anchor drift, 36.5k-event calendar, 2,000-item spring masonry, 1M-cell sheet, Dynamic Type scaling, and Flex layout with wrapping, intrinsic text sizing, and RTL mirroring | Grid-template spans and baseline text alignment across mixed-font rows |
| **Text & IME** | CoreText shaping (Latin, CJK, Arabic, Emoji), custom `.ttf`/`.otf` fonts, rich text spans and links, multi-tone SF Symbols, Swedish dead keys, single and multiline CJK IME, full iOS text input and edit menus, piece-table 100k-line editor with grapheme-safe editing, and native macOS Look Up / Share / Speech menus | Visual Bidi caret & disjoint selection, plus delegating Writing Tools or system spellcheck to `NSTextView` where needed |
| **Accessibility** | Lazy on-demand VoiceOver projection across 22 semantic roles, container grouping, custom VoiceOver rotors, virtualized list range announcements, iOS swipe custom actions, slider and carousel increment/decrement, modal focus trapping, secure field redaction, and automated accessibility verification | Complex multi-table ARIA grid headers & custom screen-reader pronunciation dictionaries |
| **OS Integration** | Hybrid SwiftUI and AppKit embedding, auto-flipping in-window Liquid Glass context menus with automatic window-escaping native `NSMenu` fallback, inbound Finder drops and outbound cross-app drag-and-drop, native-hosted popovers, and App Store–safe desktop glass fallbacks | Printing/PDF pagination, macOS Services, and Writing Tools |

---

## Quick Start

### Prerequisites
- **Apple Silicon Mac** running **macOS 14+** (macOS 26/27 SDK + Xcode required to compile the Showcase's `.glassEffect` / `NSGlassEffectView` comparison overlays; `ZeroKitCore` itself targets macOS 14+ with zero AppKit/SwiftUI imports).
- **Swift 6.0+ / Xcode** (`swift run` and `swift test` work out of the box using the committed precompiled shaders; `ZeroKitCore` bundles a valid `PrivacyInfo.xcprivacy`).
- **`./Scripts/build-app.sh`** also requires **Python 3** and the **Xcode Metal Toolchain** (`xcrun -sdk macosx metal` / `metallib`).

```bash
# Build & launch macOS ZeroKitShowcase.app
./Scripts/build-app.sh
open ZeroKitShowcase.app

# Build, install, and launch the single-UIView iOS Showcase on the booted iOS Simulator
./Scripts/build-ios-sim.sh

# Run the full automated test suite (GPU rendering, layout, optics, IME, accessibility, and contracts)
swift test

# Headless 2x Retina inspection & invariant assertions (also exposed over MCP via Scripts/zerokit-mcp.py)
./ZeroKitShowcase.app/Contents/MacOS/ZeroKitShowcase --agent-inspect \
  --tab lists --submode stream --assert-invariants \
  --actions '[{"op":"step","frames":180,"dt":0.008333},{"op":"scroll","dy":-200},{"op":"click","id":"stream_trigger_above_expand"}]'

# Run the standalone 3-way native Markdown benchmark suite
./Benchmarks/run.sh
```

---

## Build Log, Metal Gotchas & Agent Skill

- **Forensic Build Log ([`Docs/BUILD_LOG.md`](Docs/BUILD_LOG.md)):** 7 real Metal bugs that broke during the build and the regression tests that locked them down.
- **Metal Gotchas Playbook ([`Docs/METAL_UI_GOTCHAS.md`](Docs/METAL_UI_GOTCHAS.md)):** 15 macOS / Apple Silicon Metal UI invariants.
- **Coding-Agent Skill ([`skills/zerokit/`](skills/zerokit/)):** Lean (~100 lines, 14 core invariants) skill pointing coding agents to ZeroKit's canonical source files and `--agent-inspect` verification loop.

---

## Built with ZeroKit

- **[Superspace](https://github.com/OskarGroth/superspace)** — Spatial native macOS workspace for orchestrating coding agents, where ZeroKit's direct-to-Metal approach originated.
- **[Parallax AI](https://github.com/yohandarosa/Parallax-AI)** by [@yohandarosa](https://x.com/yohandarosa) — Offline 3D universe explorer for iOS mapping 331,312 real ESA Gaia stars and 1,571 exoplanets inside a single Metal-backed `UIView` with a 96 MB on-device FunctionGemma agent.

*Built something with ZeroKit? Open a PR to add it here.*

---

## License, Media & Trademark Notice

- **Source Code & Skill — MIT License:** All source code in `Sources/`, `Examples/`, `Benchmarks/`, `Tests/`, `Scripts/`, `Docs/`, and `skills/`, as well as the original gallery and AR study photos in `Sources/ZeroKitShowcase/Resources/Photos/` (excluding `era_*.jpg`), are licensed under the **MIT License** (see [`LICENSE`](LICENSE)).
- **Time Machine Showcase Tribute Assets (Excluded from MIT):** The `Time Machine` tab in `ZeroKitShowcase` is a non-commercial educational tribute to 40 years of Apple UI history. Historical macOS desktop icons in `Sources/ZeroKitShowcase/Resources/EraIcons/`, era wallpaper tributes (`era_*.jpg`), and Apple marks/trademarks remain the property of Apple Inc. and are **not** covered by the MIT grant. The reusable engine modules (`ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`, `ZeroKitUI`) contain **zero** Apple assets.

---

Built by [Oskar Groth](https://oskargroth.com) · [Superspace](https://superspace.sh) · [@oskargroth](https://x.com/oskargroth)
