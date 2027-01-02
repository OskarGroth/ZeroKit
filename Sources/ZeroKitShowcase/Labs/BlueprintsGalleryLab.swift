import AppKit
import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitAutomation
import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
import simd

/// Interactive `shadcn/ui`-style Blueprints Gallery tab inside `ZeroKitShowcase`.
///
/// Lets users and agents live-interact with pure-`ZeroKitCore` copy-and-own blueprints,
/// switch `Theme` presets across the entire app, toggle the live `InspectorOverlay` (`⌥⌘I`),
/// and copy the exact `swift run zerokit add <slug>` CLI command to the clipboard in one click.
@MainActor
public final class BlueprintsGalleryLab {
    public enum Section: String, CaseIterable, Sendable {
        case controls = "MACOS CONTROLS"
        case components = "COMPONENTS"
        case blocks = "BLOCKS"
    }

    public enum ActiveBlueprint: String, CaseIterable, Sendable {
        case controls = "controls"
        case components = "components"
        case formControls = "form-controls"
        case materials = "material-studio"
        case stamps = "stamp-studio"
        case splitInspector = "split-inspector"
        case behaviorsProof = "behaviors-proof"
        case settings = "settings"
        case dataTable = "data-table"
        case charts = "trading-chart"
        case kanban = "kanban"
        case diffViewer = "diff-viewer"
        case terminal = "terminal"
        case editor = "editor"
        case nodeGraph = "node-graph"

        public var section: Section {
            switch self {
            case .controls: return .controls
            case .components, .formControls, .materials, .stamps, .splitInspector, .behaviorsProof: return .components
            case .settings, .dataTable, .charts, .kanban, .diffViewer, .terminal, .editor, .nodeGraph: return .blocks
            }
        }

        public var title: String {
            switch self {
            case .controls: return "Native Controls"
            case .components: return "Component Kit"
            case .materials: return "Materials Studio"
            case .stamps: return "Stamp Studio"
            case .charts: return "Charts 100k"
            case .diffViewer: return "Diff Viewer"
            case .terminal: return "Terminal"
            case .dataTable: return "Data Table 100k"
            case .settings: return "Settings & Themes"
            case .kanban: return "Kanban Board"
            case .editor: return "100k Editor"
            case .nodeGraph: return "Node Graph"
            case .splitInspector: return "Split Inspector"
            case .behaviorsProof: return "Behaviors & Skins"
            case .formControls: return "Form Controls"
            }
        }

        public var shortTitle: String {
            switch self {
            case .controls: return "Controls"
            case .components: return "Kit"
            case .materials: return "Mat"
            case .stamps: return "Stamps"
            case .charts: return "Charts"
            case .diffViewer: return "Diff"
            case .terminal: return "Term"
            case .dataTable: return "Table"
            case .settings: return "Settings"
            case .kanban: return "Kanban"
            case .editor: return "Editor"
            case .nodeGraph: return "Nodes"
            case .splitInspector: return "Split"
            case .behaviorsProof: return "Skins"
            case .formControls: return "Forms"
            }
        }

        public var symbol: String {
            switch self {
            case .controls: return "switch.2"
            case .components: return "square.grid.2x2"
            case .formControls: return "slider.horizontal.3"
            case .materials: return "sparkles.rectangle.stack"
            case .stamps: return "seal.fill"
            case .splitInspector: return "sidebar.left"
            case .behaviorsProof: return "rectangle.split.3x1"
            case .settings: return "gearshape"
            case .dataTable: return "tablecells"
            case .charts: return "chart.xyaxis.line"
            case .kanban: return "rectangle.3.group"
            case .diffViewer: return "arrow.left.arrow.right.square"
            case .terminal: return "terminal"
            case .editor: return "doc.text"
            case .nodeGraph: return "point.3.connected.trianglepath.dotted"
            }
        }

        public var cliCommand: String {
            if self == .controls {
                return "swift run zerokit add button toggle choice-group window-toolbar ./Sources/MyApp/Components"
            }
            let folder = (self == .splitInspector) ? "Components" : "Blocks"
            return "swift run zerokit add \(rawValue) ./Sources/MyApp/\(folder)"
        }
    }

    public static let sidebarWidthPt: CGFloat = 208
    /// Horizontal offset from `canvas.centerX` to the right-half SwiftUI split pane when `.controls` is active.
    /// Matches `stageRect.minX + stageRect.width * 0.5` (`12 + 208 + 12 + (W - 244)/2 = W/2 + 110`).
    public static let controlsSwiftUISplitCenterOffsetPt: CGFloat = 110

