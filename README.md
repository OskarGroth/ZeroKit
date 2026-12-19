# ZeroKit

A tiny, copy-and-own Metal UI engine for macOS and iOS — **1 `NSView` on Mac, 1 `UIView` on iPhone, 0 retained view trees, and 0 Hz at idle.**

> 🎬 **MEDIA PLACEHOLDER — Hero Reel / Overview Screenshot**
> *(Drop in a 15–30 s sizzle reel GIF/MP4 or hero screenshot showing ZeroKitShowcase in action — e.g. Liquid Glass + 3D AR Reflow + Shatter Window + Time Machine.)*
> <!-- ![ZeroKit Showcase Overview](Docs/Media/hero.png) -->

For years, most developers treated writing a custom GPU UI engine as completely off-limits — something only massive engineering teams with dozens or hundreds of engineers shipping AAA apps could ever justify. Everyone else stayed inside SwiftUI, AppKit, or UIKit, worked around layout and scrolling ceilings, and waited on the next OS release whenever Apple introduced a new visual material.

I spent about 3 days with frontier coding agents testing whether that rule still holds. ZeroKit is the result: a zero-dependency Metal canvas that hits 120 Hz on 100 MB Markdown, replicates Apple's Liquid Glass within `0.31 / 255` MAE, morphs an entire interactive macOS desktop across 40 years of Apple design, floats live editable 3D AR typography over a desk, and shatters its own live window across your desktop — all inside **1 `NSView`** (and **1 `UIView`** on iPhone).

### Why Frontier Coding Agents Change the Economics

Two shifts make owning your own Metal rendering layer suddenly practical for a single developer or a small team:

1. **You don't have to replace the whole OS.** Keep AppKit and UIKit where they shine — menu bars, Settings windows, Printing/PDF, Writing Tools, system dialogs — and drop a `ZeroKitCanvasRepresentable` / `ZeroKitIOSCanvasRepresentable` into the views where 120 Hz fluidity, massive documents, streaming transcripts, or custom optics actually define your product.
2. **Agents can build and maintain the hard GPU code — if you give them eyes.** Historically, custom GPU UIs rotted because you couldn't inspect them in CI or tell when an invisible rect quietly ate a click. ZeroKit pairs its Metal renderer with **46 automated GPU/AX/IME tests**, headless 2× Retina snapshot diffing, and a CLI/MCP inspector (`--agent-inspect` + [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py)) that dumps semantic `HitRegion` + real `NSAccessibility` trees, replays `click`/`scroll`/`step`/`resize`/`type`/`key` scripts, and catches ghost-click occlusions (`diagnoseClick`).

That also means you aren't tied to Apple's newest OS just to ship modern refractive optics — and you can read [the 3-day forensic build log](Docs/BUILD_LOG.md) to see the 7 real Metal bugs we hit and locked down with regression tests along the way.

### This Is Not a UI Framework

ZeroKit is intentionally **not** a complete drop-in replacement for SwiftUI, AppKit, or UIKit — and after 3 days it isn't pretending to be one. It isn't trying to become another massive black-box framework you add as a dependency and hope keeps up with Apple's next SDK.

The whole point is the opposite: with modern coding agents and a tight GPU/AX verification loop, you can own the pixels directly for the parts of your app where stock frameworks hit a wall — without inheriting 100,000 lines of framework abstraction or waiting for someone else to fix a `LazyVStack` hang or backport a glass material. Every piece of `ZeroKitCore` is small, readable, zero-dependency Swift + Metal that you can understand in an afternoon and bend to your exact app. When your product needs something that isn't built yet (a piece-table rope editor, RTL layout mirroring, a custom shader material), you don't file an issue and wait — you fill in that exact gap using the same pattern and lock it down with `--agent-inspect` and `swift test`.

#### How to Use This Repo

Think of ZeroKit like **shadcn/ui for Metal**: clone it, copy the pieces you want into your own app, and make them yours.

