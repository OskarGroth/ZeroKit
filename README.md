[![ZeroKit — Direct-to-Metal UI for macOS & iOS](Docs/Media/og-cover.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

[![ZeroKit CI](https://github.com/OskarGroth/ZeroKit/actions/workflows/ci.yml/badge.svg)](https://github.com/OskarGroth/ZeroKit/actions/workflows/ci.yml)
[![Release v1.3.0](https://img.shields.io/badge/release-v1.3.0-blue)](CHANGELOG.md)
[![Platforms](https://img.shields.io/badge/platforms-macOS%2014%2B%20%7C%20iOS%2017%2B-lightgrey)](Package.swift)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

*What does software engineering look like when humans are no longer writing the code?*

<details>
<summary><strong>Watch 60 FPS Hero Reel (26s)</strong></summary>

https://github.com/user-attachments/assets/550066bb-12ec-4f20-a69f-3d07d5acdcdf

</details>

> **Full writeup & 60 FPS demo videos:** [ZeroKit: Direct-to-Metal UI for the Agentic Era →](https://oskargroth.com/blog/zerokit-metal-ui)  
> **Try it now (no Xcode required):** [Download notarized macOS `ZeroKitShowcase.app` →](https://github.com/OskarGroth/ZeroKit/releases) · [Join iOS TestFlight Beta →](https://testflight.apple.com/join/KbfQB9hA) · [`v1.3.0` Changelog →](CHANGELOG.md)

**ZeroKit = Direct-to-Metal UI for macOS & iOS (`Radix + shadcn/ui for Metal`).**  
Own every pixel of your app — from full-window chrome to 120 Hz canvases — while plugging cleanly into native OS services (IME, VoiceOver, menus, file panels) and AI-verifiable testing.

For decades, UI frameworks existed so developers could leverage them to rapidly build applications without having to write and maintain a renderer, layout engine, and control library from scratch. Going straight to the GPU only made sense for big teams shipping games or AAA creative suites—everyone else stayed inside SwiftUI, AppKit, UIKit, Electron, or React Native and lived with their scrolling, resize, and optical ceilings.

Coding agents are changing that math. **What would you actually build with if the engineering cost were near zero?**

While building [Superspace](https://superspace.sh), I started straight with a custom Metal renderer instead of fighting retained view hierarchies at 120 Hz. It worked remarkably well, so I spent a few days with coding agents seeing how far a single developer could push direct-to-Metal UI in a standalone showcase. **ZeroKit** is the result: native-feeling macOS and iOS UI rendered straight to Metal inside **1 `NSView`** (and **1 `UIView`** on iPhone), with zero retained view trees, lazy `NSAccessibility` / VoiceOver projection, and `0 Hz` at idle.

### Why This Changes Things

For the past few years, the prevailing trend has been moving *up* the abstraction stack—teams ditching native frameworks for Electron or React Native to ship faster. Abundant intelligence rubber-bands that trend in the opposite direction: when writing, testing, and maintaining low-level rendering code stops being the scarce resource, you can go hyper-native, or straight to Metal.

1. **You own the pixels.** No fighting a black-box layout engine like SwiftUI, no cell-recycling or bitmap-caching machinery just to hold 120 Hz, and no wall between everyday controls and custom optics, physics, or 3D—opening up a level of creative freedom in UI design you simply can't reach inside standard framework boxes.
2. **You stop waiting on OS releases and official APIs.** Need Liquid Glass backported to macOS 14 and iOS 17, custom full-window chrome, or a 120 Hz canvas tuned to your exact data model? Own every pixel directly — while plugging cleanly into native OS services (IME, VoiceOver, file panels, Dictionary `Look Up`, Share sheets, printing) and embedding via `ZeroKitCanvasRepresentable` / `ZeroKitIOSCanvasRepresentable` wherever hybrid hosting makes sense.
3. **Custom GPU UI stops rotting.** Historically, custom GPU UIs rotted because you couldn't inspect hit targets in CI or tell when an invisible rect quietly ate a click. With **123 automated GPU/AX/IME/compute/contract tests**, reusable executable interaction contracts (`ZeroKitControlContracts` + `swift run zerokit verify`), live-PID macOS accessibility IPC probing (`ZeroKitAXProcessProbe`), `.rgba32Float` GPU shader math probing (`ZeroKitShaderProbe`), headless 2× Retina golden PNG diffing with diff-heatmap export (`ZeroKitPixelOracle.verifyGoldenPNG`), live `⌥⌘I` Metal DevTools (`ZeroKitInspectorOverlay`), a `zerokit.json` manifest-driven `shadcn`-style agent CLI (`swift run zerokit init | add | diff | atoms | blueprints | verify | doctor | docs | checklist`), GitHub Actions CI, and a universal first-party inspector shipped inside `ZeroKitMac` (`ZeroKitAgentInspect.runIfRequested` + `runScenes` + [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py)) that gives **every** ZeroKit app `--agent-inspect` out of the box, agents can both build and maintain GPU UI effortlessly.

### Not a Black-Box Framework — A Copy-and-Own Metal Stack

ZeroKit is intentionally **not** another opaque, batteries-included UI framework you fight when you hit its layout, scrolling, or optical ceilings.

The hard, invariant substrate (`ZeroKitCore` + thin 1-`NSView` / 1-`UIView` OS hosts + headless verification) is small, readable, zero-dependency Swift + Metal. Every visual atom, material recipe, and blueprint on top is copy-and-own source code that your coding agent can read in seconds, bend directly to your product, and lock down with `--agent-inspect` and `swift test`.

### See It in Action

#### 1. Live Luminance-Driven Liquid Glass Vibrancy (`Glass → Luma Vibrancy`)
![Live Luminance-Driven Liquid Glass Vibrancy](Docs/Media/luma-vibrancy-glass.gif)

**Zero SwiftUI, zero AppKit, zero `NSGlassEffectView` — 100% pure Metal inside `1 NSView`.** Floating Liquid Glass HUDs smoothly flip **`plusLighter` ↔ `plusDarker`** at 120 Hz as dark photos or bright white pages scroll beneath, and track live macOS WindowServer behind-window luminance (`CABackdropLayer.tracksLuma` + pill-locked `lumaSubrect`) with **zero Screen Recording permissions**.

#### 2. Programmable Optical `SurfaceMaterial` Studio (`Blueprints → Materials`)
![Programmable Optical SurfaceMaterial Studio](Docs/Media/material-studio.gif)

Unboxed `NSVisualEffectView`, macOS Control Center dual-rim nested tiles, and refractive Liquid Glass as one pure Swift value type (`SurfaceMaterial`) — 120 Hz OKLab spring-interpolatable, running identically on Mode 12 Metal (`ctx.addMaterial`) and behind-window QuartzCore `CABackdropLayer` (`ZeroKitBackdropBlurView.apply(_:)` / `ZeroKitBehindWindowMode.material(_:)`).

#### 3. 100 MB Markdown & 120 Hz Streaming Transcript (`Lists`)
![100 MB Markdown and 120 Hz Streaming Transcript](Docs/Media/lists-100mb-stream.gif)

**`1.0 ms` GPU scrub · `0.0 pt` streaming anchor drift · `0` blanks · `91 MiB` RAM** inside 1 `NSView` — while SwiftUI `LazyVStack` on the exact same 100 MB file drops to `12.2 fps` scrub / `2.7 fps` resize / `2.3 GiB` RAM ([full 3-way benchmark below](#benchmarks-10-mb--100-mb-markdown)).

#### 4. Agent Cold-Start & Self-Verification Loop (`zerokit init → add → 3D X-Ray → verify`)
![ZeroKit Agent Cold-Start and Self-Verification Loop](Docs/Media/agent-cold-start-verify.gif)

Coding agents scaffold a 1-`NSView` Metal app, copy standalone pure-`ZeroKitCore` atoms (`button`, `slider`, `material`), catch invisible `Z=40` ghost-click blockers in real 3D Metal Click X-Ray without screenshot guessing, apply a 1-line fix, and self-verify clicks, AX nodes, and Metal encode budgets headlessly with `zerokit verify --json` (`0.13 ms` CPU encode, `0` ghost clicks, `0 Hz` idle).

#### 5. 100,000-Candle Direct-to-Metal Trading Chart (`Blueprints → Charts`)
![100,000-Candle Direct-to-Metal Trading Chart](Docs/Media/trading-chart-100k.gif)

**`100,000` OHLCV bars · 2-level `16×`/`256×` exact min/max mip pyramid (`SeriesDecimator`) · `0.8 ms` GPU · `0 Hz` idle.** Pan & zoom smoothly from all `100k` candles down to individual bars with zero spike loss, EMA 20/50 overlays, volume histogram, magnetic crosshair, and a Liquid Glass OHLCV tooltip — copy-and-own via `swift run zerokit add trading-chart`.

---

### Architecture (`Radix + shadcn/ui for Metal`)

Share the behavioral & GPU substrate as a SwiftPM dependency; copy-and-own the visual atoms and blueprints directly into your app:

| Module | Role | Key Primitives |
|---|---|---|
| **[`ZeroKitCore`](Sources/ZeroKitCore/)** | Pure Swift + Metal substrate (zero AppKit/UIKit/SwiftUI, `arm64` + `x86_64` + iOS 17+) | `Compositor` (`0 Hz` idle, specialized solid PSO, EDR `.rgba16Float`, `CompositorRenderHooks` with bucket-safe `validMaxUV`), `RenderContext`, `SurfaceMaterial` & `MaterialBlendMode` (Mode 12), Mode 11 analytical GPU vectors, `ShaderEffect`, `ComputeKernel`, `StorageBuffer`, `SeriesDecimator`, `VirtualListLayout` (`O(log N)` Fenwick BIT + concurrent-scroll-safe anchor), `TrackpadSwipeBackRecognizer` & `ForceTouchStageLatch`, `Theme` & `OKLab`, `FontRegistry` & `AttributedText`, `FocusCoordinator` + headless `*Behavior` state machines, `OverlayManager`, `ShortcutRouter`, `SelectionModel`, `UndoStack`, `TextBuffer`, `MorphGroup` & `HeroTransition`, `FlexLayout` v2, `TexturePool`, zero-copy 420v `VideoTextureProvider` |
| **[`ZeroKitMac`](Sources/ZeroKitMac/) & [`ZeroKitIOS`](Sources/ZeroKitIOS/)** | Thin 1-`NSView` / 1-`UIView` platform hosts | ProMotion + synchronous live resize, live system accent & macOS `NSGlassTintAmount`, behind-window `CABackdropLayer` (`SurfaceMaterial` + `tracksLuma`), universal `ZeroKitAgentInspect` (`runIfRequested` + multi-scene `runScenes`), single/multiline CJK IME (`ZeroKitTextFieldController` & `UITextInput`), `ZeroKitContextMenuOverlay` + auto-flipping `openAnchoredGlassMenu`, `ZeroKitFileDropDelegate`, `ZeroKitPopoverViewController`, lazy `NSAccessibility` / `UIAccessibility` + VoiceOver rotors, `ZeroKitCanvasRepresentable` |
| **[`ZeroKitRecipes`](Sources/ZeroKitRecipes/)** | Copy-and-own visual kit (zero AppKit/UIKit/SwiftUI) | **9 standalone atoms** in `Atoms/` (`ButtonAtom`, `ToggleAtom`, `SliderAtom`, `ChoiceGroupAtom`, `TextInputAtom`, `DisclosureAtom`, `DialogPopoverAtom`, `ComboboxAtom`, `MaterialAtom`), composable `Components`, **20 copy-and-own blueprints** (`MaterialStudio`, `TradingChart 100k`, `DiffViewer`, `Terminal VT100`, `Kanban` 120 Hz springs, `Whiteboard`, `DataTable 100k`, `100k Editor`, `Settings`, `ComponentsGallery`, etc.), `MarkdownStreamingSplitter`, and `InspectorOverlay` (`⌥⌘I`) |
| **[`ZeroKitTestKit`](Sources/ZeroKitTestKit/) & [`ZeroKitCLI`](Sources/ZeroKitCLI/)** | Headless GPU/AX verification & `shadcn`-style CLI | `TestHarness`, executable `ControlContracts`, live-PID `ZeroKitAXProcessProbe` (`AXUIElement` IPC), platform-pure `PixelOracle` (golden PNG + diff heatmaps), `.rgba32Float` `ShaderProbe`, and `zerokit.json`-driven CLI (`init \| add \| diff \| atoms \| blueprints \| verify \| docs \| doctor \| checklist`) |

```bash
# Scaffold a standalone compiling 1-NSView macOS (or --platform ios / both) Metal app in 1 command:
swift run zerokit init MyStudio ../MyStudio --blueprint material-studio --theme apple --platform both
# Scaffold a 120 Hz Metal Menu Bar + Popover utility:
swift run zerokit init MyBar ../MyBar --template menubar --theme graphite
# External GitHub dependency (no local checkout needed):
swift run zerokit init MyStudio ../MyStudio --blueprint settings --remote --ref main

# Copy individual atomic components or full blueprints into your app to own 100% of pixels, layout & shaders:
swift run zerokit add button slider material dialog combobox ../MyStudio/Sources/MyStudioCore/Blueprints --dry-run --json
swift run zerokit add button slider material dialog combobox ../MyStudio/Sources/MyStudioCore/Blueprints

# Verify your project's tests + headless GPU/AX invariants in one command:
swift run zerokit verify ../MyStudio --json

# Inspect upstream atom/blueprint improvements against your customized local copy:
swift run zerokit diff slider ../MyStudio/Sources/MyStudioCore/Blueprints/SliderAtom.swift
```

- **`Sources/ZeroKitShowcase/` & `Examples/iOSShowcase/`** — Standalone 9-tab macOS & iOS showcase plugging showcase-only shaders and 3D AR extrusion into `ZeroKitCore` via `CompositorSharedResources.registerShaderOverride` and `CompositorRenderHooks`.
- **Pair it with your coding agent:** Copy [`skills/zerokit/`](skills/zerokit/) into `~/.claude/skills/`, `~/.gemini/config/skills/`, or `.agents/skills/`, and wire up [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py) so your agent can visually verify its own changes.

#### Custom Metal Render Passes (`CompositorRenderHooks`)

Render your own 3D scene, particle simulation, or shader directly into ZeroKit's offscreen `sceneTexture` before the blur pyramid runs — Liquid Glass refracts and blurs your custom pass automatically:

```swift
canvasView.renderHooks = CompositorRenderHooks(
    preGlass: { pass in
        // Runs before the 6-mip Liquid Glass blur pyramid; Liquid Glass refracts whatever you draw here.
        let target = pass.sceneTexture ?? pass.targetTexture
        return myStarfieldRenderer.encode(into: target, commandBuffer: pass.commandBuffer, viewportPx: pass.viewportPx)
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

An entire interactive macOS desktop living inside 1 `NSView` that continuously morphs across six eras — **1984 System 1 → 1997 Mac OS 8 → 2001 Aqua → 2009 Snow Leopard → 2014 Yosemite → 2026 Liquid Glass** — including an option to morph the outer app window itself.

---

### 2. Shatter Window (`Motion → Shatter`)

[![Shatter Window Demo](Docs/Media/readme-shatter.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Crack the app's own window apart and drop every live control — tabs, buttons, footer, even the traffic lights — onto your macOS desktop as rigid bodies. Nothing turns into a static screenshot: you can pick up, fling, and click controls while they're tumbling across your wallpaper, then snap the window back together.

---

### 3. 2D, 3D Open Book & 3D AR Typography (`Motion → Reflow`)

[![Editorial Reflow 2D, 3D Book, and 3D AR](Docs/Media/social.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Live editable editorial typography that reflows around a refractive glass orb at 120 Hz — and seamlessly morphs into a 3D open book or hardware Z-buffered 3D AR letters floating over a desk, while staying fully clickable, selectable, and editable the entire time. (Scrub the era slider and the crystal sphere morphs into each era's spinning Apple beachball.)

---

### 4. Liquid Toolbar, Analytical GPU Vectors & EDR (`Motion → Liquid`, `Motion → Vector & EDR`)

[![Liquid Toolbar and Mitosis Controls](Docs/Media/readme-liquid.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

An elastic Liquid Glass toolbar and satellite controls rendered from a single smooth-minimum signed-distance field, plus **Mode 11 Analytical GPU Vectors** (solid & dashed circular arcs, gradient area-fill 120 Hz sparklines, draggable Cubic Beziers with `⌘Z` undo), **Multi-Field `LiquidGlassMorphField`** batching, `ZeroKitMorphGroup`, and **`.rgba16Float` EDR headroom** with optional specular Liquid Glass catch-lights (`edrSpecularBoost`).

---

### 5. 100 MB Markdown & 120 Hz Streaming Transcript (`Lists`)

[![100 MB Markdown and 120 Hz Streaming Transcript](Docs/Media/readme-lists.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Built for the two list workloads that usually make native frameworks sweat: instant scrubbing and live resize on `100 MB` Markdown (`~497k` blocks, alongside a live SwiftUI twin and a 3-way native benchmark), plus a `Stream` coding-agent transcript that streams tokens and expanding tool/diff cards while holding **`0.0 pt` scroll-anchor drift** as you read or select text above.

---

### 6. Masonry Grid, 1M-Cell Sheet & 36.5k-Event Calendar (`Grid`)

[![Calendar 36.5k in ZeroKit](Docs/Media/readme-calendar.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Three dense 2D spatial canvases on the same tab: a **2,000-item** spring-reflowing photo/video gallery with a live SwiftUI Scroll + Resize duel, a **1,048,576-cell** live formula spreadsheet, and **Calendar 36.5k** — 36,500 overlapping events across 12 calendars and 365 days with continuous pan, `1D ↔ 14D` zoom, animated filter reflow, and live drag-to-reschedule with **zero cell recycling** and **0 MB of cached event-block bitmaps**.

---

### 7. Liquid Glass Blind Test & macOS 27 Controls (`Glass` & `Controls`)

[![ZeroKit Metal vs Apple SwiftUI Liquid Glass](Docs/Media/readme-glass-parity.jpg)](https://oskargroth.com/blog/zerokit-metal-ui)

Put pure-Metal Liquid Glass directly next to Apple's live `.glassEffect(.regular)` in a randomized **Blind Test** (`0.31 / 255` avg MAE across 6 captured macOS 27 scenes), and inspect a full set of reference macOS 27 controls rendered in `1 NSView` mirrored live against native SwiftUI (`~59 NSViews`).

---

### 8. Infinite Canvas Whiteboard (`Canvas` on macOS & `Glass → Canvas` on iOS)

A pure-Metal, tldraw-style infinite canvas built from ZeroKit's headless primitives (`ZeroKitCanvasCamera`, `ZeroKitSnapEngine`, `ZeroKitSelectionModel`, `ZeroKitUndoStack`, `ZeroKitShortcutRouter`, Mode 11 GPU vectors): adaptive LOD dot grid, 2D trackpad pan + pinch cursor-anchored zoom, Select/Hand/Rect/Ellipse/Sticky Note/Bound Bezier Arrow/Freehand Ink tools (`V H R O N A P`), magnetic Figma-style smart alignment guides, 8-handle resize, inline double-click native text editing, interactive Liquid Glass minimap, `Codable` JSON import/export, a one-click `+500` culling stress test, and an optional real-time `ZeroKitComputeKernel` GPU wave backdrop refracted through every Liquid Glass card at 120 Hz.

---

### 9. Agent Verification, Shader Probing, CLI & Multilingual Text (`Agent`, `zerokit` CLI, `Motion → Swipe`, `Text`)

- **`Agent` & `ZeroKitTestKit`:** Peel the live UI into 3D layers (`Click X-Ray`) to catch invisible hit-region blockers with `diagnoseClick`, run headless Retina invariant audits via `ZeroKitTestHarness`, and unit-test Metal shader math directly in IEEE-754 `.rgba32Float` via `ZeroKitShaderProbe` + explicit `ZeroKitShaderEffect`.
- **Offline Agent CLI:** Run `swift run zerokit doctor`, `swift run zerokit checklist`, `swift run zerokit docs`, or `swift run zerokit blueprints copy <Name> <DestDir>` straight from any SwiftPM workspace.
- **`Motion → Swipe` & `Text`:** Tactile rubber-banding swipe actions and a CoreText-shaped Metal text editor with dead keys, CJK IME, Arabic RTL, Emoji, `⌘F` search, and live `NSAccessibility` / VoiceOver inspection.

---

### 10. iOS Companion — Same `ZeroKitCore`, 1 `UIView` (`ZeroKitIOS`)

<img src="Docs/Media/readme-ios.jpg" alt="ZeroKit iOS Showcase on 1 UIView" width="320" />

`ZeroKitCore` has **zero `import AppKit`, `UIKit`, or `SwiftUI`**. The exact same Swift + Metal engine compiles unchanged for iOS 17+ and drives a 1-`UIView` iOS app (`Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift`) with 120 Hz ProMotion, `0 Hz` idle suspend, multi-touch, haptics, and VoiceOver projection — [try it on your iPhone via TestFlight →](https://testflight.apple.com/join/KbfQB9hA) or build locally:

```bash
./Scripts/build-ios-sim.sh
```

---

## Benchmarks: 10 MB & 100 MB Markdown

To keep the numbers Apple-engineer-proof, this repo builds three standalone, isolated Release apps from scratch (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) — **zero dylib injection, zero third-party binaries, balanced Latin-square 3-trial medians, identical Darwin `CLOCK_THREAD_CPUTIME_ID` main-thread CPU timing across all 3 frameworks, and terminal-stall-inclusive estimated missed refresh intervals** (`sum(floor(dt/vsync - 0.5))`) — opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB).

`BenchAppKit` is **hand-tuned** (zero Auto Layout constraints, manual `layout()`, `usesAutomaticRowHeights = false`, non-animated pixel-aligned height reconciliation outside `heightOfRow:`, and a bounded `NSCache` of styled `NSAttributedString`s) so AppKit runs at its realistic best rather than as an Auto Layout strawman.

Run the standalone balanced Latin-square suite yourself with `./Benchmarks/run.sh` (or try the quick single-pass visual demo inside **Lists → Benchmark**). Full raw per-trial JSON, unadjusted wall times, Latin-square schedule, and environment provenance live in [`Benchmarks/RESULTS.md`](Benchmarks/RESULTS.md) and [`Benchmarks/results.json`](Benchmarks/results.json).

### 100 MB Synthetic Markdown — Balanced Latin-Square 3-Trial Median (Apple M5 Max 64 GB, macOS 27.0.1, 60 Hz display)

| Framework | Cold Open → Frame | Scrub FPS (CPU p50 / p95) | Scrub Est. Drops | Blanks | Resize FPS (CPU p95) | Resize Est. Drops | Scrub GPU avg / p95 | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (1 `NSView` Metal)** | **90.7 ms** | **59.5** (**1.26 / 2.69 ms**) | 1 | **0 / 179** | **59.7** (2.65 ms) | **0** | **1.00 / 1.42 ms** | 91.0 MiB |
| AppKit (`NSTableView`, Tuned) | 109.4 ms | 59.3 (3.07 / 4.13 ms) | **0** | 0 / 178 | **59.7** (**2.44 ms**) | **0** | — | **72.9 MiB** |
| SwiftUI (`LazyVStack`) | 115.6 ms | 12.2 (25.55 / 48.59 ms) | 220 | — | 2.7 (2044.23 ms) | 170 | — | 2348.6 MiB |

### 10 MB Synthetic Markdown — Balanced Latin-Square 3-Trial Median (Apple M5 Max 64 GB, macOS 27.0.1, 60 Hz display)

| Framework | Cold Open → Frame | Scrub FPS (CPU p50 / p95) | Scrub Est. Drops | Blanks | Resize FPS (CPU p95) | Resize Est. Drops | Scrub GPU avg / p95 | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (1 `NSView` Metal)** | 83.8 ms | 59.6 (**1.16 / 2.70 ms**) | **0** | **0 / 179** | **59.7** (2.70 ms) | **0** | **1.16 / 1.47 ms** | 77.8 MiB |
| AppKit (`NSTableView`, Tuned) | **72.5 ms** | **59.9** (2.97 / 4.31 ms) | **0** | 0 / 180 | **59.7** (**2.40 ms**) | **0** | — | **53.7 MiB** |
| SwiftUI (`LazyVStack`) | 82.9 ms | 32.6 (7.70 / 99.53 ms) | 84 | — | 59.0 (10.12 ms) | 2 | — | 148.9 MiB |

*Honest trade-off note: Measured at 60 Hz on an external display (not a sustained 120 Hz ProMotion claim), a hand-tuned, zero-Auto-Layout `NSTableView` holds 59.3–59.9 FPS with lower settled RAM (`72.9 MiB` vs `91.0 MiB` for ZeroKit's GPU glyph atlas & ring buffers) and slightly lower 60 Hz resize CPU (`2.44 ms` vs `2.65 ms`). Even against that best-case AppKit implementation, ZeroKit uses **2.4× less median scrub CPU (`1.26 ms` vs `3.07 ms`, `1.5×` lower p95) and `1.00 ms` GPU** inside **1 `NSView`** with zero cell recycling — while SwiftUI (`ScrollView + LazyVStack`, used because `SwiftUI.List` over 497k rows eagerly walks row descriptors and crosses 3 GB RAM before Frame 1) degrades to `12.2 fps` scrub / `2.7 fps` resize / `2.29 GiB` RAM — and unlocks custom Liquid Glass optics, physics, compute shaders, and AI-verifiable testing that AppKit cannot express.*

---

## Where Native Still Wins (Honest Boundaries)

ZeroKit was built in a few days to prove out the hard primitives, not to check every AppKit/UIKit box. If you take this architecture into a shipping app, here is what's solid today vs. where to hand off to native views or extend next:

| Area | Built in ZeroKit Today | Where to Hand Off or Extend Next |
|---|---|---|
| **GPU Compositing & Optics** | Shared `O(1)` 6-mip blur pyramid (`0.31 / 255` avg MAE vs. macOS 27 captures), programmable `SurfaceMaterial` (Mode 12 Metal + behind-window `CABackdropLayer`), 256 px-bucketed targets, synchronous live resize, multi-window `ZeroKitSharedPool` (shared `GlyphAtlas`, PSOs, & `TexturePool` with refcounted idle reclaim), `0 Hz` idle + App Nap release + volatile VRAM reclaim | Multi-GPU eGPU adapter selection |
| **Virtualization & Streaming** | `O(N/256)` prefix-sum chunk reflow (`0.38 ms` for 100 MB), 120 Hz streaming transcript with `0.0 pt` anchor drift, 36.5k-event calendar, 2,000-item spring masonry, 1M-cell sheet, Dynamic Type glyph scaling, `FlexLayout` v2 (`flex-wrap`, intrinsic CoreText sizing via `ctx.computeLayout`, & automatic `isRTL` mirroring) | Grid-template spans and baseline text alignment across mixed-font rows |
| **Text & IME** | CoreText shaping (Latin, CJK, Arabic, Emoji), custom `.ttf`/`.otf` `FontRegistry`, real SF Mono / New York / SF Pro Rounded, `AttributedText` rich spans & links, multi-tone RGBA SF Symbols, Swedish dead keys, single & multiline CJK IME with cancel restore, full iOS `UITextInput` + `UIEditMenuInteraction`, RTL IME candidate rects, `O(log P)` indexed `TextBuffer` UTF-16 piece-table with grapheme-cluster editing (`LargeTextEditorBlueprint`), native macOS Look Up / Share / Speech menus | Visual Bidi caret & disjoint selection, plus delegating Writing Tools / system spellcheck to `NSTextView` where needed |
| **Accessibility** | Lazy on-demand `NSAccessibility` / `UIAccessibilityElement` projection across 22 semantic roles + `ZeroKitAXContainerElement` + custom VoiceOver rotors (`ZeroKitAXRotor`) + debounced virtualized list VoiceOver range announcements (`announceVirtualizedListRange`) + iOS swipe row `accessibilityCustomActions` + persistent iOS container-ordered VoiceOver (`accessibilityActivate`/`accessibilityScroll`) + VoiceOver slider/carousel increment/decrement + Z-order modal focus trapping + universal `ZeroKitAgentInspect` verification | Complex multi-table ARIA grid headers & custom screen-reader pronunciation dictionaries |
| **OS Integration** | `ZeroKitCanvasRepresentable` hybrid SwiftUI/AppKit embedding, in-window pure-Metal Liquid Glass context menus (`ZeroKitContextMenuOverlay` + auto-flipping `openAnchoredGlassMenu`), inbound Finder drops (`ZeroKitFileDropDelegate`) + outbound cross-app Drag & Drop (`beginOutboundDrag` / `beginFileDrag` / `beginTextDrag`), native-hosted `ZeroKitPopoverViewController`, App Store–safe `.systemDesktopGlass` fallback (`.caBackdropLayer` strictly opt-in) | Printing/PDF pagination, macOS Services, Writing Tools, and window-escaping native `NSMenu`s |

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

# Build, install, and launch the 1-UIView iOS Showcase on the booted iOS Simulator
./Scripts/build-ios-sim.sh

# Run all 114 automated GPU, purity, material, trading-chart, render-hook, pixel-parity, 40-year era, 3D reflow, window-shatter, calendar, streaming, context-menu, typography, components, Kanban, IME, AX, timing, and AgentInspect tests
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
- **[Parallax AI](https://github.com/yohandarosa/Parallax-AI)** by [@yohandarosa](https://x.com/yohandarosa) — Offline 3D universe explorer for iOS mapping 331,312 real ESA Gaia stars and 1,571 exoplanets inside `1 UIView` with a 96 MB on-device FunctionGemma agent.

*Built something with ZeroKit? Open a PR to add it here.*

---

## License, Media & Trademark Notice

- **Source Code & Skill — MIT License:** All source code in `Sources/`, `Examples/`, `Benchmarks/`, `Tests/`, `Scripts/`, `Docs/`, and `skills/`, as well as the original gallery and AR study photos in `Sources/ZeroKitShowcase/Resources/Photos/` (excluding `era_*.jpg`), are licensed under the **MIT License** (see [`LICENSE`](LICENSE)).
- **Time Machine Showcase Tribute Assets (Excluded from MIT):** The `Time Machine` tab in `ZeroKitShowcase` is a non-commercial educational tribute to 40 years of Apple UI history. Historical macOS desktop icons in `Sources/ZeroKitShowcase/Resources/EraIcons/`, era wallpaper tributes (`era_*.jpg`), and Apple marks/trademarks remain the property of Apple Inc. and are **not** covered by the MIT grant. The reusable engine modules (`ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`, `ZeroKitRecipes`) contain **zero** Apple assets.

---

Built by [Oskar Groth](https://oskargroth.com) · [Superspace](https://superspace.sh) · [@oskargroth](https://x.com/oskargroth)
