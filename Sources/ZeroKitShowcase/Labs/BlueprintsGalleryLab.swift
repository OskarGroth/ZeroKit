import AppKit
import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
import simd

/// Interactive `shadcn/ui`-style Blueprints Gallery tab inside `ZeroKitShowcase`.
///
/// Lets users and agents live-interact with 6 flagship pure-`ZeroKitCore` copy-and-own blueprints,
/// switch `Theme` presets across the entire app, toggle the live `InspectorOverlay` (`⌥⌘I`),
/// and copy the exact `swift run zerokit add <slug>` CLI command to the clipboard in one click.
@MainActor
public final class BlueprintsGalleryLab {
    public enum ActiveBlueprint: String, CaseIterable, Sendable {
        case components = "components"
        case materials = "material-studio"
        case charts = "trading-chart"
        case diffViewer = "diff-viewer"
        case terminal = "terminal"
        case settings = "settings"
        case dataTable = "data-table"
        case kanban = "kanban"
        case editor = "editor"
        case nodeGraph = "node-graph"
        case splitInspector = "split-inspector"
        case formControls = "form-controls"

        public var title: String {
            switch self {
            case .components: return "Components & Type"
            case .materials: return "Materials"
            case .charts: return "Charts 100k"
            case .diffViewer: return "Diff Viewer"
            case .terminal: return "Terminal"
            case .dataTable: return "Data Table 100k"
            case .settings: return "Settings & Themes"
            case .kanban: return "Kanban"
            case .editor: return "100k Editor"
            case .nodeGraph: return "Node Graph"
            case .splitInspector: return "Split Inspector"
            case .formControls: return "Form Controls"
            }
        }

        public var shortTitle: String {
            switch self {
            case .components: return "Kit"
            case .materials: return "Mat"
            case .charts: return "Charts"
            case .diffViewer: return "Diff"
            case .terminal: return "Term"
            case .dataTable: return "Table"
            case .settings: return "Settings"
            case .kanban: return "Kanban"
            case .editor: return "Editor"
            case .nodeGraph: return "Nodes"
            case .splitInspector: return "Split"
            case .formControls: return "Forms"
            }
        }

        public var cliCommand: String {
            let folder = (self == .splitInspector) ? "Components" : "Blocks"
            return "swift run zerokit add \(rawValue) ./Sources/MyApp/\(folder)"
        }
    }

    public var active: ActiveBlueprint = .components
    public let components = ComponentsGalleryBlueprint()
    public let materials = MaterialStudioBlueprint()
    public let tradingChart = TradingChartBlueprint()
    public let diffViewer = DiffViewerBlueprint()
    public let terminal = TerminalBlueprint()
    public let dataTable = DataTableVirtualBlueprint(rowCount: 100_000)
    public let settings = SettingsWindowBlueprint(initialTheme: .apple)
    public let kanban = KanbanBoardBlueprint()
    public let editor = LargeTextEditorBlueprint(initialText: LargeTextEditorBlueprint.sampleDocument(lineCount: 25_000))
    public lazy var editorTextInputBridge = LargeEditorTextInputBridge(editor: editor)
    public let nodeGraph = InfiniteCanvasNodeGraphBlueprint()
    public let splitInspector = SplitView()
    public let formControls = FormControlsBlueprint()

    public var onToggleInspector: (() -> Void)? = nil
    public var onCopyCLI: ((String) -> Void)? = nil
    public var onOpenAnchoredMenu: ((_ menu: NSMenu, _ anchorRectPt: CGRect) -> Void)? = nil
    public var isInspectorEnabled: Bool = false

    private var copiedFlashRemainingSec: Float = 0
    private let popupMenuTarget = ComponentsPopUpMenuTarget()

