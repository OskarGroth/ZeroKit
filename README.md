# ZeroKit

> **1 `NSView` (macOS) / 1 `UIView` (iOS). 0 retained view diffing. 0 Hz at idle.**
>
> **The era of depending on legacy OS UI frameworks is over.** ZeroKit is a proof of concept, a **shadcn-style copy-and-own Metal UI substrate**, and a lean coding-agent skill showing what happens when you and your agents own the entire UI stack directly on Apple Silicon Metal.

---

## Why ZeroKit Exists

ZeroKit is **not** a third-party UI library trying to become a permanent AppKit replacement. **We built it to prove a point.**

For decades, building a custom UI domain directly on the GPU was irrational: it cost months of manual labor up front, plus a recurring maintenance tax every time Apple shipped a new OS visual language or subtly broke layout behavior. Relying on AppKit, SwiftUI, or Electron was both a speed boost and an insurance policy for free future OS updates.

**In the era of frontier coding agents, that equation has flipped:**

- **You move faster off the kits.** Instead of fighting opaque layout invalidation, view recycling bugs, or filing Feedback Assistant tickets and waiting months for an OS point release, you and your agent own every pixel and fix any bug in real time.
- **OS visual refreshes become a 10-minute prompt.** Updating a clean, self-owned Metal domain for a new OS aesthetic (like Liquid Glass) is a single focused agent session — not a multi-month rewrite.
- **Backport new visuals and interactions to older OS versions.** Features and aesthetics aren't gated by Apple's newest macOS release; you can ship them to users running macOS versions from years ago.
- **Zero ceiling on craft and performance.** Once you aren't boxed into what AppKit or SwiftUI permits, your agents can build interactions that simply don't exist in Apple's kits — 120 Hz circular text reflow, 100 MB zero-blanking Markdown, 2,000-item spring masonry grids, liquid glass metaballs, or tactile swipe actions with Force Touch haptics built from scratch in two prompts.

### How to Use This Repo (shadcn-style)

Don't lock your app into *ZeroKit* as a black-box dependency either. Use it in three ways:

1. **Run the Showcases (macOS `ZeroKitShowcase.app` & iOS `ZeroKitIOSShowcase.app`)** — Interactive side-by-side macOS comparisons against live native **SwiftUI** and **AppKit** across 6 primary tabs (**Grid, Lists, Glass, Motion, Controls, Text**; extra proofs under `⌘K`), plus a **1-`UIView` iOS Showcase** running the exact same `ZeroKitCore` engine on iPhone.
2. **Copy & Own the Substrate (`ZeroKitCore` + `ZeroKitMac` / `ZeroKitIOS`)** — Zero-dependency MIT building blocks (`Compositor`, `RenderContext`, `ZeroKitShaders`, `GlyphAtlas`, `TexturePool`, `SpringPhysics`, `FlexLayout`, `TextEditorState`, `ZeroKitCanvasView`, `ZeroKitIOSCanvasView`, `ZeroKitAccessibilityBridge`) with **zero `import AppKit` / `UIKit` / `SwiftUI`** in `ZeroKitCore`. Fork or copy the substrate into your app and let your agent build your exact UI on top — or embed it selectively via `ZeroKitCanvasRepresentable` / `ZeroKitIOSCanvasRepresentable`.
3. **Give Your Agent the Lean Skill ([`skills/zerokit-ui/`](skills/zerokit-ui/))** — A ~100-line skill encoding the **14 non-obvious macOS/Metal invariants** (synchronous live resize, 0 Hz idle & AGX driver reclaim, `.rgba16Float` NaN mip traps, shared 6-mip blur pyramids, hardware vibrant glass text, `O(N/256)` virtualization, trackpad momentum isolation, `performKeyEquivalent`, CJK IME, and lazy `NSAccessibility`) pointing directly to the canonical source files so nothing drifts.

---

## Showcase Tabs

