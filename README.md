# ZeroKit

> **1 `NSView` (macOS) / 1 `UIView` (iOS). 0 retained view diffing. 0 Hz at idle.**
>
> **Built in 3 days with frontier coding agents to prove a thesis:** in the AI-agent era, owning a bespoke Metal rendering substrate is no longer irrational — it unlocks 120 Hz craft, optics, and virtualization that SwiftUI and Electron cannot reach, while still embedding cleanly inside native AppKit/UIKit apps where OS services shine.

---

## Why ZeroKit Exists

ZeroKit is **not** a drop-in replacement for all of AppKit or UIKit, and it isn't pretending to be a finished general-purpose widget library. **It is a 3-day architectural proof of concept, a shadcn-style copy-and-own Metal UI substrate, and a lean agent skill showing an alternate path for building high-craft native apps.**

For decades, building a custom GPU UI domain was only rational for games, Figma, or browsers: it took months of manual labor up front plus a recurring maintenance tax every time Apple refreshed its visual language. Relying on AppKit, SwiftUI, or Electron was the only sensible default.

**Frontier coding agents flip the cost curve of owning your rendering domain:**

- **Move faster in the hot path.** Instead of fighting SwiftUI `LazyVStack` hangs, opaque Core Animation layout invalidation, or waiting months on Feedback Assistant tickets, you and your agent own every pixel, shader, and layout pass and fix bugs in real time.
- **OS visual refreshes stop being multi-month rewrites.** Updating a clean, self-owned Metal shader & primitive layer for a new OS aesthetic (like macOS 27 Liquid Glass) becomes a focused agent session rather than a risky framework migration.
- **Backport modern optics and interactions to older OS versions.** Glass refraction, spring masonry, and custom choreography aren't gated by Apple's newest OS release — `ZeroKitCore` targets macOS 14+ and iOS 17+.
- **No ceiling on interaction craft.** Once you own the compositor, you can ship interactions that simply don't exist in Apple's kits — 120 Hz circular text reflow around a refractive orb, `smin` Liquid Glass metaball fusion, 100 MB zero-blanking Markdown at 111 FPS on ProMotion, 2,000-item spring masonry grids, or a 40-year continuous macOS Time Machine morph.

### The Pragmatic Production Pattern: Hybrid Ownership

The best way to use this pattern in a real shipping app isn't throwing away Apple's OS services — it's **hybrid ownership**:
- Keep native AppKit/SwiftUI for menus, system settings dialogs, Printing/PDF, Writing Tools, and OS integration.
- Embed a self-owned Metal canvas (`ZeroKitCanvasRepresentable` / `ZeroKitIOSCanvasRepresentable`) for the core high-craft surface — documents, canvases, feeds, grids, media timelines, and custom refractive chrome — where 120 Hz fluidity and pixel-level control define your product.

### How to Use This Repo (shadcn-style)

1. **Run the Showcases (macOS `ZeroKitShowcase.app` & iOS `ZeroKitIOSShowcase.app`)** — Interactive side-by-side macOS comparisons against live native **SwiftUI** and **AppKit** across 7 tabs (**Grid, Lists, Glass, Motion, Controls, Text, Time Machine**; extra proofs under `⌘K`), plus a **1-`UIView` iOS Showcase** running the exact same `ZeroKitCore` engine on iPhone.
2. **Copy & Own the Substrate (`ZeroKitCore` + `ZeroKitMac` / `ZeroKitIOS`)** — Zero-dependency MIT building blocks (`Compositor`, `RenderContext`, `ZeroKitShaders`, `GlyphAtlas`, `TexturePool`, `SpringPhysics`, `FlexLayout`, `TextEditorState`, `ZeroKitCanvasView`, `ZeroKitIOSCanvasView`, `ZeroKitAccessibilityBridge`) with **zero `import AppKit` / `UIKit` / `SwiftUI`** in `ZeroKitCore`.
3. **Give Your Agent the Lean Skill ([`skills/zerokit-ui/`](skills/zerokit-ui/))** — A ~100-line skill encoding the **14 non-obvious macOS/Metal invariants** (synchronous live resize, 0 Hz idle + App Nap release & AGX driver reclaim, `.rgba16Float` NaN mip traps, shared 6-mip blur pyramids, hardware vibrant glass text, `O(N/256)` virtualization, trackpad momentum isolation, `performKeyEquivalent`, CJK IME, and lazy `NSAccessibility`) pointing directly to the canonical source files so nothing drifts.

---

## Showcase Tabs