- **Drop a high-speed GPU surface into an existing SwiftUI / AppKit / UIKit app:** Grab `Sources/ZeroKitCore/` plus `Sources/ZeroKitMac/` (for `ZeroKitCanvasRepresentable`) or `Sources/ZeroKitIOS/` (for `ZeroKitIOSCanvasRepresentable`). Keep native macOS/iOS views everywhere else and mount ZeroKit strictly for the feed, editor, canvas, or optical chrome that needs 120 Hz control.
- **Steal individual subsystems:** Take just the `O(1)` 6-mip Liquid Glass shader + `Compositor`, the generational CoreText `GlyphAtlas`, the `O(N/256)` 100 MB Markdown prefix-sum layout engine, or the `NSAccessibility` / `UIAccessibilityElement` bridge.
- **Pair it with your coding agent:** Copy [`skills/zerokit/`](skills/zerokit/) into `~/.claude/skills/`, `~/.gemini/config/skills/`, or `.agents/skills/`, and wire up [`Scripts/zerokit-mcp.py`](Scripts/zerokit-mcp.py) so your agent can render 2× Retina snapshots, inspect hit regions and accessibility trees, and catch ghost clicks automatically as you keep filling in the gaps for your app.

---

## The Demos

The best way to understand ZeroKit is to play with `ZeroKitShowcase.app` (8 tabs on macOS, plus extra proofs under `⌘K`) and the iOS companion app (`ZeroKitIOSShowcase.app`). Every demo below runs inside a single Metal view — alongside live native SwiftUI and AppKit views where side-by-side comparisons make sense.

### 1. 40-Year Apple UI Time Machine (`Time Machine` tab)

> 🎬 **MEDIA PLACEHOLDER — Time Machine Scrubbing Across All 6 Eras**
> *(Record a smooth scrub from 1984 System 1 through 2009 Snow Leopard to 2026 Liquid Glass, ideally with **Sync Style** turned on so the outer window chrome transforms too.)*
> <!-- ![40-Year Apple UI Time Machine](Docs/Media/time-machine.gif) -->

A complete interactive macOS desktop living inside 1 `NSView`: clickable Menu Bar and dropdowns, draggable desktop icons, draggable and resizable Finder (with working sidebar folders and Icon/List views) and System Settings windows, plus a 120 Hz magnifying GPU-SDF Dock.

Drag the timeline scrubber (or hit `⌘E` from anywhere in the app) and the entire desktop continuously morphs across six eras of Apple design:

**1984 System 1 → 1997 Mac OS 8 → 2001 OS X Aqua → 2009 OS X Snow Leopard → 2014 OS X Yosemite → 2026 Liquid Glass**

Flip on **Sync Style** and the era leaks out of the desktop frame onto the outer ZeroKit window itself — complete with anodized-silver unified toolbars, jewel-marble traffic lights, and scope bars in 2009 Snow Leopard, and clean unified chrome in 2014 Yosemite. Under the hood, this is all driven by a single continuous era parameter in Metal shaders and layout metrics — showing how fast an entire visual language can change (or backport) when you own the rendering layer.

---

### 2. Shatter Window & 144-Shard Photo Disintegration (`Motion → Shatter`)

> 🎬 **MEDIA PLACEHOLDER — Shatter Window Dropping Live UI Onto the Desktop**
> *(Capture clicking **Shatter Window**, picking up the fallen tab bar or traffic-light marbles, flinging them across the desktop, and clicking **Reform Window**.)*
> <!-- ![Shatter Window Demo](Docs/Media/shatter-window.gif) -->

You can explode a photo into 144 UV-mapped shards and swirl them around with your cursor — or you can click **Shatter Window**.

The window's backing surface cracks into 96 tumbling beveled squares while every live UI component (the 8-tab navigation bar, brand pill, buttons, FPS footer, and the three traffic lights as rolling marbles) detaches as an independent 2D rigid body and drops onto a transparent full-screen macOS desktop overlay. The fun part: **nothing turns into a static screenshot.** Every fallen control stays 100% live, clickable, and throwable — you can pick up the tab bar from the bottom of your screen, toss it across your wallpaper, click a tab while it's tilted on the floor, or hit **Reform Window** to snap the whole app back together.

Because every element runs through the exact same `RenderContext` rigid-body transform and hit-testing pipeline, arbitrary 2D physics and live interaction come almost for free.

