# ZeroKitUI — Copy-and-Own Metal Components & Blocks

`ZeroKitUI` is an optional, zero-AppKit / zero-UIKit / zero-SwiftUI UI library built purely on top of `ZeroKitCore`. It works identically on **macOS 14+** and **iOS 17+**.

In Base UI + shadcn/ui terms:
- **`ZeroKitCore/Behaviors`** = headless primitives & state machines *(Base UI)*, documented in [`Docs/BEHAVIORS.md`](../../Docs/BEHAVIORS.md)
- **`ZeroKitUI/Components`** = reusable UI controls & window chrome *(shadcn `components/ui`)*
- **`Sources/ZeroKitBlocks/`** = 18 copy-and-own full-feature screen modules *(shadcn `blocks`, internal target — copied via `zerokit add` / `zerokit init`, NOT exported by `import ZeroKitUI`)*

Interaction flows **Input → Behaviors → Skins (`ZeroKitUI`) → Blocks**: hosts deliver events, behaviors own values and rollback, skins only draw, and blocks compose them.

Use it either way:

1. **Import as a SwiftPM library** — add `"ZeroKitUI"` to your target's dependencies and `import ZeroKitUI` to use the 15 reusable components, `ControlStateStore`, `LayoutScope`, and `MacOSControls` directly.
2. **Copy-and-own (`shadcn/ui` style)** — run `swift run zerokit add <slug> <DestDir>` (e.g. `swift run zerokit add button window-toolbar sidebar diff-viewer <DestDir>`) to copy any standalone `.swift` file directly into your app and customize every pixel, transition, and shader. Companions declared in `BlueprintRegistry` (`ControlStateStore.swift`, `MacOSControls.swift`, `ButtonAtom.swift`) are copied automatically so every copied component compiles standalone against `ZeroKitCore` alone.

### Component Usage Rules

- **Reuse canonical primitives instead of hand-rolling controls:** Use `ButtonAtom`, `ToggleAtom`, `SliderAtom`, `ChoiceGroupAtom`, `TextInputAtom`, `DisclosureAtom`, `DialogPopoverAtom`, `ComboboxAtom`, `MaterialAtom`, `MacOSControls.draw*` (including `drawGlassToolbarButton` / `drawGlassToolbarGroup`), `WindowToolbar`, `LiquidGlassTabBar`, `FloatingSidebar.drawPanel`/`drawRow`, `CommandPalette`, `SplitView`, and `GlassEffectContainer`.
- **Behaviors own interaction, skins only draw:** Send pointer down/drag/up (with `cancelled:`) and `handleKeyDown` (Escape cancels a drag) to `SliderBehavior` / `ToggleBehavior`, using the track rect the skin returned. `SliderAtom.draw` and `MacOSControls.drawSlider` return the exact drawn track, not the larger registered hit region, so pressing the thumb never moves it; pass a custom thumb width as the same `knobWidthPt` to both. Act on the `InteractionResult`: persist or record undo on `.isCommitted`, restore app state on `.isCancelled`. A custom slider thumb should draw from `behavior.geometry(in:)`. Keep the same behavior instance until the drag ends, because it holds the rollback value.
- **`ControlStateStore` is a presentation cache:** Drawing never changes interaction state (values, presses, drags). A skin given a `state:` store may lazily create a spring and sync its target to the value being drawn; only `step(dt:)` advances springs, and nothing flows back into behaviors or app state.
- **Keep `ControlStateStore` stepped for `0 Hz` idle:** Drive spring animations by returning `controls.step(dt: dt)` from `step(dt:viewportPt:now:)`; once settled, `CADisplayLink` pauses automatically at `0 Hz`.
- **Keep Liquid Glass pure:** Call `ctx.addLiquidGlass(rect, radiusPt:)` with default `tint: nil, border: nil` (macOS 27 analytical specular + outer bevel; `increaseContrast` border is added automatically).
- **Use atomic `Ink` and `ctx.palette.isLight` on glass:** Draw text and SF Symbols on Liquid Glass via `ctx.glassInk(.primary)` / `ctx.glassInk(.secondary)` (`ctx.ink(_:on: .glass)`) and `ctx.drawText(..., ink:)` / `ctx.drawLabel(...)`. Never read `ctx.hostIsLightMode` inside components or blocks (`swift run zerokit lint` enforces this).
- **Blocks are copy-and-own only:** `Sources/ZeroKitBlocks/` is an internal target and is NOT exported by `import ZeroKitUI`. Scaffold via `swift run zerokit init MyApp ./MyApp --block <slug>` or copy via `swift run zerokit add <slug> <DestDir>`.

## 15 Pure-`ZeroKitCore` Copy-and-Own Components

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

