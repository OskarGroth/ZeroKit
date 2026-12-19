# ZeroKit

> **1 `NSView` (macOS) / 1 `UIView` (iOS). 0 retained view diffing. 0 Hz at idle. Agent-verifiable GPU UI.**
>
> A **copy-and-own Metal UI substrate** (`ZeroKitCore` + `ZeroKitMac` / `ZeroKitIOS`), **46 automated GPU/AX/IME invariant tests**, a headless **`--agent-inspect` semantic inspector (+ MCP wrapper)**, and a lean coding-agent skill — built in 3 days with frontier coding agents ([read the forensic failure & invariant build log](Docs/BUILD_LOG.md)).

---

## Architectural Thesis

ZeroKit is **not** a drop-in replacement for all of AppKit or UIKit. It demonstrates a practical **hybrid ownership** model for high-craft Apple-platform apps:

- **Keep native AppKit/UIKit where OS services win:** menu bars, system settings dialogs, Printing/PDF, Writing Tools, and platform integration.
- **Own the Metal rendering domain where 120 Hz fluidity and craft define your product:** large documents, streaming agent transcripts, canvases, 2,000-item media grids, custom refractive optics, and multi-touch choreography — embedded directly via `ZeroKitCanvasRepresentable` / `ZeroKitIOSCanvasRepresentable`.
- **Make the GPU canvas machine-verifiable:** custom GPU canvases fail at scale unless agents and CI can inspect semantic hit regions, `NSAccessibility` trees, click occlusions (`diagnoseClick`), and 120 Hz frame budgets deterministically (`--agent-inspect` + `Scripts/zerokit-mcp.py`).

### Why Frontier Coding Agents Change the Economics
For decades, owning a custom GPU UI stack was only rational for Figma, games, or browsers. With invariant-driven verification harnesses (46 automated tests, headless Retina snapshot diffing, and [`Docs/METAL_UI_GOTCHAS.md`](Docs/METAL_UI_GOTCHAS.md)):
- **Zero framework ceiling:** Ship 120 Hz circular text reflow, `smin` Liquid Glass metaballs, `200–800 tok/s` streaming transcripts with `0.0 pt` scroll-anchor drift, and `0.38 ms` 100 MB Markdown reflow across macOS 14+ and iOS 17+.
- **Fast visual refresh & backporting:** Modern refractive aesthetics aren't gated by Apple's newest OS release, and updating a self-owned Metal shader layer becomes a focused, test-verified agent session rather than a multi-month framework rewrite.

### How to Use This Repo (shadcn-style)

1. **Run the Showcases (macOS `ZeroKitShowcase.app` & iOS `ZeroKitIOSShowcase.app`)** — Side-by-side comparisons against live native **SwiftUI** and **AppKit** across 7 tabs (**Grid, Lists, Glass, Motion, Controls, Text, Time Machine**; extra proofs under `⌘K`), plus a **1-`UIView` iOS Showcase** running the exact same `ZeroKitCore` engine on iPhone.
2. **Copy & Own the Substrate (`ZeroKitCore` + `ZeroKitMac` / `ZeroKitIOS`)** — Zero-dependency MIT building blocks (`Compositor`, `RenderContext`, `ZeroKitShaders`, `GlyphAtlas`, `TexturePool`, `SpringPhysics`, `FlexLayout`, `TextEditorState`, `ZeroKitCanvasView`, `ZeroKitIOSCanvasView`, `ZeroKitAccessibilityBridge`) with **zero `import AppKit` / `UIKit` / `SwiftUI`** in `ZeroKitCore`.
3. **Verify Autonomously (`--agent-inspect` + [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py) + [`skills/zerokit-ui/`](skills/zerokit-ui/))** — Headless offscreen 2× Retina rendering, semantic `HitRegion` + real `NSAccessibility` hierarchy dumps, `click`/`scroll`/`step`/`resize`/`type`/`key` replay, ghost-click occlusion diagnosis, and the 14 core invariants in `skills/zerokit-ui/` pointing straight to canonical source files.

---

## Showcase Tabs