---

### 3. Editorial Reflow: 2D, 3D Open Book & Spatial 3D AR (`Motion → Reflow`)

> 🎬 **MEDIA PLACEHOLDER — 2D ↔ 3D Book ↔ 3D AR Typography Reflow**
> *(Show typing/selecting text while the glass orb drifts through the columns, then toggling into **3D** and **3D AR** with cursor parallax look-around.)*
> <!-- ![Editorial Reflow 2D, 3D, and 3D AR](Docs/Media/reflow-3d-ar.gif) -->

A live, editable, selectable two-column serif editorial spread where text reflows around a drifting (or draggable) Liquid Glass video orb at 120 Hz. Then click two buttons in the toolbar:

- **3D** tilts the spread into a hardcover open-book studio perspective with subtle hover parallax, extruded paper-stack edges, and a ray-traced refractive crystal sphere.
- **3D AR** lifts the words straight off the page into hardware Z-buffered, normal-lit 3D crystal typography floating inside a twilight study room, casting caustic shimmer pools and reflections onto the walnut desk below as you look around with your cursor.

Even tilted in 3D or floating in 3D AR, you can still click into any sentence, drag a text selection, type new paragraphs, and fling the refractive orb through the words — all mapped cleanly through exact ray–plane unprojection into the same glyph layout pass.

---

### 4. Liquid Toolbar & Mitosis Controls (`Motion → Liquid`)

> 🎬 **MEDIA PLACEHOLDER — Liquid Toolbar Stretching, Budding & Fusing**
> *(Show dragging orbs out of the dock to stretch the glossy meniscus bridge, clicking **Bud** (`+`) to split new orbs via mitosis, and clicking **Fuse** to snap them back.)*
> <!-- ![Liquid Toolbar and Mitosis Controls](Docs/Media/liquid-mitosis.gif) -->

An elastic Liquid Glass toolbar and floating satellite orbs hovering over full-bleed photography (Botanical, Prism, and Reinefjord), rendered from a single `smin` signed-distance field (SDF). Grab any orb and pull it away from the dock to watch a refractive meniscus bridge stretch, thin out, and snap with a traveling surface ripple and Force Touch haptic. Hit **Bud (`+`)** to spawn extra orbs via cellular mitosis, or **Fuse** to pull the whole cluster back together.

Every docked and floating orb is still a real interactive control with hit regions and crisp contrast — the kind of continuous optical geometry that's awkward or impossible to fake with rectangular `CALayer` trees.

---

### 5. 100 MB Markdown & 120 Hz Streaming Agent Transcript (`Lists` tab)

> 🎬 **MEDIA PLACEHOLDER — 100 MB Markdown Scrub + Streaming Agent Transcript**
> *(Show fast scrubbing / `⌘F` search through 100 MB Markdown, or the `Stream` submode firing tokens + parallel tool cards while reading scrolled up with zero jump.)*
> <!-- ![100 MB Markdown and 120 Hz Streaming Transcript](Docs/Media/lists-stream.gif) -->

Built for the two list workloads that usually make native frameworks sweat:

- **Massive documents:** A `100k` variable-height feed plus `10 MB` and `100 MB` full-width syntax-highlighted Markdown (and an `Open .md` button for your own files), complete with multi-core `⌘F` search, native macOS right-click **Look Up / Search / Share / Speech**, a live SwiftUI twin, and a standalone 3-way native benchmark runner.
- **120 Hz Streaming Agent Transcript (`Stream`):** Simulates a fast coding agent streaming `200–800 tok/s` of Markdown, fenced code blocks, out-of-order parallel tool-call cards, and live Accept/Reject code diff hunks. Scroll up to read earlier output or highlight a line of code while blocks expand above and below — ZeroKit holds **`0.0 pt` scroll-anchor drift** and keeps your text selection rock-steady.

---

### 6. 2,000-Item Masonry Grid, 1M-Cell Spreadsheet & 36.5k-Event Calendar (`Grid` tab)