*(Shared `ZeroKitUI` modules: `DesignSystem/` (`Theme`, 13 presets, `ColorPalette`, `Ink`, `TextStyle`, focus rings), `Behaviors/` (`ControlBehaviors`, `OverlayManager`, `SelectionModel`, `ResizeBehavior`, `DragSession`, `SnapEngine`, `CanvasCamera`, `SplitLayout`, `ShortcutRouter`, `UndoStack`, `TextBuffer`, `MorphGroup`, `HoverAnimator`), `Components/Media/MediaCard.swift` (`addCard`), `Components/Effects/ZeroKitUIEffects.swift` (`addBezierRibbon`, `addLiquidField`, `addAuroraBackdrop`), `Components/Controls/` (`ControlStateStore`, `MacOSControls`, `DataWidgets`, `SurfaceMaterialPresets`, `TextEditorHelper`, `BadgeHelper`), and precompiled `Shaders/ZeroKitUIShaders.swift`.)*

### Window & Navigation Chrome (`Components/Chrome/`)

| # | Component | Slug(s) | Path | What It Gives You |
|---|---|---|---|---|
| 10 | **Window Toolbar** | `window-toolbar`, `toolbar` | `Components/Chrome/WindowToolbar.swift` | 3-zone unified macOS 26/27 Liquid Glass window toolbar (auto traffic-light clearance, circular/grouped glass buttons, 120 Hz gliding tab bar or title, inactive-window flattening, `isWindowDragRegion`, and scroll-edge pocket). |
| 11 | **Liquid Glass Tab Bar** | `tab-bar`, `glass-tab-bar` | `Components/Chrome/LiquidGlassTabBar.swift` | Standalone 1:1 macOS 27 floating Liquid Glass tab bar with 120 Hz spring-gliding borderless selection pill, keyboard focus halo, and inactive-window flattening. |
| 12 | **Floating Sidebar** | `sidebar`, `floating-sidebar` | `Components/Chrome/FloatingSidebar.swift` | Authentic macOS 27 `sidebarGlass` floating panel, 120 Hz collapsible spring width, gliding active pill (`MorphGroup`), and content clearance rect. |
| 13 | **Command Palette** | `command-palette` | `Components/Chrome/CommandPalette.swift` | `OverlayManager`-backed `⌘K` command palette + viewport-clamped auto-flipping Liquid Glass popover with fuzzy search and focus restoration (list drawn by `ComboboxAtom`, copied along by `zerokit add`). |
| 14 | **Split View** | `split-view`, `split-inspector` | `Components/Chrome/SplitView.swift` | Resizable multi-pane workspace (`SplitLayout`) with collapsible inspector rail, live divider drag (`ResizeBehavior`: arrow keys, double-click reset, Escape cancel), and coalesced undo/redo. |
| 15 | **Glass Effect Container** | `glass-container`, `glass-morph` | `Components/Chrome/GlassEffectContainer.swift` | Apple macOS 26/27 Liquid Glass morph container uniting neighboring capsules or morphing a glass button into an expanded pill/popover via GPU smooth-min SDF blending (`addLiquidField`). |

## 18 Pure-`ZeroKitCore` Copy-and-Own Blocks (`Sources/ZeroKitBlocks/`)

Full-feature screen modules you can copy into an app (`swift run zerokit add <slug> <DestDir>`) or scaffold directly (`swift run zerokit init MyApp ./MyApp --block <slug>`):