| Tab | What It Proves |
|---|---|
| **Grid** | **2,000-item** mixed-aspect Masonry photo/video gallery with 2–10 column contact-sheet zoom, 120 Hz spring reflow, interruptible hero lightbox, live **SwiftUI twin** + unified **Scroll + Resize** 5 s stress test, and nested **1M-Cell Spreadsheet** (`1024×1024` live formula grid) |
| **Lists** | `100k` variable-height feed · `10 MB` / `100 MB` full-width syntax-highlighted Markdown (`Open .md`) · **120 Hz Streaming Agent Transcript** (`Stream`: deterministic `200–800 tok/s` Markdown + fenced code + out-of-order parallel tool-call cards + live Accept/Reject code diff hunk with **`0.0 pt` scroll-anchor drift** & stable text selection) · native macOS right-click **Look Up / Search / Share / Speech** + `⌘F` multi-core search · live SwiftUI twin · standalone **3-Way Native Benchmark & Live Race** runner |
| **Glass** | Live side-by-side ZeroKit Metal vs. Apple `.glassEffect(.regular)` A/B comparison, randomized zero-tell **Blind Test**, and behind-window **Desktop Glass** SDF cutouts (App Store–safe `.systemDesktopGlass` + opt-in private `.caBackdropLayer` experiment) |
| **Motion** | Four GPU-native interaction regimes: **Liquid** (`smin` Liquid Glass metaball fusion over macro photography), **Reflow** (live editable & selectable serif text spread with 120 Hz circular-silhouette reflow around a draggable Liquid Glass orb, plus a seamless **`2D ↔ 3D` open-book perspective toggle** keeping live typing, selection, and orb refraction working in 3D via exact ray–plane unprojection), **Swipe** (tactile Apple Mail-style swipe actions with trackpad/pointer isolation, rubber-banding, Force Touch haptics & spring collapse), and **Shatter** (144-shard photo disintegration + **Shatter Window**, which breaks the window backing into 96 tumbling squares and drops every live, still-clickable & throwable UI component onto a transparent full-screen macOS desktop overlay) |
| **Controls** | Reference macOS 27 Metal controls side-by-side against live native SwiftUI (`1 NSView` Metal canvas vs. `~59 NSViews` in the SwiftUI pane), bidirectional **Sync: On/Off**, **Eras** 40-year morph toggle, live **Accessibility simulation strip**, macOS 27 `LiftLayer` clear refractive glass lenses (`50×31 pt` switches, `26×21 pt` sliders), proportional segmented control, floating Liquid Glass pop-up menu, and active/inactive window tint transitions |
| **Text** | Pure-Metal multilingual editor (Swedish dead keys, CJK multi-clause IME, Arabic RTL rendering, Color Emoji, `⌘F` live search highlights & Return next-match jump) + live `NSAccessibility` / VoiceOver inspector |
| **Time Machine** | Complete interactive macOS desktop inside 1 `NSView` — clickable Menu Bar & dropdowns, draggable desktop icons, draggable & resizable Finder + System Settings windows, and a unified GPU-SDF magnifying Dock — continuously morphing across **1984 System 1 → 1997 Mac OS 8 → 2001 OS X Aqua → 2009 OS X Snow Leopard → 2014 OS X Yosemite → 2026 Liquid Glass** with optional **Sync Style** spilling the era onto the outer showcase chrome |

Additional developer proofs (global **40-Year Apple UI Era Time-Slider** via `⌘E`, **Interactive Code Diff**, **Inspect Click Layers / 3D Ghost-Click X-Ray**, and **Idle & Snapshot Tools**) are available anytime via **`⌘K`**.

### iOS Showcase (`ZeroKitIOS` — Same `ZeroKitCore`, 1 `UIView`)

