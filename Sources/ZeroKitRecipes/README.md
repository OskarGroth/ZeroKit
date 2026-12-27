# ZeroKitRecipes — Copy-and-Own Metal UI Recipes & Blueprints

`ZeroKitRecipes` is an optional, zero-AppKit / zero-UIKit / zero-SwiftUI recipe book built purely on top of `ZeroKitCore`. It works identically on **macOS 14+** and **iOS 17+**.

Use it either way:

1. **Import as a SwiftPM library** — add `"ZeroKitRecipes"` to your target's dependencies and `import ZeroKitRecipes`.
2. **Copy-and-own a single file (`shadcn/ui` style)** — run `swift run zerokit add <slug> <DestDir>` (or copy any file below) directly into your own app and let your coding agent tailor every pixel, transition, and shader to your product.

## 20 Pure-`ZeroKitCore` Copy-and-Own Blueprints

| # | Blueprint | Path | What It Gives You |
|---|---|---|---|
| 1 | **Floating Liquid Glass Sidebar + Shell** | `Blueprints/FloatingSidebarShellBlueprint.swift` | macOS 27 `sidebarGlass` floating panel, 120 Hz collapsible spring width, gliding active pill (`ZeroKitMorphGroup`), and content clearance rect. |
| 2 | **Liquid Glass Tab Bar** | `Blueprints/LiquidGlassTabBarBlueprint.swift` | Authentic macOS 27.2 floating top tab track, 120 Hz spring-sliding selected capsule, `GlyphVibrancy` labels, and keyboard-only focus rings. |
| 3 | **Masonry + Hero Lightbox Morph** | `Blueprints/MasonryHeroLightboxBlueprint.swift` | Zero-allocation `MasonryLayout` O(log N + K) waterfall grid + 120 Hz shared-element card-to-lightbox morph + `ZeroKitOverlayManager` modal dismiss. |
| 4 | **Command Palette + Anchored Popover** | `Blueprints/CommandPalettePopoverBlueprint.swift` | `ZeroKitOverlayManager`-backed `⌘K` command palette + viewport-clamped auto-flipping Liquid Glass popover with keyboard navigation. |
| 5 | **Native Inspector Form + GPU Gauges** | `Blueprints/NativeInspectorFormBlueprint.swift` | `FlexLayout` grouped macOS/iOS inspector card with toggles, segmented control, and Mode 11 analytical GPU `addArc` + `addSparkline` gauges. |
| 6 | **100k Streaming List** | `Blueprints/StreamingList100kBlueprint.swift` | `VirtualListLayout` O(log N) 100,000-row virtualized list with Apple rubber-band scroll physics and top scroll-edge glass pocket. |
| 7 | **Marquee Selectable Grid** | `Blueprints/MarqueeSelectableGridBlueprint.swift` | Multi-select photo/file grid with rubber-band drag marquee (`ZeroKitSelectionModel`), `⌘A` / `Shift`-click range selection, and keyboard focus. |
| 8 | **Split Inspector** | `Blueprints/SplitInspectorBlueprint.swift` | Resizable multi-pane workspace (`ZeroKitSplitLayout`) with collapsible inspector rail, live divider drag, and double-click snap reset. |
| 9 | **Infinite Canvas Node Graph** | `Blueprints/InfiniteCanvasNodeGraphBlueprint.swift` | Zoomable/pannable node editor (`ZeroKitCanvasCamera`) with Mode 11 analytical GPU Cubic Bezier wires, port wiring, and drag selection. |
| 10 | **Infinite Canvas Whiteboard** | `Blueprints/InfiniteCanvasWhiteboardBlueprint.swift` | tldraw-style infinite canvas with Select/Hand/Rect/Ellipse/Sticky/Arrow/Ink tools, magnetic smart alignment guides (`ZeroKitSnapEngine`), inline text editing, minimap, and JSON export. |
| 11 | **Large Text Editor** | `Blueprints/LargeTextEditorBlueprint.swift` | 100k-line piece-table text editor (`ZeroKitTextBuffer`) with grapheme-cluster editing, CJK IME support, `⌘F` find bar, right-click menu, and virtualized viewport rendering. |
| 12 | **Virtual Data Table** | `Blueprints/DataTableVirtualBlueprint.swift` | 100,000-row sortable, filterable, multi-selectable virtualized table with sticky Liquid Glass header, column resizing, and keyboard navigation. |
| 13 | **Settings Window & Themes** | `Blueprints/SettingsWindowBlueprint.swift` | macOS 27 System Settings layout with live 12-preset `ZeroKitTheme` switcher, Liquid Glass tint slider synced to macOS settings, and unified capsule controls. |
| 14 | **Kanban Board** | `Blueprints/KanbanBoardBlueprint.swift` | Multi-column drag-and-drop Kanban workspace with 120 Hz spring choreography, floating Liquid Glass dragged card, undo/redo (`UndoStack`), and horizontal scroll zone. |
| 15 | **Form Controls Gallery** | `Blueprints/FormControlsBlueprint.swift` | Unified macOS 27 capsule toggles, sliders with Liquid Glass `LiftLayer` lenses, push buttons, segmented controls, pop-up menus, and grouped form cards. |
| 16 | **Components & Typography Gallery** | `Blueprints/ComponentsGalleryBlueprint.swift` | Full `Components` showcase (`Button`, `Switch`, `Slider`, `Segmented`, `PopUp`, `TextField`, `Disclosure`) + SF Pro/Mono/New York/Rounded, `tnum`, `AttributedText` links, and multi-tone SF Symbols. |
| 17 | **Programmable Material Studio** | `Blueprints/MaterialStudioBlueprint.swift` | Unboxed `NSVisualEffectView`, Control Center nested dual-rim modules, and refractive Liquid Glass driven by `SurfaceMaterial` (Mode 12 GPU + `CABackdropLayer`). |
| 18 | **100k Real-Time Trading Chart** | `Blueprints/TradingChartBlueprint.swift` | 100,000 OHLCV candles with 2-level exact min/max mip decimation (`SeriesDecimator`), GPU-instanced candles/volume, Mode 11 EMA/Area overlays, pinch-zoom/pan, magnetic crosshair, and Liquid Glass OHLCV tooltip. |
| 19 | **Living Diff Viewer** | `Blueprints/DiffViewerBlueprint.swift` | Split/Unified code diff viewer with Mode 5 GPU analytical cubic Bezier ribbons, multi-language zero-regex syntax highlighting (`DiffSyntaxHighlighter`), draggable Liquid Glass zipper handle, and per-hunk Accept/Reject undo stack. |
| 20 | **Pure-Metal VT100 Terminal** | `Blueprints/TerminalBlueprint.swift` | VT100 / xterm-256color / 24-bit TrueColor terminal emulator (`ZeroKitTerminalEmulator`) with bounded ring scrollback, coalesced GPU cell runs, `OSC 133` command blocks, and interactive command simulator. |