    public init() {
        components.onOpenPopUpMenu = { [weak self] anchorRect in
            guard let self else { return }
            let menu = NSMenu(title: "Pipeline Mode")
            let icons = ["bolt.fill", "sun.max.fill", "archivebox.fill", "function"]
            self.popupMenuTarget.onSelect = { [weak self] idx in
                self?.components.selectBackend(index: idx)
            }
            for (i, title) in ComponentsGalleryBlueprint.backendOptions.enumerated() {
                let item = NSMenuItem(title: title, action: #selector(ComponentsPopUpMenuTarget.selectItem(_:)), keyEquivalent: "")
                item.target = self.popupMenuTarget
                item.tag = i
                item.state = (i == self.components.selectedBackendIndex) ? .on : .off
                if i < icons.count {
                    item.image = NSImage(systemSymbolName: icons[i], accessibilityDescription: title)
                }
                menu.addItem(item)
            }
            if let openMenu = self.onOpenAnchoredMenu {
                openMenu(menu, anchorRect)
            } else {
                let next = (self.components.selectedBackendIndex + 1) % ComponentsGalleryBlueprint.backendOptions.count
                self.components.selectBackend(index: next)
            }
        }
    }

    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var anim = false
        if copiedFlashRemainingSec > 0 {
            copiedFlashRemainingSec = max(0, copiedFlashRemainingSec - dt)
            anim = copiedFlashRemainingSec > 0
        }
        switch active {
        case .components:
            if components.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .materials:
            if materials.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .charts:
            if tradingChart.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .diffViewer:
            if diffViewer.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .terminal:
            if terminal.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .dataTable:
            if dataTable.step(dt: dt) { anim = true }
        case .settings:
            if settings.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .kanban:
            if kanban.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .editor:
            if editor.step(dt: dt) { anim = true }
        case .nodeGraph:
            if nodeGraph.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .splitInspector:
            if splitInspector.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .formControls:
            if formControls.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        }
        return anim
    }

    public func draw(
        into ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        let pal = ctx.palette
        let barH: CGFloat = 46
        let barRect = CGRect(x: rect.minX + 16, y: rect.minY + 6, width: max(200, rect.width - 32), height: barH)
        let r = ctx.themeRadius(18)
        let isFlatChrome = !ctx.isWindowKey || ctx.reduceTransparency
        if isFlatChrome {
            let flatFill = pal.isLight ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0) : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
            let flatBord = ctx.increaseContrast ? pal.borderStrong : (pal.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
            ctx.addRect(barRect, radiusPt: r, fill: flatFill, border: flatBord, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5, layer: .glassChrome)
        } else {
            ctx.addSoftShadow(barRect, radiusPt: r, sigmaPt: 4.5, offsetYPt: 6.5, color: SIMD4(0, 0, 0, pal.isLight ? 0.036 : 0.14), occluderOpaque: true, layer: .glassChrome)
            ctx.addLiquidGlass(barRect, radiusPt: r, border: ctx.increaseContrast ? pal.borderStrong : .zero, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0, strength: ctx.themeGlassStrength(1.0), layer: .glassChrome)
        }

        let compact = barRect.width < 940

        // Right-side action pills: Inspect (⌥⌘I) + Copy CLI
        var rightCursor = barRect.maxX - 8
        let inspLabel = compact ? "Inspect" : "Inspect ⌥⌘I"
        let inspW: CGFloat = compact ? 74 : 104
        let inspRect = CGRect(x: rightCursor - inspW, y: barRect.minY + 8, width: inspW, height: 30)
        let inspFill = isInspectorEnabled ? pal.accent : (hoveredID == "bp_gal_inspect" ? pal.surfaceElevated : pal.surfaceSubtle)
        let inspInk = isInspectorEnabled ? Theme.accessibleForeground(on: pal.accent) : pal.textPrimary
        ctx.addRect(inspRect, radiusPt: ctx.themeRadius(8), fill: inspFill, border: isInspectorEnabled ? .zero : pal.border, borderWidthPt: 0.5, clipPt: barRect, layer: .glassChrome)
        ctx.drawText(inspLabel, xPt: Float(inspRect.minX + 10), yPt: Float(inspRect.minY + 8), role: .semibold, sizePt: 11.5, color: inspInk, maxWidthPt: inspRect.width - 14, clipPt: inspRect, layer: .glassChrome)
        ctx.registerHit(HitRegion(id: "bp_gal_inspect", rectPt: inspRect, clipRectPt: barRect, zOrder: 80, role: .toggle, label: "Toggle Metal Inspector Overlay", isSelected: isInspectorEnabled, isFocused: focusedID == "bp_gal_inspect", cursor: .pointingHand))
        rightCursor = inspRect.minX - 6

        let copyLabel = copiedFlashRemainingSec > 0 ? "Copied!" : (compact ? "Copy CLI" : "zerokit add \(active.rawValue)")
        let copyW: CGFloat = compact ? 78 : min(210, CGFloat(copyLabel.count) * 6.8 + 26)
        let copyRect = CGRect(x: rightCursor - copyW, y: barRect.minY + 8, width: copyW, height: 30)
        if copyRect.minX > barRect.minX + 260 {
            let copyFill = copiedFlashRemainingSec > 0 ? pal.good : (hoveredID == "bp_gal_copy_cli" ? pal.surfaceElevated : pal.surfaceSubtle)
            let copyInk = copiedFlashRemainingSec > 0 ? Theme.accessibleForeground(on: pal.good) : pal.textSecondary
            ctx.addRect(copyRect, radiusPt: ctx.themeRadius(8), fill: copyFill, border: pal.border, borderWidthPt: 0.5, clipPt: barRect, layer: .glassChrome)
            ctx.drawText(copyLabel, xPt: Float(copyRect.minX + 10), yPt: Float(copyRect.minY + 8), role: copiedFlashRemainingSec > 0 ? .semibold : .mono, sizePt: 11, color: copyInk, maxWidthPt: copyRect.width - 14, clipPt: copyRect, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "bp_gal_copy_cli", rectPt: copyRect, clipRectPt: barRect, zOrder: 80, role: .button, label: "Copy zerokit add command", isFocused: focusedID == "bp_gal_copy_cli", cursor: .pointingHand))
            rightCursor = copyRect.minX - 10
        }

