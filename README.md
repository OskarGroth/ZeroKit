# ZeroKit

*What does software engineering look like when humans are no longer writing the code?*

> 🎬 **MEDIA PLACEHOLDER — Hero Reel / Overview Screenshot**
> *(Drop in a 15–30 s sizzle reel GIF/MP4 or hero screenshot showing ZeroKitShowcase in action.)*
> <!-- ![ZeroKit Showcase Overview](Docs/Media/hero.png) -->

For decades, UI frameworks existed so developers could leverage them to rapidly build applications without having to write and maintain a renderer, layout engine, and control library from scratch. Going straight to the GPU only made sense for big teams shipping games or AAA apps — everyone else stayed inside SwiftUI, AppKit, or UIKit and lived with their layout and scrolling ceilings.

Coding agents are changing that math. **What if you could just build things directly when you need to?**

I spent a few days with coding agents testing how far a single developer can push that idea on Apple Silicon. ZeroKit is the result: native-feeling macOS and iOS UI rendered straight to Metal inside **1 `NSView`** (and **1 `UIView`** on iPhone), with 0 retained view trees and 0 Hz at idle.

### Why This Changes Things

When writing and maintaining low-level code stops being the scarce resource, the calculus around abstractions flips:

1. **You own the pixels.** No fighting a black-box layout engine, no cell-recycling or bitmap-caching machinery just to hold 120 Hz, and no wall separating everyday controls from custom shaders, physics, or 3D.
2. **Keep the OS boundary, own the pixels inside it.** Let AppKit and UIKit own the operating system shell — windows, menu bars, file panels, system menus, and printing — and drop a direct-to-Metal surface (`ZeroKitCanvasRepresentable` / `ZeroKitIOSCanvasRepresentable`) into the views where fluidity, scale, or craft defines your product.
3. **Agents can maintain GPU UI — if you give them eyes.** Historically, custom GPU UIs rotted because you couldn't inspect them in CI or tell when an invisible rect quietly ate a click. ZeroKit pairs its renderer with **47 automated GPU/AX/IME tests**, headless 2× Retina snapshots, and a CLI/MCP inspector (`--agent-inspect` + [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py)) that dumps hit regions, live `NSAccessibility` trees, and ghost-click diagnostics.

### This Is Not a UI Framework

ZeroKit is intentionally **not** a drop-in replacement for SwiftUI, AppKit, or UIKit, and it isn't trying to become another giant black-box dependency you wait on for bug fixes.

The point is the opposite: every piece of `ZeroKitCore` is small, readable, zero-dependency Swift + Metal that your AI agent can understand in seconds and bend to your exact product. When your app needs something that isn't here yet, you don't file an issue and wait — you build that exact primitive directly and lock it down with `--agent-inspect` and `swift test`.

#### How to Use This Repo

Think of ZeroKit like **shadcn/ui for Metal**: clone it, copy the pieces you want into your app, and make them yours.

- **Embed a Metal surface in an existing app:** Copy `Sources/ZeroKitCore/` plus `Sources/ZeroKitMac/` or `Sources/ZeroKitIOS/`, and mount it only where you want 120 Hz control.
- **Steal individual subsystems:** Grab just the `O(1)` Liquid Glass shader + `Compositor`, the CoreText `GlyphAtlas`, the 100 MB Markdown layout engine, or the `NSAccessibility` / `UIAccessibilityElement` bridge.
- **Pair it with your coding agent:** Copy [`skills/zerokit/`](skills/zerokit/) into `~/.claude/skills/`, `~/.gemini/config/skills/`, or `.agents/skills/`, and wire up [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py) so your agent can visually verify its own changes.

---

## Inside the Showcase

The best way to get a feel for it is to open `ZeroKitShowcase.app` (8 tabs on macOS, plus extras under `⌘K`) and the iOS companion (`ZeroKitIOSShowcase.app`) and explore.

### 1. 40-Year Apple UI Time Machine (`Time Machine`)

> 🎬 **MEDIA PLACEHOLDER — Time Machine Scrubbing Across All 6 Eras**
> *(Record scrubbing from 1984 System 1 through 2009 Snow Leopard to 2026 Liquid Glass with **Sync Style** on.)*
> <!-- ![40-Year Apple UI Time Machine](Docs/Media/time-machine.gif) -->

An entire interactive macOS desktop living inside 1 `NSView` that continuously morphs across six eras — **1984 System 1 → 1997 Mac OS 8 → 2001 Aqua → 2009 Snow Leopard → 2014 Yosemite → 2026 Liquid Glass** — including an option to morph the outer app window itself. When your visual language is just shaders and data, redesigning an entire OS aesthetic becomes a slider.

