# ZeroKit Synthetic Markdown Benchmark Results (10 MB & 100 MB)

Reproducible, **balanced Latin-square 3-trial median** end-to-end benchmark comparing **ZeroKit (1 `NSView` Metal)**, **AppKit (Tuned `NSTableView`: manual `layout()`, `usesAutomaticRowHeights = false`, non-animated pixel-aligned height reconciliation, cached `NSAttributedString`)**, and **SwiftUI (`ScrollView` + `LazyVStack`)** opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB) from disk in isolated Release processes.

- **Environment:** Apple M5 Max (64 GB), macOS 27.0.1 · UI Looks like: 1920 x 1080 @ 60.00Hz · `Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)` · commit `89a784b-dirty` · Latin-square seed `20261225`
- **Estimated missed refresh intervals (`Drops`):** `sum(floor(dt/vsync - 0.5))` across every callback interval `>= 1.5 * vsync` (including terminal phase-crossing stalls) so multi-frame stalls are never undercounted as 1 drop.
- **Comparable CPU work (`CPU p50 / p95`):** Measured identically across all three frameworks via Darwin `clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)` (unadjusted main-thread wall time is also persisted in `results.json`).
- **Independent index/search & proxy notes:** ZeroKit uses `Markdown100MBLab` (`mappedIfSafe` + parallel UTF-8 search) while AppKit and SwiftUI use `BenchShared.BenchMarkdownDoc` (`mappedIfSafe` + parallel ASCII search). `Blank Frames` checks viewport coverage proxy in ZeroKit and `rows(in: visibleRect).length == 0` in AppKit (snapshotted at scrub-phase end). ZeroKit GPU avg/p95 covers the rolling 128-frame timing ring snapshotted per phase (scrub GPU shown in table; resize GPU and non-zero `MTLDrawable` presentation percentiles, when reported by the display path, are persisted in `results.json`).
- **Phases:** Cold Open → First Frame · 3s Continuous Scrub + `0% ↔ 99.5%` Teleports · 3s Continuous Live Window Drag-Resize (`820pt ↔ 1440pt`) · Full-Buffer Parallel `pageCache` Search · 2s Idle Settled Physical Footprint (`task_vm_info.phys_footprint`).

## 10 MB Synthetic Markdown (3-Trial Median)

| Framework | Cold Open → Frame | Scrub FPS (CPU p50 / p95 ms) | Scrub Est. Missed VSyncs | Blank Frames | Resize FPS (CPU p50 / p95 ms) | Resize Est. Missed VSyncs | Scrub GPU avg / p95 | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | 83.8 ms | 59.6 (1.16 / 2.70) | 0 | 0 / 179 | 59.7 (2.28 / 2.70) | 0 | 1.16 / 1.47 ms | 0.9 ms (5,563) | 77.8 MiB | 296.7 MiB | 1 | 10.6 MiB |
| AppKit (`NSTableView`, Tuned) | 72.5 ms | 59.9 (2.97 / 4.31) | 0 | 0 / 180 | 59.7 (1.89 / 2.40) | 0 | — | 0.6 ms (5,563) | 53.7 MiB | 261.0 MiB | 148 | 0.3 MiB |
| SwiftUI (`LazyVStack`) | 82.9 ms | 32.6 (7.70 / 99.53) | 84 | — | 59.0 (6.41 / 10.12) | 2 | — | 0.4 ms (5,563) | 148.9 MiB | 205.4 MiB | 27 | 0.3 MiB |

## 100 MB Synthetic Markdown (3-Trial Median)

| Framework | Cold Open → Frame | Scrub FPS (CPU p50 / p95 ms) | Scrub Est. Missed VSyncs | Blank Frames | Resize FPS (CPU p50 / p95 ms) | Resize Est. Missed VSyncs | Scrub GPU avg / p95 | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **ZeroKit (Metal)** | 90.7 ms | 59.5 (1.26 / 2.69) | 1 | 0 / 179 | 59.7 (2.21 / 2.65) | 0 | 1.00 / 1.42 ms | 4.3 ms (56,555) | 91.0 MiB | 309.6 MiB | 1 | 10.6 MiB |
| AppKit (`NSTableView`, Tuned) | 109.4 ms | 59.3 (3.07 / 4.13) | 0 | 0 / 178 | 59.7 (2.14 / 2.44) | 0 | — | 2.6 ms (56,555) | 72.9 MiB | 275.9 MiB | 161 | 0.3 MiB |
| SwiftUI (`LazyVStack`) | 115.6 ms | 12.2 (25.55 / 48.59) | 220 | — | 2.7 (135.45 / 2044.23) | 170 | — | 1.4 ms (56,555) | 2348.6 MiB | 2363.7 MiB | 32 | 0.3 MiB |