| # | Block | Slug | Path | What It Gives You |
|---|---|---|---|---|
| 1 | **Masonry + Hero Lightbox** | `masonry` | `Sources/ZeroKitBlocks/MasonryHeroLightboxBlueprint.swift` | Zero-allocation `MasonryLayout` O(log N + K) waterfall grid + 120 Hz shared-element card-to-lightbox morph + `OverlayManager` modal dismiss. |
| 2 | **Native Inspector Form** | `inspector` | `Sources/ZeroKitBlocks/NativeInspectorFormBlueprint.swift` | `FlexLayout` grouped macOS/iOS inspector card with toggles, segmented control, and Mode 11 analytical GPU `addArc` + `addSparkline` gauges. |
| 3 | **100k Streaming List** | `streaming-list` | `Sources/ZeroKitBlocks/StreamingList100kBlueprint.swift` | `VirtualListLayout` O(log N) 100,000-row virtualized list with Apple rubber-band scroll physics and top scroll-edge glass pocket. |
| 4 | **Marquee Selectable Grid** | `marquee-grid` | `Sources/ZeroKitBlocks/MarqueeSelectableGridBlueprint.swift` | Multi-select photo/file grid with rubber-band drag marquee (`SelectionModel`), `⌘A` / `Shift`-click range selection, and keyboard focus. |
| 5 | **Infinite Canvas Node Graph** | `node-graph` | `Sources/ZeroKitBlocks/InfiniteCanvasNodeGraphBlueprint.swift` | Zoomable/pannable node editor (`CanvasCamera`) with Mode 11 analytical GPU Cubic Bezier wires, port wiring, and drag selection. |
| 6 | **Infinite Canvas Whiteboard** | `whiteboard` | `Sources/ZeroKitBlocks/InfiniteCanvasWhiteboardBlueprint.swift` | tldraw-style infinite canvas with Select/Hand/Rect/Ellipse/Sticky/Arrow/Ink tools, magnetic smart alignment guides (`SnapEngine`), inline text editing, minimap, and JSON export. |
| 7 | **Large Text Editor** | `editor` | `Sources/ZeroKitBlocks/LargeTextEditorBlueprint.swift` | 100k-line piece-table text editor (`TextBuffer`) with grapheme-cluster editing, CJK IME support, `⌘F` find bar, right-click menu, and virtualized viewport rendering. |
| 8 | **Virtual Data Table** | `data-table` | `Sources/ZeroKitBlocks/DataTableVirtualBlueprint.swift` | 100,000-row sortable, filterable, multi-selectable virtualized table with sticky Liquid Glass header, column resizing (`ResizeBehavior`: arrow keys, double-click reset, Escape cancel), and keyboard navigation. |
| 9 | **Settings Window & Themes** | `settings` | `Sources/ZeroKitBlocks/SettingsWindowBlueprint.swift` | macOS 27 System Settings layout with live 13-preset `Theme` switcher, Liquid Glass tint slider synced to macOS settings, and unified capsule controls. |
| 10 | **Kanban Board** | `kanban` | `Sources/ZeroKitBlocks/KanbanBoardBlueprint.swift` | Multi-column drag-and-drop Kanban workspace with 120 Hz spring choreography, floating Liquid Glass dragged card, undo/redo (`UndoStack`), and horizontal scroll zone. |
| 11 | **Form Controls Gallery** | `form-controls` | `Sources/ZeroKitBlocks/FormControlsBlueprint.swift` | Unified macOS 27 capsule toggles, sliders with Liquid Glass `LiftLayer` lenses, push buttons, segmented controls, pop-up menus, and grouped form cards. |
| 12 | **Components & Typography Gallery** | `components` | `Sources/ZeroKitBlocks/ComponentsGalleryBlueprint.swift` | Full canonical Atoms gallery (`ButtonAtom`, `ToggleAtom`, `SliderAtom`, `ChoiceGroupAtom`, `MacOSControls.drawPopUpButton`, `TextInputAtom`, `DisclosureAtom`) + SF Pro/Mono/New York/Rounded, `tnum`, `AttributedText` links, and multi-tone SF Symbols. |
| 13 | **Programmable Material Studio** | `material-studio` | `Sources/ZeroKitBlocks/MaterialStudioBlueprint.swift` | Unboxed `NSVisualEffectView`, Control Center nested dual-rim modules, and refractive Liquid Glass driven by `SurfaceMaterial` (Mode 12 GPU + `CABackdropLayer`). |
| 14 | **100k Real-Time Trading Chart** | `trading-chart` | `Sources/ZeroKitBlocks/TradingChartBlueprint.swift` | 100,000 OHLCV candles with 2-level exact min/max mip decimation (`SeriesDecimator`), GPU-instanced candles/volume, Mode 11 EMA/Area overlays, pinch-zoom/pan, magnetic crosshair, and Liquid Glass OHLCV tooltip. |
| 15 | **Living Diff Viewer** | `diff-viewer` | `Sources/ZeroKitBlocks/DiffViewerBlueprint.swift` | Split/Unified code diff viewer with Mode 5 GPU analytical cubic Bezier ribbons, multi-language zero-regex syntax highlighting (`DiffSyntaxHighlighter`), draggable Liquid Glass zipper handle, and per-hunk Accept/Reject undo stack. |
| 16 | **Pure-Metal VT100 Terminal** | `terminal` | `Sources/ZeroKitBlocks/TerminalBlueprint.swift` | VT100 / xterm-256color / 24-bit TrueColor terminal emulator (`ZeroKitTerminalEmulator`) with bounded ring scrollback, coalesced GPU cell runs, `OSC 133` command blocks, and interactive command simulator. |
| 17 | **Wet-Ink & Foil Stamp Studio** | `stamp-studio` | `Sources/ZeroKitBlocks/StampStudioBlueprint.swift` | Custom Metal `ShaderEffect` stamp book with 6 Apple-inspired commemorative stamps, wet-ink capillary bleed & drying gloss, Washi/Obsidian paper stocks, and gyro-reactive Champagne, Rose Gold, Silver & Holo Prism foil shimmer. |
| 18 | **Behaviors & Skins Proof** | `behaviors-proof` | `Sources/ZeroKitBlocks/BehaviorsSkinProofBlueprint.swift` | One toggle, slider, choice group and list driving four live-reactive Metal skins (native Liquid Glass, Swiss editorial, studio rack hardware, phosphor CRT oscilloscope) with 20/12/28/16 pt thumbs, Escape rollback, roving focus and typeahead. |

## CLI Commands

Manage components, blocks, verification, benchmarks, macOS `.app` bundles, and iOS builds with `swift run zerokit`:

- `init | add | diff | components | blocks` — scaffold apps (`--platform macos|ios|both`, `--template window|menubar`, `--remote --ref`) and copy-and-own components/blocks.
- `verify | lint | perf | doctor | docs | checklist` — run static polarity/architecture guardrails, headless verification, and scenario GPU benchmarks.
- `build | ios <doctor|sim|test|release>` — assemble standalone macOS `.app` bundles and drive iOS Simulator / TestFlight builds.