---

### 2. Shatter Window (`Motion → Shatter`)

> 🎬 **MEDIA PLACEHOLDER — Shatter Window Dropping Live UI Onto the Desktop**
> *(Capture clicking **Shatter Window**, picking up and tossing fallen controls on the desktop, and clicking **Reform Window**.)*
> <!-- ![Shatter Window Demo](Docs/Media/shatter-window.gif) -->

Crack the app's own window apart and drop every live control — tabs, buttons, footer, even the traffic lights — onto your macOS desktop as rigid bodies. Nothing turns into a static screenshot: you can pick up, fling, and click controls while they're tumbling across your wallpaper, then snap the window back together.

---

### 3. 2D, 3D Open Book & 3D AR Typography (`Motion → Reflow`)

> 🎬 **MEDIA PLACEHOLDER — 2D ↔ 3D Book ↔ 3D AR Typography Reflow**
> *(Show live text reflow around the glass orb, then morphing into **3D** and **3D AR** while still selecting and typing.)*
> <!-- ![Editorial Reflow 2D, 3D, and 3D AR](Docs/Media/reflow-3d-ar.gif) -->

Live editable editorial typography that reflows around a refractive glass orb at 120 Hz — and seamlessly morphs into a 3D open book or hardware Z-buffered 3D AR letters floating over a desk, while staying fully clickable, selectable, and editable the entire time.

---

### 4. Liquid Toolbar & Mitosis (`Motion → Liquid`)

> 🎬 **MEDIA PLACEHOLDER — Liquid Toolbar Stretching, Budding & Fusing**
> *(Show pulling orbs out of the dock to stretch the meniscus bridge, budding new orbs, and fusing them back.)*
> <!-- ![Liquid Toolbar and Mitosis Controls](Docs/Media/liquid-mitosis.gif) -->

An elastic Liquid Glass toolbar and satellite controls rendered from a single smooth-minimum signed-distance field. Pull orbs out to stretch and snap a refractive meniscus bridge, bud new controls via mitosis, or fuse them back — continuous optical geometry that rectangular layer trees can't really express.

---

### 5. 100 MB Markdown & 120 Hz Streaming Transcript (`Lists`)

> 🎬 **MEDIA PLACEHOLDER — 100 MB Markdown Scrub + Streaming Agent Transcript**
> *(Show scrubbing and `⌘F` search through 100 MB Markdown, plus the `Stream` submode holding your scroll position steady.)*
> <!-- ![100 MB Markdown and 120 Hz Streaming Transcript](Docs/Media/lists-stream.gif) -->

Built for the two list workloads that usually make native frameworks sweat: instant scrubbing and live resize on `100 MB` Markdown (`~497k` blocks, alongside a live SwiftUI twin and a 3-way native benchmark), plus a `Stream` coding-agent transcript that streams tokens and expanding tool/diff cards while holding **`0.0 pt` scroll-anchor drift** as you read or select text above.

---

### 6. Masonry Grid, 1M-Cell Sheet & 36.5k-Event Calendar (`Grid`)

> 🎬 **MEDIA PLACEHOLDER — Masonry Zoom, 1M-Cell Sheet & 36,500-Event Calendar**
> *(Show zooming the 2,000-item gallery beside SwiftUI, diving into the 1M-cell sheet, and panning/zooming the 36.5k-event calendar.)*
> <!-- ![Masonry Grid, 1M-Cell Sheet, and 36.5k Calendar](Docs/Media/grid-sheet.gif) -->

Three dense 2D spatial canvases on the same tab: a **2,000-item** spring-reflowing photo/video gallery with a live SwiftUI Scroll + Resize duel, a **1,048,576-cell** live formula spreadsheet, and **Calendar 36.5k** — 36,500 overlapping events across 12 calendars and 365 days with continuous pan, `1D ↔ 14D` zoom, animated filter reflow, and live drag-to-reschedule with **zero cell recycling** and **0 MB of cached event-block bitmaps**.

---

### 7. Liquid Glass Blind Test & macOS 27 Controls (`Glass` & `Controls`)

> 🎬 **MEDIA PLACEHOLDER — Liquid Glass Blind Test & Controls Side-by-Side**
> *(Show the randomized Apple vs. ZeroKit Liquid Glass blind test and the 1-NSView Controls mirror next to SwiftUI.)*
> <!-- ![Liquid Glass Parity and macOS 27 Controls](Docs/Media/glass-controls.gif) -->

