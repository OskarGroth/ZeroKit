# ZeroKitUI — Copy-and-Own Metal Components & Blocks

`ZeroKitUI` is an optional, zero-AppKit / zero-UIKit / zero-SwiftUI UI library built purely on top of `ZeroKitCore`. It works identically on **macOS 14+** and **iOS 17+**.

In Base UI + shadcn/ui terms:
- **`ZeroKitCore/Behaviors`** = headless primitives & state machines *(Base UI)*
- **`ZeroKitUI/Components`** = reusable UI controls & window chrome *(shadcn `components/ui`)*
- **`ZeroKitUI/Blocks`** = full-feature screen modules *(shadcn `blocks`)*

Use it either way:

1. **Copy-and-own (`shadcn/ui` style)** — run `swift run zerokit add <slug> <DestDir>` (e.g. `swift run zerokit add button window-toolbar sidebar diff-viewer <DestDir>`) to copy any standalone `.swift` file directly into your app and customize every pixel, transition, and shader.
2. **Import as a SwiftPM library** — add `"ZeroKitUI"` to your target's dependencies and `import ZeroKitUI`.

## 14 Pure-`ZeroKitCore` Copy-and-Own Components

### Controls (`Components/Controls/`)

| # | Component | Slug(s) | Path | What It Gives You |
|---|---|---|---|---|
| 1 | **Button** | `button` | `Components/Controls/ButtonAtom.swift` | 5-variant Metal button (`.primary`, `.secondary`, `.destructive`, `.ghost`, `.glass`) with Dynamic Type & HIG ink contrast. |
| 2 | **Toggle & Checkbox** | `toggle`, `switch`, `checkbox` | `Components/Controls/ToggleAtom.swift` | Liquid Glass capsule switch & tri-state (`.off`/`.on`/`.mixed`) checkbox backed by `ToggleBehavior`. |
| 3 | **Slider** | `slider` | `Components/Controls/SliderAtom.swift` | Continuous/stepped Metal slider with unified knob/pointer geometry and VoiceOver range export (`SliderBehavior`). |
| 4 | **Choice Group** | `segmented`, `tabs`, `choice-group` | `Components/Controls/ChoiceGroupAtom.swift` | Spring-gliding segmented control & tab strip with roving `focusGroupID` and typeahead (`ChoiceGroupBehavior`). |
| 5 | **Text Input** | `textfield`, `textarea`, `text-input` | `Components/Controls/TextInputAtom.swift` | Single-line input and wrapped multiline textarea with multi-rect selection, multi-clause CJK IME, and error state. |
| 6 | **Disclosure** | `disclosure` | `Components/Controls/DisclosureAtom.swift` | 120 Hz spring-animated collapsible disclosure card with scoped clip/opacity and AX expanded state. |
| 7 | **Dialog, Popover & Toast** | `dialog`, `popover`, `tooltip`, `toast` | `Components/Controls/DialogPopoverAtom.swift` | Modal dialog scrim, auto-flipping/shrinking Liquid Glass popover, tooltip, and toast banner (`OverlayManager`). |
| 8 | **Combobox** | `combobox`, `select` | `Components/Controls/ComboboxAtom.swift` | Searchable Liquid Glass combobox with fuzzy search, scrollable results, and IME (`ComboboxBehavior`). |
| 9 | **Programmable Material** | `material`, `materials`, `vibrancy` | `Components/Controls/MaterialAtom.swift` | Programmable optical `SurfaceMaterial` recipes (`NSVisualEffectView`, Control Center dual-rim nested tiles, Liquid Glass) with 120 Hz morphing. |

*(Shared composable helpers in `Components/Controls/`: `ZeroKitComponents.swift`, stateless immediate-mode `MacOSControls.draw*` + `MacOSControls.SpringStateStore` with popover-safe `LiftLayer` lenses in `MacOSControls.swift`, and `UIPrimitives.swift`.)*

### Window & Navigation Chrome (`Components/Chrome/`)

