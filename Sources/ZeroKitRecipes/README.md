# ZeroKitRecipes — Copy-and-Own Metal UI Recipes & Blueprints

`ZeroKitRecipes` is an optional, zero-AppKit / zero-UIKit / zero-SwiftUI recipe book built purely on top of `ZeroKitCore`. It works identically on **macOS 14+** and **iOS 17+**.

Use it either way:

1. **Import as a SwiftPM library** — add `"ZeroKitRecipes"` to your target's dependencies and `import ZeroKitRecipes`.
2. **Copy-and-own a single file (shadcn/ui style)** — copy any single `.swift` recipe or blueprint below directly into your own app and let your coding agent tailor every pixel, transition, and shader to your product.

## Copy-and-Own App Blueprints (~115–145 LOC each)

| Blueprint | Path | What It Gives You |
|---|---|---|
| **Floating Liquid Glass Sidebar + Shell** | `Blueprints/FloatingSidebarShellBlueprint.swift` | macOS 27 `sidebarGlass` floating panel, 120 Hz collapsible spring width, gliding active pill (`ZeroKitMorphGroup`), and content clearance rect. |
| **Liquid Glass Tab Bar** | `Blueprints/LiquidGlassTabBarBlueprint.swift` | Authentic macOS 27.2 floating top tab track, 120 Hz spring-sliding selected capsule, `GlyphVibrancy` labels, and keyboard-only focus rings. |
| **Masonry + Hero Lightbox Morph** | `Blueprints/MasonryHeroLightboxBlueprint.swift` | Zero-allocation `MasonryLayout` O(log N + K) waterfall grid + 120 Hz shared-element card-to-lightbox morph + `ZeroKitOverlayManager` modal dismiss. |
| **Command Palette + Anchored Popover** | `Blueprints/CommandPalettePopoverBlueprint.swift` | `ZeroKitOverlayManager`-backed `⌘K` command palette + viewport-clamped auto-flipping Liquid Glass popover with keyboard navigation. |
| **Native Inspector Form + GPU Gauges** | `Blueprints/NativeInspectorFormBlueprint.swift` | `FlexLayout` grouped macOS/iOS inspector card with toggles, segmented control, and Mode 11 analytical GPU `addArc` + `addSparkline` gauges. |
| **100k Streaming List** | `Blueprints/StreamingList100kBlueprint.swift` | `VirtualListLayout` O(log N) 100,000-row virtualized list with Apple rubber-band scroll physics and top scroll-edge glass pocket. |

## Full Reference Recipes

| Recipe | Path | What It Gives You |
|---|---|---|
| **macOS 27 Liquid Glass Controls** | `Controls/MacOSControls.swift` | Pixel-calibrated push buttons, toggle switches & sliders with `LiftLayer` Liquid Glass lenses, checkboxes, radios, segmented controls, pop-up buttons, steppers, progress bars, and spinners. |
| **Semantic UI Primitives** | `Controls/UIPrimitives.swift` | One-call `button`, `textEditor` (selection, CJK IME, search highlights, blinking caret, overlay scrollbar), `badge`, and draggable `scrollbar` — each emitting GPU geometry + `HitRegion` + AX metadata in one call. |
| **120 Hz Streaming Transcript** | `StreamingTranscript/StreamingTranscriptRecipe.swift` | Zero-drift (`0.0 pt`) scroll-anchored streaming Markdown + tool-call + interactive diff transcript (`StreamingTranscriptLab`). |
| **100 MB Zero-Copy Markdown** | `Markdown100MB/Markdown100MBRecipe.swift` | Read-only `mmap` + `O(N/256)` prefix-sum chunk virtualizer for huge Markdown corpora with zero blank frames (`MobileMarkdown100MBLab`). |
| **36.5k-Event Calendar** | `Calendar36k/Calendar36kRecipe.swift` | Continuous pan & `1D ↔ 14D` zoom 365-day / 12-calendar GPU schedule canvas with overlap lane layout and drag-to-reschedule (`Calendar36kLab`). |