The entire `ZeroKitCore` engine (precompiled iOS `.metallib` shaders, shared 6-mip Liquid Glass pyramid, generational glyph atlas with deferred page recycling, textures, spring physics, 40-year Apple UI Era shaders, and layout) compiles unchanged for iOS 17+ and drives a **1-`UIView` iOS app** (`Sources/ZeroKitIOS/ZeroKitIOSCanvasView.swift` + `Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift`) with 120 Hz ProMotion `CADisplayLink` (automatically stepping down to 60 Hz in Low Power Mode), `0 Hz` idle suspend + volatile VRAM reclaim, **simultaneous multi-touch**, `UIImpactFeedbackGenerator` haptics, and lazy `UIAccessibilityElement` VoiceOver projection.

```bash
./Scripts/build-ios-sim.sh
```

---

## Measured Engineering Highlights

- **Shared `O(1)` Liquid Glass Pipeline in Pure Metal (`0.21–0.41 / 255` MAE, `0.31 / 255` avg vs. macOS 27 captures):**
  - Calibrated against 6 captured macOS 27 Dark & Light reference scenes of Apple's `.glassEffect(.regular)` via `ZEROKIT_APPLE_GT_DIR=<dir> swift test --filter testAppleLiquidGlassCalibrationAndPixelParity` (`swift test` runs self-contained synthetic calibration invariants out of the box).
  - **Measured single-frame pipeline cost (`2560×1600` Retina):** **8 total render passes (`O(1)` regardless of glass card count)**, **51.7 MiB** total offscreen + drawable VRAM (`20.4 MiB` offscreen `0.25×` 6-mip `.rgba16Float` pyramid + 2× `.bgra8` drawables), and **1 instanced draw call per glass layer** — avoiding per-view blur pyramids as glass card count scales.
  - Continuous supercircle SDF + lens refraction, parabolic `MaxLuma` + decoupled luma/chroma `FaceColorMatrix` + edge bleed, specular/diffuse key-fill rim, and hardware-blended `GlyphVibrancy` (`MTLBlendOperation.add` Dark, `reverseSubtract` Light).