| Tab | What It Proves |
|---|---|
| **Grid** | **2,000-item** mixed-aspect Masonry photo/video gallery with 2–10 column contact-sheet zoom, 120 Hz spring reflow, interruptible hero lightbox, live **SwiftUI twin** + unified **Scroll + Resize** 5 s stress test, and nested **1M-Cell Spreadsheet** (`1024×1024` live formula grid) |
| **Lists** | `100k` variable-height feed, `10 MB` / `100 MB` full-width syntax-highlighted Markdown (`Open .md`), simultaneous **Scroll + Resize** 5 s test, native macOS right-click **Look Up / Search / Share / Speech** + Force Click Quick Look, `⌘F` multi-core search, live SwiftUI twin, and standalone real-process **3-Way Native Benchmark & Live Race** runner |
| **Glass** | Live side-by-side ZeroKit Metal vs. Apple `.glassEffect(.regular)` A/B comparison, randomized zero-tell **Blind Test**, and behind-window **Desktop Glass** SDF cutouts (App Store–safe `.systemDesktopGlass` + opt-in private `.caBackdropLayer` experiment) |
| **Motion** | Four GPU-native interaction regimes: **Liquid** (`smin` Liquid Glass metaball fusion over macro photography), **Reflow** (live editable & selectable serif text editor with 120 Hz circular-silhouette reflow around a draggable Liquid Glass orb, caret, drag/word/paragraph selection, and native right-click Look Up/Search/Share/Speech), **Swipe** (tactile Apple Mail-style swipe actions with trackpad/pointer isolation, rubber-banding, Force Touch haptics & spring collapse), and **Shatter** (144-shard photo disintegration & cursor swirl) |
| **Controls** | Reference macOS 27 Metal controls side-by-side against live native SwiftUI (`1 NSView` Metal canvas vs. `~59 NSViews` in the SwiftUI pane), bidirectional **Sync: On/Off**, **Eras** 40-year morph toggle, live **Accessibility simulation strip** (`Contrast`, `Reduce Motion`, `Reduce Transp.`, `On/Off`, `Inactive`), macOS 27 `LiftLayer` clear refractive glass lenses (`50×31 pt` on pressed switches, `26×21 pt` on dragged sliders), proportional segmented control, floating Liquid Glass pop-up menu, and active/inactive window tint transitions |
| **Text** | Pure-Metal multilingual editor (Swedish dead keys, CJK multi-clause IME, Arabic RTL rendering, Color Emoji, `⌘F` live search highlights & Return next-match jump) + live `NSAccessibility` / VoiceOver inspector |
| **Time Machine** | Complete interactive macOS desktop inside 1 `NSView` — clickable Menu Bar & dropdowns, draggable desktop icons, draggable & resizable Finder + System Settings windows, and a unified GPU-SDF magnifying Dock — continuously morphing across **1984 System 1 → 1997 Mac OS 8 → 2001 OS X Aqua → 2007 OS X Leopard → 2014 OS X Yosemite → 2026 Liquid Glass** with optional **Sync Style** spilling the era onto the outer showcase chrome |

Additional developer proofs (global **40-Year Apple UI Era Time-Slider** via `⌘E`, **Interactive Code Diff**, **Inspect Click Layers / 3D Ghost-Click X-Ray**, and **Idle & Snapshot Tools**) are available anytime via **`⌘K`**.

### iOS Showcase (`ZeroKitIOS` — Same `ZeroKitCore`, 1 `UIView`)

The entire `ZeroKitCore` engine (precompiled iOS `.metallib` shaders, shared 6-mip Liquid Glass pyramid, generational glyph atlas, textures, spring physics, 40-year Apple UI Era shaders, and layout) compiles unchanged for iOS 17+ and drives a **1-`UIView` iOS app** (`Sources/ZeroKitIOS/ZeroKitIOSCanvasView.swift` + `Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift`) with 120 Hz ProMotion `CADisplayLink` (automatically stepping down to 60 Hz in Low Power Mode), `0 Hz` idle suspend + volatile VRAM reclaim, **simultaneous multi-touch** (scrub the Era slider with one thumb while swiping rows or scrolling the 2,000-item grid with the other), `UIImpactFeedbackGenerator` haptics, and lazy `UIAccessibilityElement` VoiceOver projection:

| iOS Tab | What It Shows |
|---|---|
| **Swipe** | Tactile Apple Mail-style inbox swipe actions (right Pin, left Snooze/Delete, full-swipe rubber-banding + haptic snap, spring row collapse, Undo toast) — zero `UITableView` / `UICollectionView` |
| **Grid** | **2,000-item** Masonry photo gallery with 2/3/4-column switcher, scroll-edge blur pocket, and interruptible spring Hero Lightbox |
| **Glass** | Interactive Liquid Glass `smin` metaball fusion over Display P3 macro photography with live frost slider and free-drag / orbit physics |
| **Reflow** | 120 Hz circular-silhouette serif text reflow around a draggable refractive Liquid Glass orb |