| # | Component | Slug(s) | Path | What It Gives You |
|---|---|---|---|---|
| 10 | **Window Toolbar** | `window-toolbar`, `toolbar` | `Components/Chrome/WindowToolbar.swift` | 3-zone unified macOS 26/27 Liquid Glass window toolbar (auto traffic-light clearance, circular/grouped glass buttons, 120 Hz gliding tab bar or title, inactive-window flattening, `isWindowDragRegion`, and scroll-edge pocket). |
| 11 | **Liquid Glass Tab Bar** | `tab-bar`, `glass-tab-bar` | `Components/Chrome/LiquidGlassTabBar.swift` | Standalone 1:1 macOS 27 floating Liquid Glass tab bar with 120 Hz spring-gliding borderless selection pill, keyboard focus halo, and inactive-window flattening. |
| 12 | **Floating Sidebar** | `sidebar`, `floating-sidebar` | `Components/Chrome/FloatingSidebar.swift` | Authentic macOS 27 `sidebarGlass` floating panel, 120 Hz collapsible spring width, gliding active pill (`ZeroKitMorphGroup`), and content clearance rect. |
| 13 | **Command Palette** | `command-palette` | `Components/Chrome/CommandPalette.swift` | `ZeroKitOverlayManager`-backed `⌘K` command palette + viewport-clamped auto-flipping Liquid Glass popover with fuzzy search and focus restoration. |
| 14 | **Split View** | `split-view`, `split-inspector` | `Components/Chrome/SplitView.swift` | Resizable multi-pane workspace (`ZeroKitSplitLayout`) with collapsible inspector rail, live divider drag, double-click reset, and coalesced undo/redo. |

## 16 Pure-`ZeroKitCore` Copy-and-Own Blocks (`Blocks/`)

Full-feature screen modules you can copy into an app (`swift run zerokit add <slug> <DestDir>`) or scaffold directly (`swift run zerokit init MyApp ./MyApp --block <slug>`):