> 🎬 **MEDIA PLACEHOLDER — 2,000-Item Masonry Zoom, 1M-Cell Sheet & 36,500-Event Calendar**
> *(Show smoothly zooming 2–10 columns with spring reflow, running the live side-by-side SwiftUI Scroll + Resize stress test, or panning/zooming 36,500 overlapping events across 365 days & 12 calendars at 120 Hz.)*
> <!-- ![2,000-Item Masonry Grid, 1M-Cell Spreadsheet, and 36.5k Calendar](Docs/Media/grid-sheet.gif) -->

Three dense 2D spatial canvases sharing the same tab:
- **Gallery:** A 2,000-item mixed-aspect photo and video gallery with 2–10 column contact-sheet zoom, 120 Hz spring reflow, and an interruptible hero lightbox — paired with a live **SwiftUI twin** and a 5-second unified **Scroll + Resize** stress test.
- **Million Cells:** A `1024×1024` live formula spreadsheet (`1,048,576` cells) with continuous pinch-to-overview zoom virtualized on the same canvas.
- **Calendar 36.5k:** 36,500 overlapping events across 12 color-coded calendars and 365 days (`100` events/day, including full-day 24h blocks, multi-hour shifts, overnight events split across midnight, sticky scrolled titles, and Latin/CJK/Arabic scripts) with continuous horizontal 365-day pan, smooth `1D ↔ 3D ↔ 7D ↔ 14D` log-space spring & cursor-anchored pinch zoom, animated fade/scale + overlap-lane reflow when toggling calendars, live drag-to-reschedule, and a built-in 5-second stress test — all with **zero cell recycling** and **0 MB of cached event-block bitmaps** (`~0.15 ms` Metal encode, `18` draw calls).

---

### 7. Liquid Glass A/B, Blind Test & Reference macOS 27 Controls (`Glass` & `Controls` tabs)

> 🎬 **MEDIA PLACEHOLDER — Liquid Glass Blind Test & Controls Side-by-Side**
> *(Show the side-by-side Apple `.glassEffect(.regular)` vs. ZeroKit Metal comparison or the `1 NSView` vs. `~59 NSViews` Controls mirror with bidirectional Sync.)*
> <!-- ![Liquid Glass Parity and macOS 27 Controls](Docs/Media/glass-controls.gif) -->

- **`Glass`:** Put ZeroKit's pure-Metal Liquid Glass directly next to Apple's live `.glassEffect(.regular)` (`0.21–0.41 / 255` MAE, `0.31 / 255` average across 6 captured macOS 27 Dark & Light scenes), test your eyes in a randomized zero-tell **Blind Test**, and try behind-window **Desktop Glass** SDF cutouts (App Store–safe `.systemDesktopGlass` plus an opt-in `.caBackdropLayer` experiment).
- **`Controls`:** Reference macOS 27 controls rendered in `1 NSView` right next to live native SwiftUI (`~59 NSViews` in the SwiftUI pane) — with bidirectional **Link SwiftUI**, an **Eras** 40-year morph toggle, a live Accessibility simulation strip, refractive `LiftLayer` glass lenses (`50×31 pt` switches, `26×21 pt` sliders), proportional segmented controls, floating pop-up menus, and active/inactive window tint transitions.

---

### 8. Agent Verification, Swipe Inbox & Multilingual Text (`Agent`, `Motion → Swipe`, `Text`)

> 🎬 **MEDIA PLACEHOLDER — 3D Click X-Ray, Swipe Inbox & Multilingual Editor**
> *(Show peeling the live UI into 3D layers in `Agent → Click X-Ray` to catch an invisible click blocker and apply the fix, or running a live headless 2× Retina snapshot in `Agent → Headless & 0 Hz`.)*
> <!-- ![Agent Verification, Swipe, and Multilingual Text](Docs/Media/extras.png) -->

- **Agent Verification (`Agent` tab):** Two sub-modes built to give coding agents deterministic eyes on Metal UI:
  - **`Click X-Ray`:** Peels the live UI into depth-separated 3D layers with projection rails and runs `RenderScene.diagnoseClick(...)` to catch invisible `zOrder` hit-region blockers and verify fixes live — no screenshot guessing.
  - **`Headless & 0 Hz`:** Live `CADisplayLink` 0 Hz suspension telemetry + 1-click **Run Agent Snapshot** executing an offscreen 2× Retina Display P3 pass and dumping the exact layout, `HitRegion`, and `NSAccessibility` JSON tree.
