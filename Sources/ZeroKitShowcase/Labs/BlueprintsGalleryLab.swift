import AppKit
import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitMac
import ZeroKitRecipes
import simd

/// Interactive `shadcn/ui`-style Blueprints Gallery tab inside `ZeroKitShowcase`.
///
/// Lets users and agents live-interact with 6 flagship pure-`ZeroKitCore` copy-and-own blueprints,
/// switch `ZeroKitTheme` presets across the entire app, toggle the live `ZeroKitInspectorOverlay` (`⌥⌘I`),
/// and copy the exact `swift run zerokit add <slug>` CLI command to the clipboard in one click.
@MainActor
public final class BlueprintsGalleryLab {
    public enum ActiveBlueprint: String, CaseIterable, Sendable {
        case dataTable = "data-table"
        case settings = "settings"
        case kanban = "kanban"
        case editor = "editor"
        case nodeGraph = "node-graph"
        case splitInspector = "split-inspector"
        case formControls = "form-controls"

        public var title: String {
            switch self {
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
            "swift run zerokit add \(rawValue) ./Sources/MyApp/Blueprints"
        }
    }

    public var active: ActiveBlueprint = .settings
    public let dataTable = DataTableVirtualBlueprint(rowCount: 100_000)
    public let settings = SettingsWindowBlueprint(initialTheme: .apple)
    public let kanban = KanbanBoardBlueprint()
    public let editor = LargeTextEditorBlueprint(initialText: LargeTextEditorBlueprint.sampleDocument(lineCount: 25_000))
    public let nodeGraph = InfiniteCanvasNodeGraphBlueprint()
    public let splitInspector = SplitInspectorBlueprint()
    public let formControls = FormControlsBlueprint()

    public var onToggleInspector: (() -> Void)? = nil
    public var onCopyCLI: ((String) -> Void)? = nil
    public var isInspectorEnabled: Bool = false

    private var copiedFlashRemainingSec: Float = 0

    public init() {}

    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var anim = false
        if copiedFlashRemainingSec > 0 {
            copiedFlashRemainingSec = max(0, copiedFlashRemainingSec - dt)
            anim = copiedFlashRemainingSec > 0
        }
        switch active {
        case .dataTable:
            if dataTable.step(dt: dt) { anim = true }
        case .settings:
            if settings.step(dt: dt) { anim = true }
        case .kanban:
            if kanban.step(dt: dt) { anim = true }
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
        let r = ctx.themeRadius(13)
        ctx.addSoftShadow(barRect, radiusPt: r, sigmaPt: 12, offsetYPt: 4, color: SIMD4(0, 0, 0, pal.isLight ? 0.10 : 0.26), layer: .glassChrome)
        ctx.addLiquidGlass(barRect, radiusPt: r, border: pal.glassBorder, borderWidthPt: 0.75, strength: ctx.themeGlassStrength(0.95), layer: .glassChrome)

        let compact = barRect.width < 940

        // Right-side action pills: Inspect (⌥⌘I) + Copy CLI
        var rightCursor = barRect.maxX - 8
        let inspLabel = compact ? "Inspect" : "Inspect ⌥⌘I"
        let inspW: CGFloat = compact ? 74 : 104
        let inspRect = CGRect(x: rightCursor - inspW, y: barRect.minY + 8, width: inspW, height: 30)
        let inspFill = isInspectorEnabled ? pal.accent : (hoveredID == "bp_gal_inspect" ? pal.surfaceElevated : pal.surfaceSubtle)
        let inspInk = isInspectorEnabled ? ZeroKitTheme.accessibleForeground(on: pal.accent) : pal.textPrimary
        ctx.addRect(inspRect, radiusPt: ctx.themeRadius(8), fill: inspFill, border: isInspectorEnabled ? .zero : pal.border, borderWidthPt: 0.5, clipPt: barRect, layer: .glassChrome)
        ctx.drawText(inspLabel, xPt: Float(inspRect.minX + 10), yPt: Float(inspRect.minY + 8), role: .semibold, sizePt: 11.5, color: inspInk, maxWidthPt: inspRect.width - 14, clipPt: inspRect, layer: .glassChrome)
        ctx.registerHit(HitRegion(id: "bp_gal_inspect", rectPt: inspRect, clipRectPt: barRect, zOrder: 80, role: .toggle, label: "Toggle Metal Inspector Overlay", isSelected: isInspectorEnabled, isFocused: focusedID == "bp_gal_inspect", cursor: .pointingHand))
        rightCursor = inspRect.minX - 6

        let copyLabel = copiedFlashRemainingSec > 0 ? "Copied!" : (compact ? "Copy CLI" : "zerokit add \(active.rawValue)")
        let copyW: CGFloat = compact ? 78 : min(210, CGFloat(copyLabel.count) * 6.8 + 26)
        let copyRect = CGRect(x: rightCursor - copyW, y: barRect.minY + 8, width: copyW, height: 30)
        if copyRect.minX > barRect.minX + 260 {
            let copyFill = copiedFlashRemainingSec > 0 ? pal.good : (hoveredID == "bp_gal_copy_cli" ? pal.surfaceElevated : pal.surfaceSubtle)
            let copyInk = copiedFlashRemainingSec > 0 ? ZeroKitTheme.accessibleForeground(on: pal.good) : pal.textSecondary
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
            let ink = isSel ? ZeroKitTheme.accessibleForeground(on: pal.accent) : pal.textPrimary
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
                cancelActiveGestures()
                active = bp
                return true
            }
        }
        switch active {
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
        case .dataTable:
            return dataTable.handlePointerDown(at: pointPt, clickCount: clickCount)
        case .settings:
            return settings.handlePointerDown(at: pointPt)
        case .kanban:
            return kanban.handlePointerDown(at: pointPt)
        case .editor:
            return editor.handlePointerDown(at: pointPt, modifiers: modifiers)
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
        dataTable.handlePointerUp()
        settings.handlePointerUp()
        kanban.cancelDrag()
        editor.handlePointerUp()
        nodeGraph.handlePointerUp()
        splitInspector.handlePointerUp()
        formControls.handlePointerUp()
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
        } else if active == .nodeGraph {
            nodeGraph.camera.pan(byScreenDelta: CGPoint(x: CGFloat(-deltaX), y: 0))
        }
    }

    public func handlePinch(magnificationDelta: Float, pointerPt: CGPoint?) {
        if active == .nodeGraph {
            let factor = max(0.5, min(2.0, 1.0 + magnificationDelta))
            nodeGraph.camera.zoom(by: factor, aroundScreenPt: pointerPt ?? CGPoint(x: 560, y: 360))
        }
    }

    @discardableResult
    public func handleSliderStep(actionID: String, delta: Int) -> Bool {
        if active == .formControls {
            return formControls.handleSliderStep(id: actionID, delta: delta)
        }
        return false
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String? = nil) -> Bool {
        switch active {
        case .dataTable: return dataTable.handleKeyDown(event)
        case .kanban: return kanban.handleKeyDown(event)
        case .editor: return editor.handleKeyDown(event)
        case .nodeGraph: return nodeGraph.handleKeyDown(event)
        case .splitInspector: return splitInspector.handleKeyDown(event)
        case .formControls: return formControls.handleKeyDown(event, focusedID: focusedID)
        case .settings: return false
        }
    }
}
