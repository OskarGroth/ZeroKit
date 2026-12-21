# ZeroKitRecipes — Copy-and-Own Metal UI Recipes

`ZeroKitRecipes` is an optional, zero-AppKit / zero-UIKit / zero-SwiftUI recipe book built purely on top of `ZeroKitCore`. It works identically on **macOS 14+** and **iOS 17+**.

Use it either way:

1. **Import as a SwiftPM library** — add `"ZeroKitRecipes"` to your target's dependencies and `import ZeroKitRecipes`.
2. **Copy-and-own a single file (shadcn/ui style)** — copy any single `.swift` recipe below directly into your own app and tailor every line to your product.

## Included Recipes

| Recipe | Path | What It Gives You |
|---|---|---|
| **macOS 27 Liquid Glass Controls** | `Controls/MacOSControls.swift` | Pixel-calibrated push buttons, toggle switches & sliders with `LiftLayer` Liquid Glass lenses, checkboxes, radios, segmented controls, pop-up buttons, steppers, progress bars, and spinners. |
| **Semantic UI Primitives** | `Controls/UIPrimitives.swift` | One-call `button`, `textEditor` (selection, CJK IME, search highlights, blinking caret, overlay scrollbar), `badge`, and draggable `scrollbar` — each emitting GPU geometry + `HitRegion` + AX metadata in one call. |
| **120 Hz Streaming Transcript** | `StreamingTranscript/StreamingTranscriptRecipe.swift` | Zero-drift (`0.0 pt`) scroll-anchored streaming Markdown + tool-call + interactive diff transcript (`StreamingTranscriptLab`). |
| **100 MB Zero-Copy Markdown** | `Markdown100MB/Markdown100MBRecipe.swift` | Read-only `mmap` + `O(N/256)` prefix-sum chunk virtualizer for huge Markdown corpora with zero blank frames (`MobileMarkdown100MBLab`). |
| **36.5k-Event Calendar** | `Calendar36k/Calendar36kRecipe.swift` | Continuous pan & `1D ↔ 14D` zoom 365-day / 12-calendar GPU schedule canvas with overlap lane layout and drag-to-reschedule (`Calendar36kLab`). |