    public var active: ActiveBlueprint = .components {
        didSet {
            // However the switch happened, returning later must not find a stranded drag.
            if active != oldValue { cancelActiveGestures() }
        }
    }
    public weak var controlsLab: MacOSControlsLab? = nil
    public let components = ComponentsGalleryBlueprint()
    public let materials = MaterialStudioBlueprint()
    public let stamps = StampStudioBlueprint()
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
    public let behaviorsProof = BehaviorsSkinProofBlueprint()

    public var sidebarScroll = ScrollAxisState()
    private var lastSidebarRect: CGRect = .zero

    public var onToggleInspector: (() -> Void)? = nil
    public var onCopyCLI: ((String) -> Void)? = nil
    public var onActiveChanged: (() -> Void)? = nil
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
        if sidebarScroll.step(dt: dt) { anim = true }
        if copiedFlashRemainingSec > 0 {
            copiedFlashRemainingSec = max(0, copiedFlashRemainingSec - dt)
            anim = copiedFlashRemainingSec > 0
        }
        switch active {
        case .controls:
            if controlsLab?.step(dt: dt) == true { anim = true }
        case .components:
            if components.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .materials:
            if materials.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        case .stamps:
            if stamps.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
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
        case .behaviorsProof:
            if behaviorsProof.step(dt: dt, reduceMotion: reduceMotion) { anim = true }
        }
        return anim
    }

    public func draw(
        into ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?,
        showCaret: Bool = true,
        isWindowActive: Bool = true,
        isSplitWithSwiftUI: Bool = false
    ) {
        let pal = ctx.palette
        let sidebarW: CGFloat = Self.sidebarWidthPt
        let effectiveSidebarW: CGFloat = (isSplitWithSwiftUI && active == .controls)
            ? sidebarW
            : min(sidebarW, max(140, rect.width * 0.34))
        let sidebarRect = CGRect(
            x: rect.minX + 12,
            y: rect.minY + 6,
            width: effectiveSidebarW,
            height: max(120, rect.height - 14)
        )
        lastSidebarRect = sidebarRect

        // Master-Detail Left Sidebar Panel (shared FloatingSidebar primitive)
        FloatingSidebar.drawPanel(into: ctx, rect: sidebarRect, surface: .solid, radiusPt: 14, layer: .baseChrome)

        let footerH: CGFloat = 76
        let listRect = CGRect(
            x: sidebarRect.minX,
            y: sidebarRect.minY + 6,
            width: sidebarRect.width,
            height: max(40, sidebarRect.height - footerH - 10)
        )

        // Compute total sidebar list height for bounded vertical scroll on compact windows
        let sectionHeaderH: CGFloat = 24
        let rowH: CGFloat = 30
        let rowGap: CGFloat = 2
        let sectionGap: CGFloat = 10
        var totalListH: CGFloat = 4
        for (sIdx, sec) in Section.allCases.enumerated() {
            if sIdx > 0 { totalListH += sectionGap }
            totalListH += sectionHeaderH
            let items = ActiveBlueprint.allCases.filter { $0.section == sec }
            totalListH += CGFloat(items.count) * (rowH + rowGap)
        }
        totalListH += 6
        sidebarScroll.updateExtents(content: Float(totalListH), viewport: Float(listRect.height))

        var curY = listRect.minY + 4 - CGFloat(sidebarScroll.offset)
        for (sIdx, sec) in Section.allCases.enumerated() {
            if sIdx > 0 { curY += sectionGap }
            let hdrRect = CGRect(x: listRect.minX + 12, y: curY, width: listRect.width - 24, height: sectionHeaderH)
            if hdrRect.maxY >= listRect.minY && hdrRect.minY <= listRect.maxY {
                FloatingSidebar.drawSectionHeader(into: ctx, title: sec.rawValue, rect: hdrRect, clipPt: listRect, layer: .baseChrome)
            }
            curY += sectionHeaderH

            let items = ActiveBlueprint.allCases.filter { $0.section == sec }
            for bp in items {
                let rowRect = CGRect(x: listRect.minX + 8, y: curY, width: listRect.width - 16, height: rowH)
                curY += rowH + rowGap
                guard rowRect.maxY >= listRect.minY - 2 && rowRect.minY <= listRect.maxY + 2 else { continue }
                let pid = "bp_gal_tab_\(bp.rawValue)"
                FloatingSidebar.drawRow(
                    into: ctx,
                    id: pid,
                    title: bp.title,
                    symbol: bp.symbol,
                    rect: rowRect,
                    clipPt: listRect,
                    isSelected: active == bp,
                    isHovered: hoveredID == pid,
                    isFocused: focusedID == pid,
                    selectionStyle: .accent,
                    fontSizePt: 12.5,
                    symbolSizePt: 12.5,
                    radiusPt: 8,
                    layer: .baseChrome,
                    zOrder: 80
                )
            }
        }

        // Pinned Sidebar Footer Utilities: Copy CLI + Inspect Overlay
        let footerTopY = sidebarRect.maxY - footerH
        ctx.addRect(
            CGRect(x: sidebarRect.minX + 10, y: footerTopY, width: sidebarRect.width - 20, height: 0.75),
            fill: pal.border,
            layer: .baseChrome
        )
        let utilW = sidebarRect.width - 16
        let copyRect = CGRect(x: sidebarRect.minX + 8, y: footerTopY + 8, width: utilW, height: 28)
        let copyLabel = copiedFlashRemainingSec > 0 ? "Copied CLI!" : "Copy zerokit add"
        let copyFill = copiedFlashRemainingSec > 0 ? pal.good : (hoveredID == "bp_gal_copy_cli" ? pal.surfaceElevated : pal.surfaceSubtle)
        let copyInk = copiedFlashRemainingSec > 0 ? Theme.filledForeground(on: pal.good, increaseContrast: ctx.increaseContrast) : pal.textSecondary
        ctx.addRect(copyRect, radiusPt: ctx.themeRadius(7), fill: copyFill, border: pal.border, borderWidthPt: 0.5, clipPt: sidebarRect, layer: .baseChrome)
        ctx.drawSymbol(copiedFlashRemainingSec > 0 ? "checkmark" : "doc.on.doc", centerXPt: Float(copyRect.minX + 15), centerYPt: Float(copyRect.midY), pointSize: 11, role: .semibold, color: copyInk, clipPt: copyRect, layer: .baseChrome)
        let copyTextY = ctx.centeredTextOriginY(centerYPt: copyRect.midY, role: copiedFlashRemainingSec > 0 ? .semibold : .mono, sizePt: 11, applyTextScale: false)
        ctx.drawText(copyLabel, xPt: Float(copyRect.minX + 27), yPt: copyTextY, role: copiedFlashRemainingSec > 0 ? .semibold : .mono, sizePt: 11, color: copyInk, maxWidthPt: max(20, copyRect.width - 34), clipPt: copyRect, layer: .baseChrome)
        ctx.registerHit(HitRegion(id: "bp_gal_copy_cli", rectPt: copyRect, clipRectPt: sidebarRect, zOrder: 80, role: .button, label: "Copy zerokit add command", isFocused: focusedID == "bp_gal_copy_cli", cursor: .pointingHand))

        let inspRect = CGRect(x: sidebarRect.minX + 8, y: copyRect.maxY + 6, width: utilW, height: 28)
        let inspFill = isInspectorEnabled ? pal.accent : (hoveredID == "bp_gal_inspect" ? pal.surfaceElevated : pal.surfaceSubtle)
        let inspInk = isInspectorEnabled ? Theme.filledForeground(on: pal.accent, increaseContrast: ctx.increaseContrast) : pal.textPrimary
        ctx.addRect(inspRect, radiusPt: ctx.themeRadius(7), fill: inspFill, border: isInspectorEnabled ? .zero : pal.border, borderWidthPt: 0.5, clipPt: sidebarRect, layer: .baseChrome)
        ctx.drawSymbol("viewfinder", centerXPt: Float(inspRect.minX + 15), centerYPt: Float(inspRect.midY), pointSize: 11.5, role: .semibold, color: inspInk, clipPt: inspRect, layer: .baseChrome)
        let inspTextY = ctx.centeredTextOriginY(centerYPt: inspRect.midY, role: .semibold, sizePt: 11.5, applyTextScale: false)
        ctx.drawText("Inspect ⌥⌘I", xPt: Float(inspRect.minX + 27), yPt: inspTextY, role: .semibold, sizePt: 11.5, color: inspInk, maxWidthPt: max(20, inspRect.width - 34), clipPt: inspRect, layer: .baseChrome)
        ctx.registerHit(HitRegion(id: "bp_gal_inspect", rectPt: inspRect, clipRectPt: sidebarRect, zOrder: 80, role: .toggle, label: "Toggle Metal Inspector Overlay", isSelected: isInspectorEnabled, isFocused: focusedID == "bp_gal_inspect", cursor: .pointingHand))

        // Master-Detail Right Stage
        let stageRect = CGRect(
            x: sidebarRect.maxX + 12,
            y: rect.minY + 6,
            width: max(120, rect.maxX - sidebarRect.maxX - 24),
            height: max(120, rect.height - 14)
        )

        switch active {
        case .controls:
            controlsLab?.buildScene(
                ctx: ctx,
                rect: stageRect,
                hoveredID: hoveredID,
                focusedID: focusedID,
                showCaret: showCaret,
                isWindowActive: isWindowActive,
                isSplitWithSwiftUI: isSplitWithSwiftUI
            )
        case .components:
            components.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .materials:
            materials.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .stamps:
            stamps.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID, pointerPt: pointerPt)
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
            splitInspector.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
        case .formControls:
            let cardW = min(460, max(280, stageRect.width))
            let cardRect = CGRect(
                x: stageRect.midX - cardW * 0.5,
                y: stageRect.minY,
                width: cardW,
                height: max(120, stageRect.height)
            )
            formControls.draw(into: ctx, boundsPt: cardRect, hoveredID: hoveredID, focusedID: focusedID)
        case .behaviorsProof:
            behaviorsProof.wrapSkinDraw = { skin, body in
                if skin == .glass {
                    body()
                } else {
                    ctx.withoutStyleTransform(body)
                }
            }
            behaviorsProof.draw(into: ctx, boundsPt: stageRect, hoveredID: hoveredID, focusedID: focusedID)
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
                if active == .controls && bp != .controls {
                    controlsLab?.focusedFieldID = nil
                    controlsLab?.isPopUpMenuOpen = false
                }
                active = bp
                onActiveChanged?()
                return true
            }
        }
        switch active {
        case .controls:
            return controlsLab?.handleAction(id: id) ?? false
        case .components:
            return components.handleAction(id: id)
        case .materials:
            return materials.handleAction(id: id)
        case .stamps:
            return stamps.handleAction(id: id)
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
        case .behaviorsProof:
            return behaviorsProof.handleAction(id: id, modifiers: modifiers)
        case .editor, .nodeGraph, .splitInspector:
            return false
        }
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        switch active {
        case .controls:
            return false
        case .components:
            return components.handlePointerDown(at: pointPt)
        case .materials:
            return materials.handlePointerDown(at: pointPt)
        case .stamps:
            return stamps.handlePointerDown(at: pointPt)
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
        case .behaviorsProof:
            return behaviorsProof.handlePointerDown(at: pointPt)
        }
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        switch active {
        case .controls: break
        case .components: components.handlePointerDrag(to: pointPt)
        case .materials: _ = materials.handlePointerDragged(to: pointPt)
        case .stamps: _ = stamps.handlePointerDragged(to: pointPt)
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
        case .behaviorsProof: behaviorsProof.handlePointerDrag(to: pointPt)
        }
    }

    public func handlePointerUp() {
        switch active {
        case .controls: break
        case .components: components.handlePointerUp()
        case .materials: materials.handlePointerUp()
        case .stamps: stamps.handlePointerUp()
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
        case .behaviorsProof: behaviorsProof.handlePointerUp()
        }
    }

    /// Rolls back the active blueprint's live drag, if any, leaving its focus, selection, and menus alone.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        switch active {
        case .controls: return controlsLab?.cancelLiveDrag() ?? false
        case .components: return components.cancelLiveDrag()
        case .materials: return materials.cancelLiveDrag()
        case .stamps: return stamps.cancelLiveDrag()
        case .settings: return settings.cancelLiveDrag()
        case .kanban: return kanban.cancelLiveDrag()
        case .splitInspector: return splitInspector.cancelLiveDrag()
        case .formControls: return formControls.cancelLiveDrag()
        case .behaviorsProof: return behaviorsProof.cancelLiveDrag()
        case .dataTable: return dataTable.cancelLiveDrag()
        case .nodeGraph: return nodeGraph.selection.isMarqueeActive && nodeGraph.handleKeyDown(KeyEvent(keyCode: 53))
        case .charts, .diffViewer, .terminal, .editor: return false
        }
    }

    public func cancelActiveGestures() {
        controlsLab?.cancelTracking()
        components.handlePointerUp(cancelled: true)
        materials.handlePointerUp(cancelled: true)
        stamps.handlePointerUp(cancelled: true)
        tradingChart.handlePointerUp()
        _ = diffViewer.handlePointerUp()
        dataTable.handlePointerUp(cancelled: true)
        settings.handlePointerUp(cancelled: true)
        kanban.cancelDrag()
        editor.handlePointerUp()
        if nodeGraph.selection.isMarqueeActive {
            _ = nodeGraph.handleKeyDown(KeyEvent(keyCode: 53))
        }
        nodeGraph.handlePointerUp()
        splitInspector.handlePointerUp(cancelled: true)
        formControls.handlePointerUp(cancelled: true)
        behaviorsProof.handlePointerUp(cancelled: true)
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
        if let pt = pointerPt, lastSidebarRect.contains(pt) {
            sidebarScroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
            return
        }
        let ts = ScrollAxisState.activeEventTimestamp ?? ProcessInfo.processInfo.systemUptime
        switch active {
        case .controls:
            controlsLab?.scroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .components:
            components.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .materials, .stamps:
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
                nodeGraph.handleMagnify(factor: factor, atScreenPt: pointerPt ?? CGPoint(x: 560, y: 360))
            } else {
                nodeGraph.camera.pan(byScreenDelta: CGPoint(x: 0, y: CGFloat(-deltaY)))
            }
        case .splitInspector:
            break
        case .formControls:
            formControls.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .behaviorsProof:
            behaviorsProof.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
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
            nodeGraph.handleMagnify(factor: factor, atScreenPt: pointerPt ?? CGPoint(x: 560, y: 360))
        } else if active == .charts {
            tradingChart.handlePinch(magnificationDelta: magnificationDelta, pointerPt: pointerPt)
        }
    }

    @discardableResult
    public func handleSliderStep(actionID: String, delta: Int) -> Bool {
        if active == .controls {
            return controlsLab?.handleSliderStep(actionID: actionID, delta: delta) ?? false
        }
        if active == .components {
            return components.handleSliderStep(id: actionID, delta: delta)
        }
        if active == .materials {
            return materials.handleSliderStep(actionID: actionID, delta: delta)
        }
        if active == .stamps {
            return stamps.handleSliderStep(actionID: actionID, delta: delta)
        }
        if active == .formControls {
            return formControls.handleSliderStep(id: actionID, delta: delta)
        }
        if active == .behaviorsProof {
            return behaviorsProof.handleSliderStep(id: actionID, delta: delta)
        }
        if active == .dataTable {
            return dataTable.handleSliderStep(id: actionID, delta: delta)
        }
        if active == .splitInspector {
            return splitInspector.handleSliderStep(id: actionID, delta: delta)
        }
        return false
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String? = nil) -> Bool {
        // Support Up/Down keyboard navigation across all sidebar items (including scrolled-off rows on short windows)
        // and never leak Return/Space into the active detail blueprint when a sidebar tab/utility button has focus.
        if let fid = focusedID, fid.hasPrefix("bp_gal_") {
            if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 {
                return false
            }
            if fid.hasPrefix("bp_gal_tab_"), event.keyCode == 125 || event.keyCode == 126 {
                let all = ActiveBlueprint.allCases
                if let idx = all.firstIndex(of: active) {
                    let nextIdx = event.keyCode == 125 ? min(all.count - 1, idx + 1) : max(0, idx - 1)
                    if nextIdx != idx {
                        _ = handleAction(id: "bp_gal_tab_\(all[nextIdx].rawValue)")
                        // Scroll sidebar smoothly to keep newly selected item visible
                        let rowApproxY = Float(nextIdx) * 32.0 + 24.0
                        let visH = max(40, sidebarScroll.viewportExtent)
                        if rowApproxY < sidebarScroll.offset {
                            sidebarScroll.snapTo(max(0, rowApproxY - 8))
                        } else if rowApproxY + 32 > sidebarScroll.offset + visH {
                            sidebarScroll.snapTo(min(sidebarScroll.maxOffset, rowApproxY + 40 - visH))
                        }
                        return true
                    }
                }
            }
        }
        switch active {
        case .controls: return controlsLab?.handleKeyDown(event) ?? false
        case .components: return components.handleKeyDown(event, focusedID: focusedID)
        case .materials: return materials.handleKeyDown(event, focusedID: focusedID)
        case .stamps: return stamps.handleKeyDown(event, focusedID: focusedID)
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
        case .dataTable: return dataTable.handleKeyDown(event, focusedID: focusedID)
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
        case .splitInspector: return splitInspector.handleKeyDown(event, focusedID: focusedID)
        case .formControls: return formControls.handleKeyDown(event, focusedID: focusedID)
        case .behaviorsProof: return behaviorsProof.handleKeyDown(event, focusedID: focusedID)
        case .settings: return settings.handleKeyDown(event)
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
        case #selector(ZeroKitCanvasView.undo(_:)), #selector(UndoManager.undo):
            return editor.buffer.canUndo
        case #selector(ZeroKitCanvasView.redo(_:)), #selector(UndoManager.redo):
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
        case #selector(ZeroKitCanvasView.undo(_:)), #selector(UndoManager.undo):
            return editor.undo()
        case #selector(ZeroKitCanvasView.redo(_:)), #selector(UndoManager.redo):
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