| Tab | What It Proves |
|---|---|
| **Grid** | **2,000-item** mixed-aspect Masonry photo/video gallery with 2–10 column contact-sheet zoom, 120 Hz spring reflow, interruptible hero lightbox, live **SwiftUI twin** + simultaneous **Scroll + Resize** 5 s test, and nested **1M-Cell Spreadsheet** (`1024×1024` live formula grid) |
| **Lists** | `100k` variable-height feed, `10 MB` / `100 MB` full-width syntax-highlighted Markdown (`Open .md`), simultaneous **Scroll + Resize** 5 s test, native macOS right-click **Look Up / Search / Share / Speech** + Force Click Quick Look, `⌘F` multi-core search, live SwiftUI twin, and standalone real-process **Benchmark & Live Race** runner |
| **Glass** | Live side-by-side ZeroKit Metal vs. Apple `.glassEffect(.regular)` A/B comparison, randomized zero-tell **Blind Test**, and behind-window **Desktop Glass / `CABackdropLayer`** SDF cutouts |
| **Motion** | Four GPU-native interaction regimes: **Liquid** (`smin` Liquid Glass metaball fusion over macro photography), **Reflow** (live editable & selectable serif text editor with 120 Hz circular-silhouette reflow around a draggable Liquid Glass orb, caret, drag/word/paragraph selection, and native right-click Look Up/Search/Share/Speech), **Swipe** (tactile Apple Mail-style swipe actions with trackpad/pointer isolation, rubber-banding, Force Touch haptics & spring collapse — built from scratch in 2 prompts), and **Shatter** (144-shard photo disintegration & cursor swirl) |
| **Controls** | Reference macOS 27 Metal controls side-by-side against live native SwiftUI (`1 NSView` Metal canvas vs. `~59 NSViews` in the SwiftUI pane), bidirectional **Sync: On/Off**, **Eras** 40-year morph toggle, live **Accessibility simulation strip** (`Contrast`, `Reduce Motion`, `Reduce Transp.`, `On/Off`, `Inactive`), macOS 27 `LiftLayer` clear refractive glass lenses (`50×31 pt` on pressed switches, `26×21 pt` on dragged sliders), proportional segmented control, `6 pt` slider track, `8 pt` progress bar, floating pure Regular Liquid Glass pop-up menu, and active/inactive window tint transitions |
| **Text** | Pure-Metal multilingual editor (Swedish dead keys, CJK multi-clause IME, Arabic RTL, Color Emoji, `⌘F` live search highlights & Return next-match jump) + live `NSAccessibility` / VoiceOver inspector |
| **Time Machine** | Complete, 100% interactive macOS desktop inside 1 `NSView` — clickable Menu Bar & dropdowns, 6 era-authentic procedural/Display P3 wallpapers, draggable desktop icons, draggable & focusable Finder + System Settings windows, and a 120 Hz parabolic magnifying Dock (including 2007 Leopard's 3D perspective glass shelf!) — seamlessly morphing across **1984 System 1 → 1997 Mac OS 8 → 2001 OS X Aqua → 2007 OS X Leopard → 2014 OS X Yosemite → 2026 Liquid Glass** while ZeroKit's outer chrome stays pure 2026 Glass |

Additional developer proofs (global **40-Year Apple UI Era Time-Slider** via `⌘E` or toolbar clock icon morphing the whole showcase window across all 6 macOS eras — and **1984 → 2001 → 2007 iPhone OS 1 → 2012 iOS 6 → 2014 iOS 7 → 2026 Liquid Glass** on iOS; plus **Interactive Code Diff**, **Inspect Click Layers / 3D Ghost-Click X-Ray**, and **Idle & Snapshot Tools**) are available anytime via **`⌘K`** or **`⌘E`**.

### iOS Showcase (`ZeroKitIOS` — Same `ZeroKitCore`, 1 `UIView`)

The entire `ZeroKitCore` engine (precompiled iOS `.metallib` shaders, shared 6-mip Liquid Glass pyramid, glyph atlas, textures, spring physics, 40-year Apple UI Era shaders, and layout) compiles unchanged for iOS 17+ and drives a **1-`UIView` iOS app** (`Sources/ZeroKitIOS/ZeroKitIOSCanvasView.swift` + `Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift`) with 120 Hz ProMotion `CADisplayLink`, `0 Hz` idle suspend + volatile VRAM reclaim, **simultaneous multi-touch** (scrub the **40-Year Apple UI Era Time-Slider** with one thumb while swiping rows or scrolling the 2,000-item grid with the other!), `UIImpactFeedbackGenerator` haptics, and lazy `UIAccessibilityElement` VoiceOver projection:

| iOS Tab | What It Shows |
|---|---|
| **Swipe** | Tactile Apple Mail-style inbox swipe actions (right Pin, left Snooze/Delete, full-swipe rubber-banding + haptic snap, spring row collapse, Undo toast) — zero `UITableView` / `UICollectionView` |
| **Grid** | **2,000-item** Masonry photo gallery with 2/3/4-column switcher, scroll-edge blur pocket, and interruptible spring Hero Lightbox |
| **Glass** | Interactive Liquid Glass `smin` metaball fusion over Display P3 macro photography with live frost slider and free-drag / orbit physics |
| **Reflow** | 120 Hz circular-silhouette serif text reflow around a draggable refractive Liquid Glass orb |

Build and launch directly on your booted iOS Simulator:
```bash
./Scripts/build-ios-sim.sh
```

---

## Engineering Highlights

- **Shared `O(1)` Liquid Glass Pipeline in Pure Metal (`0.21–0.41 / 255` MAE, `0.31 / 255` avg vs. macOS 27 captures):**
  - Measured across 6 captured macOS 27 Dark & Light reference scenes (`tokyoDark`, `tokyoLight`, `prismLight`, `rampDark`, `rampLight`, `gridDark`) against Apple's `.glassEffect(.regular)` via `ZEROKIT_APPLE_GT_DIR=<dir> swift test --filter testAppleLiquidGlassCalibrationAndPixelParity` (`swift test` runs self-contained synthetic calibration assertions out of the box).
  - Single shared `0.25×` `.rgba16Float` **6-mip** pyramid (`4×4` box copy + 13-tap Gaussian downsample, `0.80×` blur-radius-to-LOD scaling), continuous supercircle SDF + lens refraction, parabolic `MaxLuma` + decoupled luma/chroma `FaceColorMatrix` + edge bleed, specular/diffuse key-fill rim, and hardware-blended `GlyphVibrancy` (`MTLBlendOperation.add` Dark, `reverseSubtract` Light).
  - **Scaling vs. per-view WindowServer compositing** (`2560×1600` Retina, $N = 10$ independent glass views; WindowServer figures are architectural estimates for ungrouped views):

    | Metric | ZeroKit (Measured Shared Pipeline) | Per-View WindowServer (Est.) | Scaling |
    |---|---:|---:|---:|
    | Render / compute passes | **8 passes (`O(1)`)** | ~80–110 passes (`O(N)`) | **Constant vs. linear** |
    | Offscreen + drawable VRAM | **51.7 MiB** (`20.4 MiB` offscreen + 2× `.bgra8`) | ~123–140 MiB (FP16 drawables + per-view caches) | **~2.4–2.7× less** |
    | Glass surface draw calls | **1 instanced draw / layer** | ≥30 draws + per-view blur pyramids | **Single instanced pass** |

- **100 MB Markdown Virtualization:** `mappedIfSafe` UTF-8 indexing, `O(N/256)` chunk prefix sums (~`0.4 ms` measured live resize reflow across `496k–543k` blocks on M5 Max; automated regression guard `< 5 ms`), synchronous visible-block rendering in the same Metal command buffer, and parallel SIMD search.
- **True `0 Hz` Idle & Startup Hygiene:** `CADisplayLink` pauses completely at rest, focused carets settle after `10.6 s` so the AGX GPU driver can release active heap, `Compositor.enterIdleMemoryReclaim()` marks offscreen & glyph atlas pages `MTLPurgeableState.volatile`, and build-time precompiled `.metallib` + **11 lazy PSOs** + disk `MTLBinaryArchive` avoids cold MSL shader compile stalls.
- **1-NSView Canvas Architecture:** The Metal canvas itself is always **1 `NSView`** (`ZeroKitCanvasView`) with lazy `NSAccessibility`, `NSTextInputClient`, and raw `NSEvent` routing (optional side-by-side SwiftUI comparison twins and `systemDesktopGlass` mount additional AppKit/SwiftUI views only when enabled).

---

## Standalone Real-Process Markdown Benchmark (100 MB)

Seeded synthetic 100 MB `.md` file (`496,920` blocks) opened by separate Release processes on **Apple M5 Max (64 GB), macOS 27.0.1 (60 Hz external display)** — reproducible via `./Benchmarks/run.sh` or inside **Lists → Benchmark**. `BenchSwiftUI` uses `ScrollView + LazyVStack` because `SwiftUI.List` over 496k blocks eagerly walks row descriptors and exceeds 3 GB RAM before Frame 1. Full methodology and proxy definitions in [`Benchmarks/RESULTS.md`](Benchmarks/RESULTS.md).

| Framework | Cold Open → Frame | Scrub FPS | Blank-Frame Proxy | Resize FPS (work p95) | Search (`pageCache`) | Settled RAM | NSViews |
|---|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (Metal)** | **122.7 ms** | **59.7** | **0 / 180** | **60.0 (`3.34 ms`)** | **3.0 ms** | **90.0 MiB** | **1** |
| AppKit (`NSTableView`) | 122.1 ms | 59.6 | 0 / 179 | 60.0 (`4.17 ms`) | 6.3 ms | 83.0 MiB | 174 |
| LegendList (`LegendMarkdown.app`, opt-in) | 643.6 ms | 60.0 | 134 / 180 | 60.0 (`5.52 ms`) | — | 562.5 MiB | 302 |
| SwiftUI (`LazyVStack`) | 128.8 ms | 12.1 | — | 0.6 (`2,904 ms`) | 6.1 ms | 1,658.5 MiB | 33 |

*Note: ZeroKit, AppKit, and SwiftUI harnesses are built directly from this repo. `LegendMarkdown.app` is a third-party React Native app (`LegendApp/legend-apps`) and is **not** bundled in this MIT repository.*

### Optional: Adding LegendList (4-Way Benchmark)

To include **LegendList** alongside ZeroKit, AppKit, and SwiftUI in either the CLI suite (`./Benchmarks/run.sh`) or the in-app **Lists → Benchmark** runner:

1. Clone [`LegendApp/legend-apps`](https://github.com/LegendApp/legend-apps) and build an unsigned macOS Release `LegendMarkdown.app` (using Xcode or `xcodebuild -scheme LegendMarkdown -configuration Release CODE_SIGNING_ALLOWED=NO`).
2. Pass its path via `LEGEND_MARKDOWN_APP`:

```bash
# Run the 4-way CLI benchmark suite
LEGEND_MARKDOWN_APP=/path/to/LegendMarkdown.app ./Benchmarks/run.sh

# Or bundle it into your local ZeroKitShowcase.app for the in-app 4-way Live Race
LEGEND_MARKDOWN_APP=/path/to/LegendMarkdown.app ./Scripts/build-app.sh
```

You can also point a prebuilt `ZeroKitShowcase.app` at it at launch time without rebuilding:

```bash
LEGEND_MARKDOWN_APP=/path/to/LegendMarkdown.app open ZeroKitShowcase.app
```

---

## Quick Start

### Prerequisites
- **Apple Silicon Mac** running **macOS 14+** (macOS 26/27 SDK + Xcode required to compile the Showcase's `.glassEffect` / `NSGlassEffectView` comparison overlays; `ZeroKitCore` targets macOS 14+ with zero AppKit/SwiftUI imports).
- **Swift 5.10+ / Xcode** (`swift run` and `swift test` work directly using the committed precompiled shaders).
- **`./Scripts/build-app.sh`** additionally requires **Python 3** and the **Xcode Metal Toolchain** (`xcrun -sdk macosx metal` / `metallib`).

```bash
# Build & package macOS ZeroKitShowcase.app (precompiles .metallib, builds 3 benchmark helpers, stamps SDK, ad-hoc signs)
./Scripts/build-app.sh
open ZeroKitShowcase.app

# Build, install, and launch the 1-UIView iOS Showcase on the booted iOS Simulator
./Scripts/build-ios-sim.sh

# Or run directly via SwiftPM
swift run -c release ZeroKitShowcase

# Run all 42 GPU, pixel-parity, 40-year era, physics, swipe, controls, IME, and accessibility tests
swift test

# Run headless 2560x1600 GPU & resize benchmarks
swift run -c release ZeroKitShowcase --benchmark
swift run -c release ZeroKitShowcase --benchmark-markdown

# Verify live NSAccessibility tree & 1-NSView canvas invariant
swift run -c release ZeroKitShowcase --verify-ax

# Capture 2x Retina Display P3 screenshots + JSON scene dumps (live capture requires Screen Recording permission)
swift run -c release ZeroKitShowcase --capture-dir ./captures
swift run -c release ZeroKitShowcase --capture-live-dir ./captures

# Run standalone Markdown benchmark suite (optional 4th rival: LEGEND_MARKDOWN_APP=/path/to/LegendMarkdown.app)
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

## Honest Trade-Offs

ZeroKit shines when you want complete ownership of latency, optics, virtualization, and custom choreography. Stick with native AppKit/SwiftUI when you primarily need:
- Built-in macOS Writing Tools, inline spellcheck/grammar, Services, and Data Detectors (`NSTextView`)
- Native print/PDF pagination pipelines and full VoiceOver document rotors
- Quick CRUD/settings utility windows where standard SwiftUI beats owning a Metal pipeline

You can also mix both cleanly via `ZeroKitCanvasRepresentable` (`NSViewRepresentable`).

---

## Media & License

- Editorial showcase photography in `Sources/ZeroKitShowcase/Resources/Photos/` is an original AI-generated set created specifically for ZeroKit (zero third-party stock licensing restrictions; gallery photographer credits in the demo are fictional).
- MIT License — see [`LICENSE`](LICENSE).