Put pure-Metal Liquid Glass directly next to Apple's live `.glassEffect(.regular)` in a randomized **Blind Test** (`0.31 / 255` avg MAE across 6 captured macOS 27 scenes), and inspect a full set of reference macOS 27 controls rendered in `1 NSView` mirrored live against native SwiftUI (`~59 NSViews`).

---

### 8. Agent Verification, Swipe & Multilingual Text (`Agent`, `Motion → Swipe`, `Text`)

> 🎬 **MEDIA PLACEHOLDER — 3D Click X-Ray, Swipe Inbox & Multilingual Editor**
> *(Show peeling UI layers in `Agent → Click X-Ray` to catch a ghost click, or triggering a headless 2× Retina snapshot.)*
> <!-- ![Agent Verification, Swipe, and Multilingual Text](Docs/Media/extras.png) -->

- **`Agent`:** Peel the live UI into 3D layers (`Click X-Ray`) to catch invisible hit-region blockers with `diagnoseClick`, or run on-demand headless 2× Retina snapshots + watch `0 Hz` idle telemetry (`Headless & 0 Hz`).
- **`Motion → Swipe` & `Text`:** Tactile rubber-banding swipe actions and a CoreText-shaped Metal text editor with dead keys, CJK IME, Arabic RTL, Emoji, `⌘F` search, and live `NSAccessibility` / VoiceOver inspection.

---

### 9. iOS Companion — Same `ZeroKitCore`, 1 `UIView` (`ZeroKitIOS`)

> 🎬 **MEDIA PLACEHOLDER — iOS Showcase on iPhone / Simulator**
> *(Side-by-side clip of Swipe, Grid, Glass, and Reflow running on iPhone with multi-touch.)*
> <!-- ![ZeroKit iOS Showcase](Docs/Media/ios-showcase.gif) -->

`ZeroKitCore` has **zero `import AppKit`, `UIKit`, or `SwiftUI`**. The exact same Swift + Metal engine compiles unchanged for iOS 17+ and drives a 1-`UIView` iOS app (`Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift`) with 120 Hz ProMotion, `0 Hz` idle suspend, multi-touch, haptics, and VoiceOver projection.

```bash
./Scripts/build-ios-sim.sh
```

---

## Benchmarks: 10 MB & 100 MB Markdown

To keep the numbers honest, this repo builds three standalone, isolated Release apps from scratch (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) — **zero dylib injection, zero third-party binaries** — opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB).

Run it yourself with `./Benchmarks/run.sh` or inside **Lists → Benchmark**. Full 60 Hz & 120 Hz methodology lives in [`Benchmarks/RESULTS.md`](Benchmarks/RESULTS.md).

### 100 MB Synthetic Markdown — 120 Hz ProMotion, MacBook Pro (M1 Max)

| Framework | Cold Open → Frame | Scrub FPS | Blanks | Resize p95 | Drops | Search | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (Metal)** | **221.4 ms** | **111.3** | **0 / 334** | **3.07 ms** | **20** | **4.2 ms** | 86.7 MiB |
| AppKit (`NSTableView`) | 225.8 ms | 88.5 | 0 / 266 | 6.94 ms | 130 | 18.5 ms | **77.9 MiB** |
| SwiftUI (`LazyVStack`) | *Timed out (>38 s UI hang)* | — | — | — | — | — | — |

### 10 MB Synthetic Markdown — 120 Hz ProMotion, MacBook Pro (M1 Max)

| Framework | Cold Open → Frame | Scrub FPS | Blanks | Resize p95 | Drops | Search | Settled RAM |
|---|---:|---:|---:|---:|---:|---:|---:|
| **ZeroKit (Metal)** | 163.8 ms | **109.1** | **0 / 328** | 4.07 ms | **24** | **0.5 ms** | 76.0 MiB |
| AppKit (`NSTableView`) | 163.5 ms | 89.3 | 0 / 268 | 6.82 ms | 125 | 2.0 ms | **47.6 MiB** |
| SwiftUI (`LazyVStack`) | **140.9 ms** | 11.0 | — | 2.81 ms | 34 | 2.1 ms | 173.5 MiB |

*Honest footnote: On a 60 Hz external display (`Benchmarks/RESULTS.md`), AppKit's `NSTableView` matches ZeroKit at 60 FPS with slightly lower RAM — AppKit's virtualized table engine is still rock-solid at 60 Hz. ZeroKit pulls cleanly ahead under 120 Hz ProMotion live resize and scrubbing, and unlocks GPU-native optics, physics, and layouts AppKit can't express. (`BenchSwiftUI` uses `ScrollView + LazyVStack` because `SwiftUI.List` over 497k rows eagerly walks row descriptors and crosses 3 GB RAM before Frame 1.)*