- **100 MB Markdown Virtualization:** `mappedIfSafe` UTF-8 indexing, `O(N/256)` chunk prefix sums (`~0.38 ms` measured live resize reflow across `496k–543k` blocks on M5 Max; automated regression guard `< 5 ms`), synchronous visible-block rendering in the same Metal command buffer, and parallel SIMD search.
- **True `0 Hz` Idle, App Nap & Startup Hygiene:** `CADisplayLink` pauses completely at rest, the latency-critical App Nap exemption is released after `1.5 s` of idle, focused carets settle after `10.6 s` so the AGX GPU driver can release its ~193 MB idle heap, `Compositor.enterIdleMemoryReclaim()` marks offscreen & glyph atlas pages `MTLPurgeableState.volatile`, and build-time precompiled `.metallib` + **11 lazy PSOs** + disk `MTLBinaryArchive` eliminates cold MSL shader compile stalls.
- **Agent-Verifiable GPU UI (`--agent-inspect` + MCP):** Render any tab/submode offscreen at 2× Retina, inspect the full semantic `HitRegion` + `NSAccessibility` projection as JSON, replay `click`/`scroll`/`step`/`resize` actions by semantic ID, diagnose Z-order/clip-rect ghost-click occlusions (`diagnoseClick`), and assert 120 Hz encode + `0.0 pt` stream anchor-drift invariants from CLI or MCP ([`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py)).

---

## Standalone 3-Way Native Markdown Benchmark (10 MB & 100 MB)

100% compiled native harnesses (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) built directly from this repo — **zero dylib injection, zero third-party binaries** — opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB) in isolated Release processes. `BenchZeroKit` also records hardware display-scanout `presentedTime` percentiles (`presentedP50Ms` / `presentedP95Ms` / `presentedP99Ms`) directly from `Compositor.timingRing`. Reproducible via `./Benchmarks/run.sh` or inside **Lists → Benchmark**. Full 60 Hz & 120 Hz methodology and proxy definitions in [`Benchmarks/RESULTS.md`](Benchmarks/RESULTS.md).

### 100 MB Synthetic Markdown — 120 Hz ProMotion (Apple Silicon MacBook Pro)

| Framework | Cold Open → Frame | Scrub FPS | Blanks | Resize p95 | Drops | Search | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (Metal)** | **221.4 ms** | **111.3** | **0 / 334** | **3.07 ms** | **20** | **4.2 ms** | 86.7 MiB |
| AppKit (`NSTableView`) | 225.8 ms | 88.5 | 0 / 266 | 6.94 ms | 130 | 18.5 ms | **77.9 MiB** |
| SwiftUI (`LazyVStack`) | *Timed out (>38 s UI hang)* | — | — | — | — | — | — |

### 10 MB Synthetic Markdown — 120 Hz ProMotion (Apple Silicon MacBook Pro)

| Framework | Cold Open → Frame | Scrub FPS | Blanks | Resize p95 | Drops | Search | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (Metal)** | 163.8 ms | **109.1** | **0 / 328** | 4.07 ms | **24** | **0.5 ms** | 76.0 MiB |
| AppKit (`NSTableView`) | 163.5 ms | 89.3 | 0 / 268 | 6.82 ms | 125 | 2.0 ms | **47.6 MiB** |
| SwiftUI (`LazyVStack`) | **140.9 ms** | 11.0 | — | 2.81 ms | 34 | 2.1 ms | 173.5 MiB |

*Note: On a 60 Hz display (`Benchmarks/RESULTS.md`), AppKit `NSTableView` matches ZeroKit at 60 FPS with slightly lower RAM — a useful reminder that AppKit's virtualized table engine is still solid at 60 Hz, while ZeroKit pulls cleanly ahead under 120 Hz ProMotion live resize/scrub and unlocks GPU-native optics and layouts AppKit cannot express. `BenchSwiftUI` uses `ScrollView + LazyVStack` because `SwiftUI.List` over 497k rows eagerly walks row descriptors and exceeds 3 GB RAM before Frame 1.*

---

## Quick Start

### Prerequisites
- **Apple Silicon Mac** running **macOS 14+** (macOS 26/27 SDK + Xcode required to compile the Showcase's `.glassEffect` / `NSGlassEffectView` comparison overlays; `ZeroKitCore` targets macOS 14+ with zero AppKit/SwiftUI imports).
- **Swift 5.10+ / Xcode** (`swift run` and `swift test` work directly using the committed precompiled shaders).
- **`./Scripts/build-app.sh`** additionally requires **Python 3** and the **Xcode Metal Toolchain** (`xcrun -sdk macosx metal` / `metallib`).

```bash
# Build & package macOS ZeroKitShowcase.app (precompiles .metallib, builds 3 native benchmark helpers, stamps SDK, ad-hoc signs)
./Scripts/build-app.sh
open ZeroKitShowcase.app

# Build, install, and launch the 1-UIView iOS Showcase on the booted iOS Simulator
./Scripts/build-ios-sim.sh

# Run all 46 GPU, pixel-parity, 40-year era, 3D reflow, window-shatter, streaming-anchor, physics, swipe, controls, IME, and accessibility tests
swift test

# Agent-verifiable headless UI inspection & invariant assertions (also exposed over MCP via Scripts/zerokit-mcp.py)
./ZeroKitShowcase.app/Contents/MacOS/ZeroKitShowcase --agent-inspect \
  --tab lists --submode stream --assert-invariants \
  --actions '[{"op":"step","frames":180,"dt":0.008333},{"op":"scroll","dy":-200},{"op":"click","id":"stream_trigger_above_expand"}]'

# Run headless 2560x1600 GPU & resize benchmarks
swift run -c release ZeroKitShowcase --benchmark
swift run -c release ZeroKitShowcase --benchmark-markdown

# Verify live NSAccessibility tree & 1-NSView canvas invariant
swift run -c release ZeroKitShowcase --verify-ax

# Run standalone 3-way native Markdown benchmark suite
./Benchmarks/run.sh
```

---

## Using the Agent Skill & Build Log

- **Agent Skill ([`skills/zerokit-ui`](skills/zerokit-ui)):** Copy into `~/.claude/skills/`, `~/.gemini/config/skills/`, or `.agents/skills/`. Stays intentionally lean (~100 lines) and directs agents straight to ZeroKit's canonical source files and `--agent-inspect` loop.
- **Forensic Build Log ([`Docs/BUILD_LOG.md`](Docs/BUILD_LOG.md)):** 7 concrete failures surfaced during the 3-day agent-assisted build (`NaN` mip poisoning, 193 MB AGX caret heap, live-resize drawable starvation, SDK 14 fallback, SDF shader fast path, iOS atlas recycling, streaming scroll-anchor drift) and the exact fixes, build guards, and XCTests that locked them down.
- **Metal Gotchas Playbook ([`Docs/METAL_UI_GOTCHAS.md`](Docs/METAL_UI_GOTCHAS.md)):** Deep-dive reference for all 15 macOS/Apple Silicon Metal invariants.

---

## Hybrid Production Boundaries

ZeroKit is designed for **hybrid ownership**: keep AppKit/UIKit where OS services win (`ZeroKitCanvasRepresentable` / `ZeroKitIOSCanvasRepresentable`), and own the Metal canvas where 120 Hz fluidity, optics, and virtualization matter. Here is the exact engineering boundary for scaling a production app on this architecture:

| Area | Solved in ZeroKit Today | Production Boundary / Native Handoff |
|---|---|---|
| **GPU Compositing & Optics** | Shared `O(1)` 6-mip blur pyramid, 256 px-bucketed render targets, synchronous `presentsWithTransaction` resize, `0 Hz` idle + App Nap release + volatile VRAM reclaim | Share a single cross-window `Compositor` / `GlyphAtlas` pool if an app opens 5+ simultaneous Metal windows (to bound per-window offscreen VRAM) |
| **Virtualization & Streaming** | `O(N/256)` prefix-sum chunk reflow (`0.38 ms` for 100 MB), 120 Hz streaming transcript with `0.0 pt` scroll-anchor preservation, 2,000-item spring masonry, 1M-cell sheet, two-pass `FlexLayout` | Add intrinsic text-measuring layout, `flex-wrap`, RTL layout mirroring, and Dynamic Type scaling for complex localized form screens |
| **Text & IME** | CoreText shaping (Latin, CJK, Arabic, Emoji), Swedish dead keys, multi-clause CJK IME, native macOS Look Up / Share / Speech menus | Swap to a rope / piece-table buffer for huge editable docs, add visual Bidi caret/disjoint selection, wire `UITextInput` on iOS, and delegate Writing Tools / spellcheck to `NSTextView` where needed |
| **Accessibility** | Lazy on-demand `NSAccessibility` / `UIAccessibilityElement` projection across 22 semantic roles (`AXSlider`, `AXPopUpButton`, `AXTextArea`, etc.) + modal focus trapping + `--agent-inspect` verification | Add VoiceOver document rotors, off-screen virtualized list row announcements, and `accessibilityCustomActions` on iOS swipe rows |
| **OS Integration** | `ZeroKitCanvasRepresentable` hybrid SwiftUI/AppKit embedding, App Store–safe `.systemDesktopGlass` fallback (`.caBackdropLayer` strictly opt-in) | Delegate cross-app Drag & Drop, Printing/PDF pagination, Services, and window-escaping native `NSMenu`/popovers to AppKit/UIKit bridges |

---

## License, Media & Trademark Notice

- **Source Code & Skill — MIT License:** All source code in `Sources/`, `Examples/`, `Benchmarks/`, `Tests/`, `Scripts/`, `Docs/`, and `skills/`, as well as the 12 original editorial gallery photos in `Sources/ZeroKitShowcase/Resources/Photos/01_*.jpg`–`12_*.jpg`, are licensed under the **MIT License** (see [`LICENSE`](LICENSE)).
- **Time Machine Showcase Tribute Assets (Excluded from MIT):** The `Time Machine` tab in `ZeroKitShowcase` is a non-commercial educational tribute to 40 years of Apple UI history. Historical macOS desktop icons in `Sources/ZeroKitShowcase/Resources/EraIcons/`, era wallpaper tributes, and Apple marks/trademarks remain the property of Apple Inc. and are **not** covered by the MIT grant. The reusable engine modules (`ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`) contain **zero** Apple assets.