```bash
./Scripts/build-ios-sim.sh
```

---

## Engineering Highlights

- **Shared `O(1)` Liquid Glass Pipeline in Pure Metal (`0.21–0.41 / 255` MAE, `0.31 / 255` avg vs. macOS 27 captures):**
  - Calibrated against 6 captured macOS 27 Dark & Light reference scenes of Apple's `.glassEffect(.regular)` via `ZEROKIT_APPLE_GT_DIR=<dir> swift test --filter testAppleLiquidGlassCalibrationAndPixelParity` (`swift test` runs self-contained synthetic calibration invariants out of the box).
  - Single shared `0.25×` `.rgba16Float` **6-mip** pyramid (`4×4` box copy + 13-tap Gaussian downsample, `0.80×` blur-radius-to-LOD scaling), continuous supercircle SDF + lens refraction, parabolic `MaxLuma` + decoupled luma/chroma `FaceColorMatrix` + edge bleed, specular/diffuse key-fill rim, and hardware-blended `GlyphVibrancy` (`MTLBlendOperation.add` Dark, `reverseSubtract` Light).
  - **Architectural scaling vs. per-view WindowServer compositing** (`2560×1600` Retina, $N = 10$ independent glass views; WindowServer column is an architectural estimate for ungrouped views):

    | Metric | ZeroKit (Measured Shared Pipeline) | Per-View WindowServer (Est.) | Scaling |
    |---|---:|---:|---:|
    | Render / compute passes | **8 passes (`O(1)`)** | ~80–110 passes (`O(N)`) | **Constant vs. linear** |
    | Offscreen + drawable VRAM | **51.7 MiB** (`20.4 MiB` offscreen + 2× `.bgra8`) | ~123–140 MiB (FP16 drawables + per-view caches) | **~2.4–2.7× less** |
    | Glass surface draw calls | **1 instanced draw / layer** | ≥30 draws + per-view blur pyramids | **Single instanced pass** |

- **100 MB Markdown Virtualization:** `mappedIfSafe` UTF-8 indexing, `O(N/256)` chunk prefix sums (`~0.4 ms` measured live resize reflow across `496k–543k` blocks; automated regression guard `< 5 ms`), synchronous visible-block rendering in the same Metal command buffer, and parallel SIMD search.
- **True `0 Hz` Idle, App Nap & Startup Hygiene:** `CADisplayLink` pauses completely at rest, the latency-critical App Nap exemption is released after `1.5 s` of idle, focused carets settle after `10.6 s` so the AGX GPU driver can release its idle heap, `Compositor.enterIdleMemoryReclaim()` marks offscreen & glyph atlas pages `MTLPurgeableState.volatile`, and build-time precompiled `.metallib` + **11 lazy PSOs** + disk `MTLBinaryArchive` eliminates cold MSL shader compile stalls.
- **1-NSView Canvas Architecture:** The Metal canvas itself is always **1 `NSView`** (`ZeroKitCanvasView`) with lazy `NSAccessibility` (22 semantic roles including `AXSlider`, `AXPopUpButton`, `AXTextArea`), `NSTextInputClient`, and raw `NSEvent` routing. Behind-window desktop glass defaults to `.opaque` (`1 NSView`), offers App Store–safe `.systemDesktopGlass` (`NSGlassEffectView` / `NSVisualEffectView`), and keeps `.caBackdropLayer` strictly opt-in for direct-distribution experimentation.

---

## Standalone 3-Way Native Markdown Benchmark (10 MB & 100 MB)

100% compiled native harnesses (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) built directly from this repo — **zero dylib injection, zero third-party binaries** — opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB) in isolated Release processes. Reproducible via `./Benchmarks/run.sh` or inside **Lists → Benchmark**. Full 60 Hz & 120 Hz methodology and proxy definitions in [`Benchmarks/RESULTS.md`](Benchmarks/RESULTS.md).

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

*Note: On a 60 Hz display (`Benchmarks/RESULTS.md`), AppKit `NSTableView` matches ZeroKit at 60 FPS with slightly lower RAM — a useful reminder that AppKit's virtualized table engine is still solid at 60 Hz, while ZeroKit pulls cleanly ahead under 120 Hz ProMotion live resize/scrub and enables GPU-native optics and layouts AppKit cannot express. `BenchSwiftUI` uses `ScrollView + LazyVStack` because `SwiftUI.List` over 497k rows eagerly walks row descriptors and exceeds 3 GB RAM before Frame 1.*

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

# Or run directly via SwiftPM
swift run -c release ZeroKitShowcase