## Full Reference Recipes & DevTools

| Recipe | Path | What It Gives You |
|---|---|---|
| **macOS 27 Liquid Glass Controls** | `Controls/MacOSControls.swift` | Pixel-calibrated push buttons, toggle switches & sliders with `LiftLayer` Liquid Glass lenses, checkboxes, radios, segmented controls, pop-up buttons, steppers, progress bars, and spinners. |
| **Semantic UI Primitives** | `Controls/UIPrimitives.swift` | One-call `button`, `textEditor` (selection, CJK IME, search highlights, blinking caret, overlay scrollbar), `badge`, and draggable `scrollbar` — each emitting GPU geometry + `HitRegion` + AX metadata in one call. |
| **Metal DevTools Inspector HUD** | `Inspector/ZeroKitInspectorOverlay.swift` | Drop-in `⌥⌘I` floating Liquid Glass HUD visualizing hit boxes, ghost-click occlusion alerts, live `NSAccessibility` diagnostics, and theme cycling. |
| **120 Hz Streaming Transcript** | `StreamingTranscript/StreamingTranscriptRecipe.swift` | Zero-drift (`0.0 pt`) scroll-anchored streaming Markdown + tool-call + interactive diff transcript (`StreamingTranscriptLab`). |
| **100 MB Zero-Copy Markdown** | `Markdown100MB/Markdown100MBRecipe.swift` | Read-only `mmap` + `O(N/256)` prefix-sum chunk virtualizer for huge Markdown corpora with zero blank frames (`MobileMarkdown100MBLab`). |
| **36.5k-Event Calendar** | `Calendar36k/Calendar36kRecipe.swift` | Continuous pan & `1D ↔ 14D` zoom 365-day / 12-calendar GPU schedule canvas with overlap lane layout and drag-to-reschedule (`Calendar36kLab`). |