- **Swipe Inbox (`Motion → Swipe`):** Tactile Apple Mail-style swipe actions with trackpad/pointer isolation, rubber-banding, Force Touch haptics, and spring collapse.
- **Multilingual Metal Text & VoiceOver (`Text` tab):** CoreText-shaped pure-Metal editor handling Swedish dead keys, CJK multi-clause IME, Arabic RTL rendering, Color Emoji, and `⌘F` live search highlights, paired with a live `NSAccessibility` / VoiceOver inspector.
- **Command Palette (`⌘K`):** Jump to any tab, the **Interactive Code Diff**, or the global **40-Year Era Time-Slider (`⌘E`)**.

---

### 9. iOS Showcase — Same `ZeroKitCore`, 1 `UIView` (`ZeroKitIOS`)

> 🎬 **MEDIA PLACEHOLDER — iOS Showcase on iPhone / Simulator**
> *(Side-by-side screenshots or short clip of Swipe, Grid, Glass, and Reflow running on iPhone with multi-touch.)*
> <!-- ![ZeroKit iOS Showcase](Docs/Media/ios-showcase.gif) -->

`ZeroKitCore` has **zero `import AppKit`, `UIKit`, or `SwiftUI`** — the exact same engine (precompiled iOS `.metallib` shaders, shared 6-mip Liquid Glass pyramid, generational glyph atlas with deferred page recycling, spring physics, and 40-year era shaders) compiles unchanged for iOS 17+ and drives a **1-`UIView` iOS app** (`Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift`) with four tabs (**Swipe, Grid, Glass, Reflow**), 120 Hz ProMotion `CADisplayLink` (automatically stepping down to 60 Hz in Low Power Mode), `0 Hz` idle suspend + volatile VRAM reclaim, simultaneous multi-touch, `UIImpactFeedbackGenerator` haptics, and lazy `UIAccessibilityElement` VoiceOver projection.

```bash
./Scripts/build-ios-sim.sh
```

---

## Benchmarks: 10 MB & 100 MB Markdown

To keep the numbers honest, this repo builds three standalone, isolated Release apps from scratch (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) — **zero dylib injection, zero third-party binaries** — opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB). `BenchZeroKit` also records hardware display-scanout `presentedTime` percentiles (`presentedP50Ms` / `presentedP95Ms` / `presentedP99Ms`) straight from `Compositor.timingRing`.

Run it yourself with `./Benchmarks/run.sh` or inside **Lists → Benchmark**. Full 60 Hz & 120 Hz methodology and proxy notes live in [`Benchmarks/RESULTS.md`](Benchmarks/RESULTS.md).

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

*Honest footnote: On a 60 Hz external display (`Benchmarks/RESULTS.md`), AppKit's `NSTableView` matches ZeroKit at 60 FPS with slightly lower RAM — a good reminder that AppKit's virtualized table engine is still rock-solid at 60 Hz. ZeroKit pulls cleanly ahead under 120 Hz ProMotion live resize and scrubbing, and opens the door to GPU-native optics, physics, and layouts AppKit simply can't express. (`BenchSwiftUI` uses `ScrollView + LazyVStack` because `SwiftUI.List` over 497k rows eagerly walks row descriptors and crosses 3 GB RAM before Frame 1.)*

---

## Under the Hood

A few concrete numbers from the current engine:

- **Shared `O(1)` Liquid Glass Pipeline (`0.21–0.41 / 255` MAE, `0.31 / 255` avg vs. macOS 27 captures):**
  - Calibrated against 6 captured macOS 27 Dark & Light scenes of Apple's `.glassEffect(.regular)` via `ZEROKIT_APPLE_GT_DIR=<dir> swift test --filter testAppleLiquidGlassCalibrationAndPixelParity` (`swift test` runs self-contained synthetic calibration invariants out of the box).
  - Measured at **`2560×1600` Retina**: **8 total render passes (`O(1)` regardless of how many glass cards are on screen)**, **51.7 MiB** total offscreen + drawable VRAM (`20.4 MiB` offscreen `0.25×` 6-mip `.rgba16Float` pyramid + 2× `.bgra8` drawables), and **1 instanced draw call per glass layer**.
  - Continuous supercircle SDF + lens refraction, parabolic `MaxLuma` + decoupled luma/chroma `FaceColorMatrix` + edge bleed, specular/diffuse key-fill rim, and hardware-blended `GlyphVibrancy` (`MTLBlendOperation.add` Dark, `reverseSubtract` Light).
