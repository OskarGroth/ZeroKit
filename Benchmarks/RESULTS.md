# ZeroKit Synthetic Markdown Benchmark Results (10 MB & 100 MB)

Deterministic, zero-personal-files **3-way native benchmark** comparing **ZeroKit (1 NSView Metal)**, **AppKit (`NSTableView` + `NSTextField`)**, and **SwiftUI (`ScrollView` + `LazyVStack`)** opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB) from disk in isolated Release processes — zero dylib injection, zero third-party binaries.

- **Phases:** Cold Open → First Frame · 3s Continuous Scrub + Violent `0% ↔ 99.5%` Teleports · 3s Continuous Live Window Drag-Resize (`820pt ↔ 1440pt`) · Full-Buffer Parallel `pageCache` Search · 2s Idle Settled Physical Footprint (`task_vm_info.phys_footprint`).
- **Methodology & proxy notes:** All three compiled harnesses (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) index synchronously inside `applicationDidFinishLaunching` and use multi-core `DispatchQueue.concurrentPerform` UTF-8 search. `BenchSwiftUI` uses `ScrollView + LazyVStack` because `SwiftUI.List` over 497k blocks eagerly materializes row descriptors and exceeds 3 GB RAM before Frame 1 on macOS. Blank-frame counts are framework-specific coverage proxies (visible-block coverage in ZeroKit, mounted row geometry in AppKit, and unmeasured `—` in SwiftUI `LazyVStack`). Note that the synthetic fixture repeats realistic technical-document paragraph templates, which keeps glyph-atlas churn bounded across all three frameworks.

---

## 120 Hz ProMotion Results (Apple Silicon MacBook Pro)

Captured via the in-app **Lists → Benchmark** 3-way isolated Release runner (`ZeroKitShowcase.app`):

### 100 MB Synthetic Markdown (120 Hz)

| Framework | Cold Open → Frame | Scrub FPS | Blanks | Resize p95 | Drops | Search (`pageCache`) | Settled RAM |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | **221.4 ms** | **111.3** | **0 / 334** | **3.07 ms** | **20** | **4.2 ms** | 86.7 MiB |
| AppKit (`NSTableView`) | 225.8 ms | 88.5 | 0 / 266 | 6.94 ms | 130 | 18.5 ms | **77.9 MiB** |
| SwiftUI (`LazyVStack`) | Timed out (`>38 s UI hang`) | — | — | — | — | — | — |

### 10 MB Synthetic Markdown (120 Hz)

| Framework | Cold Open → Frame | Scrub FPS | Blanks | Resize p95 | Drops | Search (`pageCache`) | Settled RAM |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | 163.8 ms | **109.1** | **0 / 328** | 4.07 ms | **24** | **0.5 ms** | 76.0 MiB |
| AppKit (`NSTableView`) | 163.5 ms | 89.3 | 0 / 268 | 6.82 ms | 125 | 2.0 ms | **47.6 MiB** |
| SwiftUI (`LazyVStack`) | **140.9 ms** | 11.0 | — | 2.81 ms | 34 | 2.1 ms | 173.5 MiB |

---

## 60 Hz External Display Reference (`./Benchmarks/run.sh`, Apple M5 Max 64 GB, macOS 27.0.1)

ZeroKit's ~16.6 ms scrub work below reflects synchronous `CAMetalLayer.nextDrawable()` vsync pacing on the 60 Hz display rather than GPU execution time (~2–3 ms).

### 10 MB Synthetic Markdown (60 Hz)

| Framework | Cold Open → Frame | Scrub FPS (work p50 / p95 ms) | Scrub Drops | Blank Frames | Resize FPS (work p50 / p95 ms) | Resize Drops | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | 181.9 ms | 59.9 (16.62 / 16.79) | 0 | 0 / 180 | 60.0 (2.42 / 3.01) | 0 | 0.6 ms (5,563) | 76.5 MiB | 292.5 MiB | 1 | 4.5 MiB |
| AppKit (`NSTableView`) | 95.9 ms | 59.5 (4.66 / 6.60) | 2 | 0 / 179 | 60.0 (3.64 / 3.98) | 0 | 0.9 ms (5,563) | 54.1 MiB | 263.0 MiB | 148 | 0.3 MiB |
| SwiftUI (`LazyVStack`) | 83.6 ms | 43.6 (12.91 / 23.33) | 19 | — | 2.7 (91.03 / 1418.11) | 8 | 0.9 ms (5,563) | 907.7 MiB | 907.7 MiB | 32 | 0.3 MiB |

### 100 MB Synthetic Markdown (60 Hz)

| Framework | Cold Open → Frame | Scrub FPS (work p50 / p95 ms) | Scrub Drops | Blank Frames | Resize FPS (work p50 / p95 ms) | Resize Drops | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | 122.7 ms | 59.7 (16.62 / 16.80) | 1 | 0 / 180 | 60.0 (2.62 / 3.34) | 0 | 3.0 ms (56,555) | 90.0 MiB | 305.3 MiB | 1 | 4.5 MiB |
| AppKit (`NSTableView`) | 122.1 ms | 59.6 (4.59 / 7.04) | 1 | 0 / 179 | 60.0 (3.81 / 4.17) | 0 | 6.3 ms (56,555) | 83.0 MiB | 287.8 MiB | 174 | 0.3 MiB |
| SwiftUI (`LazyVStack`) | 128.8 ms | 12.1 (114.14 / 159.01) | 26 | — | 0.6 (2904.27 / 2904.27) | 2 | 6.1 ms (56,555) | 1658.5 MiB | 1658.5 MiB | 33 | 0.3 MiB |
