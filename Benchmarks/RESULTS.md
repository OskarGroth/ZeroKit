# ZeroKit Synthetic Markdown Benchmark Results (10 MB & 100 MB)

Deterministic, zero-personal-files benchmark comparing **ZeroKit (1 NSView Metal)**, **LegendList (`LegendMarkdown.app` — React Native macOS + Fabric + `@legendapp/list`)**, **AppKit (`NSTableView` + `NSTextField`)**, and **SwiftUI (`ScrollView` + `LazyVStack`)** opening the exact same seeded synthetic `.md` files from disk.

- **Phases:** Cold Open → First Frame · 3s Continuous Scrub + Violent `0% ↔ 100%` Teleports · 3s Continuous Live Window Drag-Resize (`820pt ↔ 1440pt`) · Full-Buffer Parallel `pageCache` Search · 2s Idle Settled Physical Footprint (`task_vm_info.phys_footprint`).
- **Machine:** Apple M5 Max (64 GB), macOS 27.0.1 (60 Hz external display vsync cap)
- **Fairness notes:** All three compiled harnesses (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) index synchronously inside `applicationDidFinishLaunching` and use multi-core `DispatchQueue.concurrentPerform` UTF-8 search. `LegendMarkdown.app` is an unmodified Release `arm64` build from `LegendApp/legend-apps` (`apps/markdown`) built locally without Hardened Runtime / library validation so it can be driven externally via `DYLD_INSERT_LIBRARIES` with the same `CADisplayLink` scrub/teleport & `NSWindow.setFrame` curves (injection is strictly for automated driving and does not alter LegendList's JS/Fabric rendering pipeline; `LegendMarkdown` does not expose a programmatic search API (`—`)). SwiftUI `LazyVStack` does not expose a reliable per-frame mounted-row introspection API, so its Blank Frames column is reported as `—` (unmeasured). ZeroKit's ~16.6 ms scrub work reflects synchronous `CAMetalLayer.nextDrawable()` vsync pacing on the 60 Hz display rather than GPU execution time (~2–3 ms). `LegendList` blank frames during violent `0% ↔ 100%` teleports occur because React Native Fabric mounts recycled containers asynchronously across JS → ShadowTree → UI, whereas ZeroKit renders visible blocks synchronously in the same Metal command buffer.

## 10 MB Synthetic Markdown

| Framework | Cold Open → Frame | Scrub FPS (work p50 / p95 ms) | Scrub Drops | Blank Frames | Resize FPS (work p50 / p95 ms) | Resize Drops | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | 181.9 ms | 59.9 (16.62 / 16.79) | 0 | 0 / 180 | 60.0 (2.42 / 3.01) | 0 | 0.6 ms (5,563) | 76.5 MiB | 292.5 MiB | 1 | 4.5 MiB |
| LegendList (`LegendMarkdown.app`) | 358.5 ms | 59.7 (0.91 / 1.86) | 2 | 136 / 180 | 60.0 (3.41 / 5.20) | 0 | — | 179.1 MiB | 380.8 MiB | 301 | 30.3 MiB (.app) |
| AppKit (`NSTableView`) | 95.9 ms | 59.5 (4.66 / 6.60) | 2 | 0 / 179 | 60.0 (3.64 / 3.98) | 0 | 0.9 ms (5,563) | 54.1 MiB | 263.0 MiB | 148 | 0.3 MiB |
| SwiftUI (`LazyVStack`) | 83.6 ms | 43.6 (12.91 / 23.33) | 19 | — | 2.7 (91.03 / 1418.11) | 8 | 0.9 ms (5,563) | 907.7 MiB | 907.7 MiB | 32 | 0.3 MiB |

## 100 MB Synthetic Markdown

| Framework | Cold Open → Frame | Scrub FPS (work p50 / p95 ms) | Scrub Drops | Blank Frames | Resize FPS (work p50 / p95 ms) | Resize Drops | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | 122.7 ms | 59.7 (16.62 / 16.80) | 1 | 0 / 180 | 60.0 (2.62 / 3.34) | 0 | 3.0 ms (56,555) | 90.0 MiB | 305.3 MiB | 1 | 4.5 MiB |
| LegendList (`LegendMarkdown.app`) | 643.6 ms | 60.0 (0.93 / 1.78) | 1 | 134 / 180 | 60.0 (3.48 / 5.52) | 0 | — | 562.5 MiB | 796.1 MiB | 302 | 30.3 MiB (.app) |
| AppKit (`NSTableView`) | 122.1 ms | 59.6 (4.59 / 7.04) | 1 | 0 / 179 | 60.0 (3.81 / 4.17) | 0 | 6.3 ms (56,555) | 83.0 MiB | 287.8 MiB | 174 | 0.3 MiB |
| SwiftUI (`LazyVStack`) | 128.8 ms | 12.1 (114.14 / 159.01) | 26 | — | 0.6 (2904.27 / 2904.27) | 2 | 6.1 ms (56,555) | 1658.5 MiB | 1658.5 MiB | 33 | 0.3 MiB |