        // Left-side blueprint switcher pills (intrinsic widths so labels stay crisp and balanced)
        let availW = max(120, rightCursor - (barRect.minX + 8))
        let count = ActiveBlueprint.allCases.count
        let gap: CGFloat = 5
        let useShort = availW < 620
        let rawWidths: [CGFloat] = ActiveBlueprint.allCases.map { bp in
            let lbl = useShort ? bp.shortTitle : bp.title
            return max(56, CGFloat(lbl.count) * 6.8 + 24)
        }
        let sumW = rawWidths.reduce(0, +) + gap * CGFloat(max(0, count - 1))
        let scale = sumW > availW ? (availW - gap * CGFloat(max(0, count - 1))) / max(1, rawWidths.reduce(0, +)) : 1.0
        var px = barRect.minX + 8
        for (idx, bp) in ActiveBlueprint.allCases.enumerated() {
            let pillW = max(44, (rawWidths[idx] * scale).rounded())
            let pr = CGRect(x: px, y: barRect.minY + 8, width: pillW, height: 30)
            let pid = "bp_gal_tab_\(bp.rawValue)"
            let isSel = (active == bp)
            let isHov = (hoveredID == pid)
            if isSel {
                ctx.addRect(pr, radiusPt: ctx.themeRadius(8), fill: pal.accent, clipPt: barRect, layer: .glassChrome)
            } else if isHov {
                ctx.addRect(pr, radiusPt: ctx.themeRadius(8), fill: pal.surfaceElevated, clipPt: barRect, layer: .glassChrome)
            }
            let ink = isSel
                ? (Theme.relativeLuminance(pal.accent) > 0.50 ? SIMD4<Float>(0.08, 0.09, 0.11, 1) : SIMD4<Float>(1, 1, 1, 1))
                : pal.textPrimary
            let lbl = (useShort || pillW < 92) ? bp.shortTitle : bp.title
            let estTextW = CGFloat(lbl.count) * 6.4
            let textX = pr.minX + max(8, (pr.width - estTextW) * 0.5)
            ctx.drawText(lbl, xPt: Float(textX), yPt: Float(pr.minY + 8), role: isSel ? .semibold : .medium, sizePt: 11.5, color: ink, maxWidthPt: max(18, pr.width - 12), clipPt: pr, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: pid, rectPt: pr, clipRectPt: barRect, zOrder: 80, role: .tab, label: bp.title, isSelected: isSel, isFocused: focusedID == pid, cursor: .pointingHand))
            px += pillW + gap
        }

        // Active Blueprint Stage
        let stageRect = CGRect(
            x: rect.minX + 16,
            y: barRect.maxY + 10,
            width: max(120, rect.width - 32),
            height: max(120, rect.maxY - barRect.maxY - 18)
        )

        switch active {
        case .components:
            components.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .materials:
            materials.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .charts:
            tradingChart.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID, pointerPt: pointerPt)
        case .diffViewer:
            diffViewer.draw(into: ctx, rect: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .terminal:
            terminal.draw(into: ctx, rect: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .dataTable:
            dataTable.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .settings:
            settings.draw(into: ctx, boundsPt: stageRect, applySelectedThemeToContext: false, hoveredID: hoveredID, focusedID: focusedID)
        case .kanban:
            kanban.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .editor:
            editor.draw(into: ctx, boundsPt: stageRect)
        case .nodeGraph:
            nodeGraph.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID)
        case .splitInspector:
            splitInspector.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID)
        case .formControls:
            let cardW = min(460, max(280, stageRect.width))
            let cardRect = CGRect(
                x: stageRect.midX - cardW * 0.5,
                y: stageRect.minY,
                width: cardW,
                height: max(120, stageRect.height)
            )
            formControls.draw(into: ctx, boundsPt: cardRect, hoveredID: hoveredID, focusedID: focusedID)
        }
    }

    @discardableResult
    public func handleAction(id: String, modifiers: KeyModifiers = []) -> Bool {
        if id == "bp_gal_inspect" {
            onToggleInspector?()
            return true
        }
        if id == "bp_gal_copy_cli" {
            let cmd = active.cliCommand
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
            copiedFlashRemainingSec = 1.6
            onCopyCLI?(cmd)
            return true
        }
        if id.hasPrefix("bp_gal_tab_") {
            let raw = String(id.dropFirst("bp_gal_tab_".count))
            if let bp = ActiveBlueprint(rawValue: raw) {
                if active == .editor && bp != .editor {
                    editor.unmarkText()
                }
                if active == .components && bp != .components {
                    components.specimenEditor.unmarkText()
                    components.isSpecimenFocused = false
                }
                cancelActiveGestures()
                active = bp
                return true
            }
        }
        switch active {
        case .components:
            return components.handleAction(id: id)
        case .materials:
            return materials.handleAction(id: id)
        case .charts:
            return tradingChart.handleAction(id: id)
        case .diffViewer:
            return diffViewer.handleAction(id: id)
        case .terminal:
            return terminal.handleAction(id: id)
        case .dataTable:
            return dataTable.handleAction(id: id, modifiers: modifiers)
        case .settings:
            return settings.handleAction(id: id)
        case .kanban:
            return kanban.handleAction(id: id)
        case .formControls:
            return formControls.handleAction(id: id)
        case .editor, .nodeGraph, .splitInspector:
            return false
        }
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        switch active {
        case .components:
            return components.handlePointerDown(at: pointPt)
        case .materials:
            return materials.handlePointerDown(at: pointPt)
        case .charts:
            return tradingChart.handlePointerDown(at: pointPt)
        case .diffViewer:
            return diffViewer.handlePointerDown(pointPt: pointPt)
        case .terminal:
            return false
        case .dataTable:
            return dataTable.handlePointerDown(at: pointPt, clickCount: clickCount)
        case .settings:
            return settings.handlePointerDown(at: pointPt)
        case .kanban:
            return kanban.handlePointerDown(at: pointPt)
        case .editor:
            return editor.handlePointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
        case .nodeGraph:
            return nodeGraph.handlePointerDown(at: pointPt, modifiers: modifiers)
        case .splitInspector:
            return splitInspector.handlePointerDown(at: pointPt, clickCount: clickCount)
        case .formControls:
            return formControls.handlePointerDown(at: pointPt)
        }
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        switch active {
        case .components: components.handlePointerDrag(to: pointPt)
        case .materials: _ = materials.handlePointerDragged(to: pointPt)
        case .charts: tradingChart.handlePointerDrag(to: pointPt)
        case .diffViewer: _ = diffViewer.handlePointerDrag(pointPt: pointPt)
        case .terminal: break
        case .dataTable: dataTable.handlePointerDrag(to: pointPt)
        case .settings: settings.handlePointerDrag(to: pointPt)
        case .kanban: kanban.handlePointerDrag(to: pointPt)
        case .editor: editor.handlePointerDrag(to: pointPt)
        case .nodeGraph: nodeGraph.handlePointerDrag(to: pointPt)
        case .splitInspector: splitInspector.handlePointerDrag(to: pointPt)
        case .formControls: formControls.handlePointerDrag(to: pointPt)
        }
    }

    public func handlePointerUp() {
        switch active {
        case .components: components.handlePointerUp()
        case .materials: materials.handlePointerUp()
        case .charts: tradingChart.handlePointerUp()
        case .diffViewer: _ = diffViewer.handlePointerUp()
        case .terminal: break
        case .dataTable: dataTable.handlePointerUp()
        case .settings: settings.handlePointerUp()
        case .kanban: kanban.handlePointerUp()
        case .editor: editor.handlePointerUp()
        case .nodeGraph: nodeGraph.handlePointerUp()
        case .splitInspector: splitInspector.handlePointerUp()
        case .formControls: formControls.handlePointerUp()
        }
    }

    public func cancelActiveGestures() {
        components.handlePointerUp(cancelled: true)
        materials.handlePointerUp()
        tradingChart.handlePointerUp()
        _ = diffViewer.handlePointerUp()
        dataTable.handlePointerUp()
        settings.handlePointerUp(cancelled: true)
        kanban.cancelDrag()
        editor.handlePointerUp()
        nodeGraph.handlePointerUp()
        splitInspector.handlePointerUp()
        formControls.handlePointerUp(cancelled: true)
    }

    public func handleVerticalScroll(
        deltaY: Float,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        isPrecise: Bool,
        pointerPt: CGPoint?
    ) {
        let effPhase: NSEvent.Phase = isPrecise ? phase : []
        let effMom: NSEvent.Phase = isPrecise ? momentumPhase : []
        let ts = ScrollAxisState.activeEventTimestamp ?? ProcessInfo.processInfo.systemUptime
        switch active {
        case .components:
            components.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .materials:
            break
        case .charts:
            tradingChart.handleVerticalScroll(deltaY: deltaY, pointerPt: pointerPt)
        case .diffViewer:
            diffViewer.scroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .terminal:
            terminal.scroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
            let maxOff = max(0, terminal.scroll.contentExtent - terminal.scroll.viewportExtent)
            terminal.isAutoFollow = (maxOff - terminal.scroll.offset) <= 12
        case .dataTable:
            dataTable.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .settings:
            settings.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .kanban:
            kanban.handleVerticalScroll(
                at: pointerPt,
                deltaY: deltaY,
                isTouchMayBegin: effPhase == .mayBegin,
                isTouchActive: effPhase == .began || effPhase == .changed,
                isTouchEnded: effPhase == .ended || effPhase == .cancelled,
                isMomentum: effMom == .began || effMom == .changed,
                isMomentumEnded: effMom == .ended || effMom == .cancelled,
                isDiscrete: effPhase == [] && effMom == [],
                now: ts
            )
        case .editor:
            editor.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .nodeGraph:
            if NSEvent.modifierFlags.contains(.command) {
                let factor = max(0.25, min(4.0, 1.0 - deltaY * 0.01))
                nodeGraph.camera.zoom(by: factor, aroundScreenPt: pointerPt ?? CGPoint(x: 560, y: 360))
            } else {
                nodeGraph.camera.pan(byScreenDelta: CGPoint(x: 0, y: CGFloat(-deltaY)))
            }
        case .splitInspector:
            break
        case .formControls:
            formControls.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        }
    }

    public func handleHorizontalScroll(
        zoneID: String,
        deltaX: Float,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        isPrecise: Bool,
        pointerPt: CGPoint?
    ) {
        let effPhase: NSEvent.Phase = isPrecise ? phase : []
        let effMom: NSEvent.Phase = isPrecise ? momentumPhase : []
        if active == .kanban && zoneID == "kanban_board_h" {
            kanban.scrollX.applyScrollInput(delta: deltaX, phase: effPhase, momentumPhase: effMom)
        } else if active == .charts && zoneID == "trading_chart_h" {
            tradingChart.handleHorizontalScroll(deltaX: deltaX)
        } else if active == .nodeGraph {
            nodeGraph.camera.pan(byScreenDelta: CGPoint(x: CGFloat(-deltaX), y: 0))
        }
    }

    public func handlePinch(magnificationDelta: Float, pointerPt: CGPoint?) {
        if active == .nodeGraph {
            let factor = max(0.5, min(2.0, 1.0 + magnificationDelta))
            nodeGraph.camera.zoom(by: factor, aroundScreenPt: pointerPt ?? CGPoint(x: 560, y: 360))
        } else if active == .charts {
            tradingChart.handlePinch(magnificationDelta: magnificationDelta, pointerPt: pointerPt)
        }
    }

    @discardableResult
    public func handleSliderStep(actionID: String, delta: Int) -> Bool {
        if active == .components {
            return components.handleSliderStep(id: actionID, delta: delta)
        }
        if active == .materials {
            return materials.handleSliderStep(actionID: actionID, delta: delta)
        }
        if active == .formControls {
            return formControls.handleSliderStep(id: actionID, delta: delta)
        }
        return false
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String? = nil) -> Bool {
        switch active {
        case .components: return components.handleKeyDown(event, focusedID: focusedID)
        case .materials: return materials.handleKeyDown(event, focusedID: focusedID)
        case .charts: return tradingChart.handleKeyDown(event)
        case .diffViewer:
            return diffViewer.handleKeyDown(
                keyCode: event.keyCode,
                characters: event.charactersIgnoringModifiers,
                command: event.modifiers.contains(.command),
                shift: event.modifiers.contains(.shift)
            )
        case .terminal:
            return terminal.handleKeyDown(
                keyCode: event.keyCode,
                characters: event.characters,
                command: event.modifiers.contains(.command)
            )
        case .dataTable: return dataTable.handleKeyDown(event)
        case .kanban: return kanban.handleKeyDown(event)
        case .editor:
            // Route Command edit/undo/clipboard chords directly; let ZeroKitCanvasView's NSTextInputClient
            // (`interpretKeyEvents` -> `editorTextInputBridge`) drive CJK/IME, dead keys, Emoji, and editing selectors!
            if event.modifiers.contains(.command) {
                let lower = event.charactersIgnoringModifiers.lowercased()
                let hasShift = event.modifiers.contains(.shift)
                switch lower {
                case "z":
                    return hasShift ? editor.redo() : editor.undo()
                case "a":
                    editor.selectAll()
                    return true
                case "c":
                    let sel = editor.selectedText()
                    guard !sel.isEmpty else { return true }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sel, forType: .string)
                    return true
                case "x":
                    if let cut = editor.cutSelectedText() {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cut, forType: .string)
                    }
                    return true
                case "v":
                    if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
                        editor.insertCommittedText(str)
                    }
                    return true
                default:
                    return false
                }
            }
            return false
        case .nodeGraph: return nodeGraph.handleKeyDown(event)
        case .splitInspector: return splitInspector.handleKeyDown(event)
        case .formControls: return formControls.handleKeyDown(event, focusedID: focusedID)
        case .settings: return false
        }
    }
}