| # | Block | Slug | Path | What It Gives You |
|---|---|---|---|---|
| 1 | **Masonry + Hero Lightbox** | `masonry` | `Blocks/MasonryHeroLightboxBlueprint.swift` | Zero-allocation `MasonryLayout` O(log N + K) waterfall grid + 120 Hz shared-element card-to-lightbox morph + `ZeroKitOverlayManager` modal dismiss. |
| 2 | **Native Inspector Form** | `inspector` | `Blocks/NativeInspectorFormBlueprint.swift` | `FlexLayout` grouped macOS/iOS inspector card with toggles, segmented control, and Mode 11 analytical GPU `addArc` + `addSparkline` gauges. |
| 3 | **100k Streaming List** | `streaming-list` | `Blocks/StreamingList100kBlueprint.swift` | `VirtualListLayout` O(log N) 100,000-row virtualized list with Apple rubber-band scroll physics and top scroll-edge glass pocket. |
| 4 | **Marquee Selectable Grid** | `marquee-grid` | `Blocks/MarqueeSelectableGridBlueprint.swift` | Multi-select photo/file grid with rubber-band drag marquee (`ZeroKitSelectionModel`), `⌘A` / `Shift`-click range selection, and keyboard focus. |
| 5 | **Infinite Canvas Node Graph** | `node-graph` | `Blocks/InfiniteCanvasNodeGraphBlueprint.swift` | Zoomable/pannable node editor (`ZeroKitCanvasCamera`) with Mode 11 analytical GPU Cubic Bezier wires, port wiring, and drag selection. |
| 6 | **Infinite Canvas Whiteboard** | `whiteboard` | `Blocks/InfiniteCanvasWhiteboardBlueprint.swift` | tldraw-style infinite canvas with Select/Hand/Rect/Ellipse/Sticky/Arrow/Ink tools, magnetic smart alignment guides (`ZeroKitSnapEngine`), inline text editing, minimap, and JSON export. |
| 7 | **Large Text Editor** | `editor` | `Blocks/LargeTextEditorBlueprint.swift` | 100k-line piece-table text editor (`ZeroKitTextBuffer`) with grapheme-cluster editing, CJK IME support, `⌘F` find bar, right-click menu, and virtualized viewport rendering. |
| 8 | **Virtual Data Table** | `data-table` | `Blocks/DataTableVirtualBlueprint.swift` | 100,000-row sortable, filterable, multi-selectable virtualized table with sticky Liquid Glass header, column resizing, and keyboard navigation. |
| 9 | **Settings Window & Themes** | `settings` | `Blocks/SettingsWindowBlueprint.swift` | macOS 27 System Settings layout with live 12-preset `ZeroKitTheme` switcher, Liquid Glass tint slider synced to macOS settings, and unified capsule controls. |
| 10 | **Kanban Board** | `kanban` | `Blocks/KanbanBoardBlueprint.swift` | Multi-column drag-and-drop Kanban workspace with 120 Hz spring choreography, floating Liquid Glass dragged card, undo/redo (`UndoStack`), and horizontal scroll zone. |
| 11 | **Form Controls Gallery** | `form-controls` | `Blocks/FormControlsBlueprint.swift` | Unified macOS 27 capsule toggles, sliders with Liquid Glass `LiftLayer` lenses, push buttons, segmented controls, pop-up menus, and grouped form cards. |
| 12 | **Components & Typography Gallery** | `components` | `Blocks/ComponentsGalleryBlueprint.swift` | Full `Components` gallery (`Button`, `Switch`, `Slider`, `Segmented`, `PopUp`, `TextField`, `Disclosure`) + SF Pro/Mono/New York/Rounded, `tnum`, `AttributedText` links, and multi-tone SF Symbols. |
| 13 | **Programmable Material Studio** | `material-studio` | `Blocks/MaterialStudioBlueprint.swift` | Unboxed `NSVisualEffectView`, Control Center nested dual-rim modules, and refractive Liquid Glass driven by `SurfaceMaterial` (Mode 12 GPU + `CABackdropLayer`). |
| 14 | **100k Real-Time Trading Chart** | `trading-chart` | `Blocks/TradingChartBlueprint.swift` | 100,000 OHLCV candles with 2-level exact min/max mip decimation (`SeriesDecimator`), GPU-instanced candles/volume, Mode 11 EMA/Area overlays, pinch-zoom/pan, magnetic crosshair, and Liquid Glass OHLCV tooltip. |
| 15 | **Living Diff Viewer** | `diff-viewer` | `Blocks/DiffViewerBlueprint.swift` | Split/Unified code diff viewer with Mode 5 GPU analytical cubic Bezier ribbons, multi-language zero-regex syntax highlighting (`DiffSyntaxHighlighter`), draggable Liquid Glass zipper handle, and per-hunk Accept/Reject undo stack. |
| 16 | **Pure-Metal VT100 Terminal** | `terminal` | `Blocks/TerminalBlueprint.swift` | VT100 / xterm-256color / 24-bit TrueColor terminal emulator (`ZeroKitTerminalEmulator`) with bounded ring scrollback, coalesced GPU cell runs, `OSC 133` command blocks, and interactive command simulator. |

## Large Reference Engines

| Engine | Path | What It Gives You |
|---|---|---|
| **120 Hz Streaming Transcript** | `StreamingTranscript/StreamingTranscriptRecipe.swift` | Zero-drift (`0.0 pt`) scroll-anchored streaming Markdown + tool-call + interactive diff transcript (`StreamingTranscriptLab`) + `MarkdownStreamingSplitter`. |
| **100 MB Zero-Copy Markdown** | `Markdown100MB/Markdown100MBRecipe.swift` | Read-only `mmap` + `O(N/256)` prefix-sum chunk virtualizer for huge Markdown corpora with zero blank frames (`MobileMarkdown100MBLab`). |
| **36.5k-Event Calendar** | `Calendar36k/Calendar36kRecipe.swift` | Continuous pan & `1D ↔ 14D` zoom 365-day / 12-calendar GPU schedule canvas with overlap lane layout and drag-to-reschedule (`Calendar36kLab`). |