- **100 MB Markdown Virtualization:** `mappedIfSafe` UTF-8 indexing, `O(N/256)` chunk prefix sums (`~0.38 ms` measured live resize reflow across `496k–543k` blocks on M5 Max; automated regression guard `< 5 ms`), synchronous visible-block rendering in the same Metal command buffer, and parallel SIMD search.
- **True `0 Hz` Idle, App Nap & Fast Cold Start:** `CADisplayLink` stops completely at rest; the latency-critical App Nap exemption releases after `1.5 s` of idle; focused carets settle after `10.6 s` so the AGX GPU driver can release its `~193 MB` idle heap; `Compositor.enterIdleMemoryReclaim()` marks offscreen & glyph atlas pages `MTLPurgeableState.volatile`; and build-time precompiled `.metallib` + **12 lazy PSOs** + disk `MTLBinaryArchive` avoids cold MSL shader compile stalls.
- **Zero-Dependency, Copy-and-Own Core:** `Compositor`, `RenderContext`, `ZeroKitShaders`, `GlyphAtlas`, `TexturePool`, `SpringPhysics`, `FlexLayout`, `TextEditorState`, `ZeroKitCanvasView`, `ZeroKitIOSCanvasView`, and `ZeroKitAccessibilityBridge` — all small enough to read and adapt directly.

---

## Where Native Still Wins (Honest Boundaries)

ZeroKit was built in 3 days to prove out the hard primitives, not to check every AppKit/UIKit box. If you take this architecture into a shipping app, here is what's already solid vs. what you should either hand off to native views or build next:

| Area | Built in ZeroKit Today | Where to Hand Off or Extend Next |
|---|---|---|
| **GPU Compositing & Optics** | Shared `O(1)` 6-mip blur pyramid, 256 px-bucketed render targets, synchronous `presentsWithTransaction` live resize, `0 Hz` idle + App Nap release + volatile VRAM reclaim | Share one cross-window `Compositor` / `GlyphAtlas` pool if your app opens 5+ simultaneous Metal windows |
| **Virtualization & Streaming** | `O(N/256)` prefix-sum chunk reflow (`0.38 ms` for 100 MB), 120 Hz streaming transcript with `0.0 pt` scroll-anchor preservation, 2,000-item spring masonry, 1M-cell sheet, two-pass `FlexLayout` | Add intrinsic text-measuring layout, `flex-wrap`, RTL layout mirroring, and Dynamic Type scaling for complex localized forms |
| **Text & IME** | CoreText shaping (Latin, CJK, Arabic, Emoji), Swedish dead keys, multi-clause CJK IME, native macOS Look Up / Share / Speech menus | Swap to a rope / piece-table buffer for huge editable docs, add visual Bidi caret & disjoint selection, wire `UITextInput` on iOS, and delegate Writing Tools / spellcheck to `NSTextView` where needed |
| **Accessibility** | Lazy on-demand `NSAccessibility` / `UIAccessibilityElement` projection across 22 semantic roles (`AXSlider`, `AXPopUpButton`, `AXTextArea`, etc.) + modal focus trapping + `--agent-inspect` verification | Add VoiceOver document rotors, off-screen virtualized list row announcements, and `accessibilityCustomActions` on iOS swipe rows |
| **OS Integration** | `ZeroKitCanvasRepresentable` hybrid SwiftUI/AppKit embedding, App Store–safe `.systemDesktopGlass` fallback (`.caBackdropLayer` strictly opt-in) | Delegate cross-app Drag & Drop, Printing/PDF pagination, Services, and window-escaping native `NSMenu`/popovers to AppKit/UIKit |