/// Bridges pure-`ZeroKitCore` `LargeTextEditorBlueprint` into macOS `NSTextInputClient`
/// (`ZeroKitTextInputDelegate`) for full CJK/Japanese/Korean IME, dead keys, Emoji picker,
/// candidate-window positioning, and native Edit menu actions.
@MainActor
public final class LargeEditorTextInputBridge: ZeroKitTextInputDelegate {
    public let editor: LargeTextEditorBlueprint

    public init(editor: LargeTextEditorBlueprint) {
        self.editor = editor
    }

    public var activeTextRegionID: String? { "zk_large_editor" }
    public var textFieldRectPt: CGRect? { editor.bodyRectPt }
    public var currentText: String {
        // Keep VoiceOver/NSTextInputClient responsive on huge files by capping full-string export
        let len = min(editor.buffer.utf16Length, 65_536)
        return editor.buffer.substring(utf16Range: 0..<len)
    }

    public func insertText(_ string: String, replacementRange: NSRange) {
        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        editor.insertCommittedText(string, replacementRangeUTF16: rep)
    }

    public func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange) {
        setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange, clauses: [])
    }

    public func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange, clauses: [MarkedClauseSpan]) {
        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        let relStart = selectedRange.location == NSNotFound ? string.utf16.count : max(0, selectedRange.location)
        let relEnd = relStart + max(0, selectedRange.length)
        editor.setMarkedText(string, selectedRangeRelative: relStart..<relEnd, replacementRangeUTF16: rep, clauses: clauses)
    }

    public func unmarkText() {
        editor.unmarkText()
    }

    public func discardMarkedText() {
        editor.discardMarkedText()
    }

    public func selectedRange() -> NSRange {
        let sel = editor.selectionUTF16
        return NSRange(location: sel.lowerBound, length: sel.count)
    }

    public func markedRange() -> NSRange {
        guard let m = editor.markedRangeUTF16 else { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: m.lowerBound, length: m.count)
    }

    public func hasMarkedText() -> Bool {
        editor.hasMarkedText
    }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard range.location != NSNotFound else { return nil }
        let total = editor.buffer.utf16Length
        let lo = max(0, min(total, range.location))
        let hi = max(lo, min(total, range.location + min(range.length, 4096)))
        actualRange?.pointee = NSRange(location: lo, length: hi - lo)
        guard hi > lo else { return NSAttributedString(string: "") }
        return NSAttributedString(string: editor.buffer.substring(utf16Range: lo..<hi))
    }

    public func firstRectInViewPt(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> CGRect {
        let total = editor.buffer.utf16Length
        let lo = (range.location == NSNotFound) ? editor.caretUTF16 : max(0, min(total, range.location))
        let hi = max(lo, min(total, lo + max(0, range.length)))
        actualRange?.pointee = NSRange(location: lo, length: hi - lo)
        return editor.firstRectPt(forUTF16Range: lo..<hi)
    }

    public func characterIndexInViewPt(for pointPt: CGPoint) -> Int {
        editor.utf16Offset(atViewPt: pointPt)
    }

    public func setSelectedRange(_ range: NSRange) {
        guard range.location != NSNotFound else { return }
        editor.setSelection(utf16Range: range.location..<(range.location + max(0, range.length)))
    }

    public func replaceAllText(_ text: String) {
        editor.unmarkText()
        editor.buffer.replace(utf16Range: 0..<editor.buffer.utf16Length, with: text, recordUndo: true)
        editor.setSelection(utf16Range: text.utf16.count..<text.utf16.count)
    }

    public func handleSubmit() -> Bool {
        editor.insertCommittedText("\n")
        return true
    }

    public func handleEditorCommand(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.deleteBackward(_:)):
            editor.deleteBackward(); return true
        case #selector(NSResponder.deleteForward(_:)):
            editor.deleteForward(); return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            editor.insertCommittedText("\n"); return true
        case #selector(NSResponder.insertTab(_:)):
            editor.insertCommittedText("    "); return true
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)):
            editor.moveCaretHorizontal(delta: -1, extendingSelection: false); return true
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)):
            editor.moveCaretHorizontal(delta: 1, extendingSelection: false); return true
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)):
            editor.moveCaretHorizontal(delta: -1, extendingSelection: true); return true
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)):
            editor.moveCaretHorizontal(delta: 1, extendingSelection: true); return true
        case #selector(NSResponder.moveUp(_:)):
            editor.moveCaretVertical(deltaLines: -1, extendingSelection: false); return true
        case #selector(NSResponder.moveDown(_:)):
            editor.moveCaretVertical(deltaLines: 1, extendingSelection: false); return true
        case #selector(NSResponder.moveUpAndModifySelection(_:)):
            editor.moveCaretVertical(deltaLines: -1, extendingSelection: true); return true
        case #selector(NSResponder.moveDownAndModifySelection(_:)):
            editor.moveCaretVertical(deltaLines: 1, extendingSelection: true); return true
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)):
            editor.moveCaretToLineBoundary(end: false, extendingSelection: false); return true
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)):
            editor.moveCaretToLineBoundary(end: true, extendingSelection: false); return true
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)):
            editor.moveCaretToLineBoundary(end: false, extendingSelection: true); return true
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)):
            editor.moveCaretToLineBoundary(end: true, extendingSelection: true); return true
        case #selector(NSResponder.moveToBeginningOfDocument(_:)):
            editor.moveCaretToDocumentBoundary(end: false, extendingSelection: false); return true
        case #selector(NSResponder.moveToEndOfDocument(_:)):
            editor.moveCaretToDocumentBoundary(end: true, extendingSelection: false); return true
        case #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)):
            editor.moveCaretToDocumentBoundary(end: false, extendingSelection: true); return true
        case #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)):
            editor.moveCaretToDocumentBoundary(end: true, extendingSelection: true); return true
        case #selector(NSResponder.selectAll(_:)):
            editor.selectAll(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            if editor.hasMarkedText {
                editor.discardMarkedText()
                return true
            }
            return false
        default:
            return false
        }
    }

    public func canPerformEditMenuAction(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSText.cut(_:)), #selector(NSText.copy(_:)):
            return !editor.selectionUTF16.isEmpty
        case #selector(NSText.paste(_:)):
            return NSPasteboard.general.string(forType: .string)?.isEmpty == false
        case #selector(NSText.selectAll(_:)):
            return editor.buffer.utf16Length > 0
        case #selector(ZeroKitCanvasView.undo(_:)):
            return editor.buffer.canUndo
        case #selector(ZeroKitCanvasView.redo(_:)):
            return editor.buffer.canRedo
        default:
            return false
        }
    }

    public func handleEditMenuAction(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSText.cut(_:)):
            guard let cut = editor.cutSelectedText() else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cut, forType: .string)
            return true
        case #selector(NSText.copy(_:)):
            let sel = editor.selectedText()
            guard !sel.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sel, forType: .string)
            return true
        case #selector(NSText.paste(_:)):
            guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else { return false }
            editor.insertCommittedText(str)
            return true
        case #selector(NSText.selectAll(_:)):
            editor.selectAll()
            return true
        case #selector(ZeroKitCanvasView.undo(_:)):
            return editor.undo()
        case #selector(ZeroKitCanvasView.redo(_:)):
            return editor.redo()
        default:
            return false
        }
    }
}

@MainActor
private final class ComponentsPopUpMenuTarget: NSObject {
    var onSelect: ((Int) -> Void)?

    @objc func selectItem(_ sender: NSMenuItem) {
        onSelect?(sender.tag)
    }
}