# Run all 43 GPU, pixel-parity, 40-year era, physics, swipe, controls, IME, and accessibility tests
swift test

# Run headless 2560x1600 GPU & resize benchmarks
swift run -c release ZeroKitShowcase --benchmark
swift run -c release ZeroKitShowcase --benchmark-markdown

# Verify live NSAccessibility tree & 1-NSView canvas invariant
swift run -c release ZeroKitShowcase --verify-ax

# Run standalone 3-way native Markdown benchmark suite
./Benchmarks/run.sh
```

---

## Using the Agent Skill

Copy [`skills/zerokit-ui`](skills/zerokit-ui) into your coding agent's skills directory (e.g., `~/.claude/skills/`, `~/.gemini/config/skills/`, or `.agents/skills/`):

```bash
cp -R skills/zerokit-ui ~/.claude/skills/zerokit-ui
```

The skill stays intentionally lean (`SKILL.md` + `references/metal-invariants.md`) and directs your agent straight to ZeroKit's canonical source files rather than duplicating signatures. See [`Docs/METAL_UI_GOTCHAS.md`](Docs/METAL_UI_GOTCHAS.md) for the deep engineering write-up behind each invariant.

---

## What This Proves vs. Production Scaling Boundaries

ZeroKit was built in 3 days to prove the core systems architecture — not to pretend every OS iceberg disappears overnight. Here is the exact engineering boundary if you adopt this pattern in a large production app:

| Area | Solved in ZeroKit Today | What Production Scale Still Requires |
|---|---|---|
| **GPU Compositing & Optics** | Shared `O(1)` 6-mip blur pyramid, 256 px-bucketed render targets, synchronous `presentsWithTransaction` resize, `0 Hz` idle + App Nap release + volatile VRAM reclaim | Shared cross-window `Compositor` / `GlyphAtlas` pool if an app opens 5+ simultaneous Metal windows (to avoid per-window offscreen VRAM multiplication) |
| **Virtualization & Layout** | `O(N/256)` prefix-sum chunk reflow (`0.4 ms` for 100 MB), 2,000-item spring masonry, 1M-cell spreadsheet, two-pass Flexbox (`FlexLayout`) | Intrinsic text-measuring layout pass, `flex-wrap`, RTL layout mirroring, and Dynamic Type scaling for complex localized form screens |
| **Text & IME** | CoreText shaping (Latin, CJK, Arabic, Emoji), Swedish dead keys, multi-clause CJK IME, native macOS Look Up / Share / Speech menus | Rope / piece-table buffer (replacing whole-`String` edits for huge editable docs), true visual Bidi caret/disjoint selection, `UITextInput` on iOS, and Writing Tools / spellcheck |
| **Accessibility** | Lazy on-demand `NSAccessibility` / `UIAccessibilityElement` projection across 22 semantic roles (`AXSlider`, `AXPopUpButton`, `AXTextArea`, etc.) + modal focus trapping | Full VoiceOver document rotors, virtualized off-screen list row announcements, `accessibilityCustomActions` on iOS swipe rows, and automated AX regression testing |
| **OS Integration** | `ZeroKitCanvasRepresentable` hybrid SwiftUI/AppKit embedding, App Store–safe `.systemDesktopGlass` fallback | Native cross-app Drag & Drop, Printing/PDF pagination, Services, and window-escaping native `NSMenu`/popovers (best handled via hybrid AppKit bridges rather than re-inventing inside the canvas) |

The point isn't that a 3-day proof of concept already solves everything in the right-hand column — it's that **you never need all of it up front**, and **you're never blocked on Apple when you do**. Use native AppKit/UIKit where OS services win (`ZeroKitCanvasRepresentable`), and use this same agent-driven loop + invariant test suite to fill in only the exact right-column capabilities your app actually needs, on your own schedule.

---

## License, Media & Trademark Notice

- **Source Code & Skill — MIT License:** All source code in `Sources/`, `Examples/`, `Benchmarks/`, `Tests/`, `Scripts/`, `Docs/`, and `skills/`, as well as the 12 original editorial gallery photos in `Sources/ZeroKitShowcase/Resources/Photos/01_*.jpg`–`12_*.jpg`, are licensed under the **MIT License** (see [`LICENSE`](LICENSE)).
- **Time Machine Showcase Tribute Assets (Excluded from MIT):** The `Time Machine` tab in `ZeroKitShowcase` is a non-commercial educational tribute to 40 years of Apple UI history. Historical macOS desktop icons in `Sources/ZeroKitShowcase/Resources/EraIcons/`, era wallpaper tributes, and Apple marks/trademarks remain the property of Apple Inc. and are **not** covered by the MIT grant. The reusable engine modules (`ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`) contain **zero** Apple assets.