---

## Quick Start

### Prerequisites
- **Apple Silicon Mac** running **macOS 14+** (macOS 26/27 SDK + Xcode required to compile the Showcase's `.glassEffect` / `NSGlassEffectView` comparison overlays; `ZeroKitCore` itself targets macOS 14+ with zero AppKit/SwiftUI imports).
- **Swift 5.10+ / Xcode** (`swift run` and `swift test` work out of the box using the committed precompiled shaders).
- **`./Scripts/build-app.sh`** also requires **Python 3** and the **Xcode Metal Toolchain** (`xcrun -sdk macosx metal` / `metallib`).

```bash
# Build & launch macOS ZeroKitShowcase.app (precompiles .metallib, builds 3 native benchmark helpers, stamps SDK, ad-hoc signs)
./Scripts/build-app.sh
open ZeroKitShowcase.app

# Build, install, and launch the 1-UIView iOS Showcase on the booted iOS Simulator
./Scripts/build-ios-sim.sh

# Run all 46 GPU, pixel-parity, 40-year era, 3D reflow, window-shatter, streaming-anchor, physics, swipe, controls, IME, and accessibility tests
swift test

# Headless 2x Retina inspection & invariant assertions (also exposed over MCP via Scripts/zerokit-mcp.py)
./ZeroKitShowcase.app/Contents/MacOS/ZeroKitShowcase --agent-inspect \
  --tab lists --submode stream --assert-invariants \
  --actions '[{"op":"step","frames":180,"dt":0.008333},{"op":"scroll","dy":-200},{"op":"click","id":"stream_trigger_above_expand"}]'

# Run headless 2560x1600 GPU & resize benchmarks
swift run -c release ZeroKitShowcase --benchmark
swift run -c release ZeroKitShowcase --benchmark-markdown

# Verify live NSAccessibility tree & 1-NSView canvas invariant
swift run -c release ZeroKitShowcase --verify-ax

# Run the standalone 3-way native Markdown benchmark suite
./Benchmarks/run.sh
```

---

## Build Log, Metal Gotchas & Agent Skill

- **Forensic Build Log ([`Docs/BUILD_LOG.md`](Docs/BUILD_LOG.md)):** 7 real bugs that broke during the 3-day build (`NaN` mip poisoning, a 193 MB AGX caret heap leak, live-resize drawable starvation, SDK 14 fallback, SDF shader fast path, iOS atlas recycling, streaming scroll-anchor drift) and the exact fixes, guards, and XCTests that locked them down.
- **Metal Gotchas Playbook ([`Docs/METAL_UI_GOTCHAS.md`](Docs/METAL_UI_GOTCHAS.md)):** Deep-dive reference covering 15 macOS/Apple Silicon Metal UI invariants.
- **Coding-Agent Skill ([`skills/zerokit/`](skills/zerokit/)):** Copy into `~/.claude/skills/`, `~/.gemini/config/skills/`, or `.agents/skills/`. Kept intentionally lean (~100 lines, 14 core invariants) pointing agents straight to ZeroKit's canonical source files and `--agent-inspect` verification loop.

---

## License, Media & Trademark Notice

- **Source Code & Skill — MIT License:** All source code in `Sources/`, `Examples/`, `Benchmarks/`, `Tests/`, `Scripts/`, `Docs/`, and `skills/`, as well as the 12 original editorial gallery photos in `Sources/ZeroKitShowcase/Resources/Photos/01_*.jpg`–`12_*.jpg`, are licensed under the **MIT License** (see [`LICENSE`](LICENSE)).
- **Time Machine Showcase Tribute Assets (Excluded from MIT):** The `Time Machine` tab in `ZeroKitShowcase` is a non-commercial educational tribute to 40 years of Apple UI history. Historical macOS desktop icons in `Sources/ZeroKitShowcase/Resources/EraIcons/`, era wallpaper tributes, and Apple marks/trademarks remain the property of Apple Inc. and are **not** covered by the MIT grant. The reusable engine modules (`ZeroKitCore`, `ZeroKitMac`, `ZeroKitIOS`) contain **zero** Apple assets.