---

## Where Native Still Wins (Honest Boundaries)

ZeroKit was built in a few days to prove out the hard primitives, not to check every AppKit/UIKit box. If you take this architecture into a shipping app, here is what's solid today vs. where to hand off to native views or extend next:

| Area | Built in ZeroKit Today | Where to Hand Off or Extend Next |
|---|---|---|
| **GPU Compositing & Optics** | Shared `O(1)` 6-mip blur pyramid (`0.31 / 255` avg MAE vs. macOS 27 captures), 256 px-bucketed targets, synchronous live resize, `0 Hz` idle + App Nap release + volatile VRAM reclaim | Share one cross-window `Compositor` / `GlyphAtlas` pool if your app opens 5+ simultaneous Metal windows |
| **Virtualization & Streaming** | `O(N/256)` prefix-sum chunk reflow (`0.38 ms` for 100 MB), 120 Hz streaming transcript with `0.0 pt` anchor drift, 36.5k-event calendar, 2,000-item spring masonry, 1M-cell sheet | Add intrinsic text-measuring layout, `flex-wrap`, RTL layout mirroring, and Dynamic Type scaling for complex localized forms |
| **Text & IME** | CoreText shaping (Latin, CJK, Arabic, Emoji), Swedish dead keys, multi-clause CJK IME, native macOS Look Up / Share / Speech menus | Swap to a rope / piece-table buffer for huge editable docs, add visual Bidi caret & disjoint selection, wire `UITextInput` on iOS, and delegate Writing Tools / spellcheck to `NSTextView` where needed |
| **Accessibility** | Lazy on-demand `NSAccessibility` / `UIAccessibilityElement` projection across 22 semantic roles + modal focus trapping + `--agent-inspect` verification | Add VoiceOver document rotors, off-screen virtualized list row announcements, and `accessibilityCustomActions` on iOS swipe rows |
| **OS Integration** | `ZeroKitCanvasRepresentable` hybrid SwiftUI/AppKit embedding, App Store–safe `.systemDesktopGlass` fallback (`.caBackdropLayer` strictly opt-in) | Delegate cross-app Drag & Drop, Printing/PDF pagination, Services, and window-escaping native `NSMenu`/popovers to AppKit/UIKit |

---

## Quick Start

### Prerequisites
- **Apple Silicon Mac** running **macOS 14+** (macOS 26/27 SDK + Xcode required to compile the Showcase's `.glassEffect` / `NSGlassEffectView` comparison overlays; `ZeroKitCore` itself targets macOS 14+ with zero AppKit/SwiftUI imports).
- **Swift 5.10+ / Xcode** (`swift run` and `swift test` work out of the box using the committed precompiled shaders).
- **`./Scripts/build-app.sh`** also requires **Python 3** and the **Xcode Metal Toolchain** (`xcrun -sdk macosx metal` / `metallib`).

```bash
# Build & launch macOS ZeroKitShowcase.app
./Scripts/build-app.sh
open ZeroKitShowcase.app

# Build, install, and launch the 1-UIView iOS Showcase on the booted iOS Simulator
./Scripts/build-ios-sim.sh

# Run all 47 GPU, pixel-parity, 40-year era, 3D reflow, window-shatter, calendar, streaming, IME, and AX tests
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

## License, Media & Trademark Notice

- **Source Code & Skill — MIT License:** All source code in `Sources/`, `Examples/`, `Benchmarks/`, `Tests/`, `Scripts/`, `Docs/`, and `skills/`, as well as the original gallery and AR study photos in `Sources/ZeroKitShowcase/Resources/Photos/` (excluding `era_*.jpg`), are licensed under the **MIT License** (see [`LICENSE`](LICENSE)).
- **Time Machine Showcase Tribute Assets (Excluded from MIT):** The `Time Machine` tab in `ZeroKitShowcase` is a non-commercial educational tribute to 40 years of Apple UI history. Historical macOS desktop icons in `Sources/ZeroKitShowcase/Resources/EraIcons/`, era wallpaper tributes (`era_*.jpg`), and Apple marks/trademarks remain the property of Apple Inc. and are **not** covered by the MIT grant. The reusable engine modules (`ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`) contain **zero** Apple assets.

---

Built by [Oskar Groth](https://oskargroth.com) · [Superspace](https://superspace.sh) · [@oskargroth](https://x.com/oskargroth)
