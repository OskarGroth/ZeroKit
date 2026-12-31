import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #12: 100,000-Row Virtualized Multi-Column Data Table.
///
/// Built from ZeroKit's headless `ZeroKitCore` primitives with zero AppKit/UIKit/SwiftUI dependencies:
/// - `ScrollAxisState`: 120 Hz Apple-calibrated trackpad scroll + rubber-band physics
/// - `SelectionModel<String>`: single, ⌘-toggle, ⇧-range & `⌘A` row selection
/// - `CollectionNavigation`: `↑`/`↓`/`Home`/`End`/`PageUp`/`PageDown` by index, never materializing row IDs
/// - `ShortcutRouter`: `⌘A`/`Esc`
/// - `ResizeBehavior`: column edge drag, focusable edges for arrow keys and VoiceOver, double-click to default width, `Esc` rollback
/// - `Theme`: respects `ctx.theme`, `ctx.themeRadius(_:)`, and `Theme.accessibleForeground(on:)`
/// - Sticky glass header, clickable column sort, draggable column-width dividers, live search/status filter,
///   and strictly O(visible rows) GPU rendering across 100,000+ rows.
public final class DataTableVirtualBlueprint {
    public enum Status: String, CaseIterable, Sendable {
        case healthy = "Healthy"
        case degraded = "Degraded"
        case incident = "Incident"
    }

    public enum ColumnKind: String, CaseIterable, Sendable {
        case id = "ID"
        case service = "Service"
        case status = "Status"
        case owner = "Owner"
        case latency = "p95 (ms)"
        case memory = "Mem (MB)"
    }

    public struct Column: Sendable {
        public let kind: ColumnKind
        public var widthPt: CGFloat
        public let minWidthPt: CGFloat
        public let maxWidthPt: CGFloat
        public let defaultWidthPt: CGFloat
        public let isNumeric: Bool

        public init(kind: ColumnKind, widthPt: CGFloat, minWidthPt: CGFloat = 72, maxWidthPt: CGFloat = 440, isNumeric: Bool = false) {
            self.kind = kind
            self.widthPt = widthPt
            self.minWidthPt = minWidthPt
            self.maxWidthPt = maxWidthPt
            self.defaultWidthPt = widthPt
            self.isNumeric = isNumeric
        }
    }

    public struct Row: Sendable {
        public let id: String
        public let numericID: Int
        public let service: String
        public let status: Status
        public let owner: String
        public let latencyMs: Float
        public let memoryMB: Int

        public init(id: String, numericID: Int, service: String, status: Status, owner: String, latencyMs: Float, memoryMB: Int) {
            self.id = id
            self.numericID = numericID
            self.service = service
            self.status = status
            self.owner = owner
            self.latencyMs = latencyMs
            self.memoryMB = memoryMB
        }
    }

    public private(set) var rows: [Row] = []
    public private(set) var filteredIndices: [Int] = []
    public private(set) var columns: [Column]
    public var sortColumn: ColumnKind = .id
    public var sortAscending: Bool = true
    public var statusFilter: Status? = nil {
        didSet {
            if statusFilter != oldValue { rebuildFilteredAndSorted() }
        }
    }
    public var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue { rebuildFilteredAndSorted() }
        }
    }

    public var scrollY = ScrollAxisState()
    public var selection = SelectionModel<String>()
    public let shortcuts = ShortcutRouter()
    public var rowHeightPt: CGFloat = 34
    public private(set) var lastVisibleRowRange: Range<Int> = 0..<0

    private var lastBodyRectPt: CGRect = CGRect(x: 0, y: 84, width: 900, height: 480)
    private var filteredIDToPos: [String: Int] = [:]
    private var dividerRects: [Int: CGRect] = [:]
    private var columnStartXPt: [Int: CGFloat] = [:]
    private var columnResize: (index: Int, behavior: ResizeBehavior)?

    public init(rowCount: Int = 100_000) {
        self.columns = [
            Column(kind: .id, widthPt: 92, minWidthPt: 72, maxWidthPt: 160, isNumeric: true),
            Column(kind: .service, widthPt: 230, minWidthPt: 130, maxWidthPt: 420),
            Column(kind: .status, widthPt: 112, minWidthPt: 90, maxWidthPt: 180),
            Column(kind: .owner, widthPt: 150, minWidthPt: 100, maxWidthPt: 260),
            Column(kind: .latency, widthPt: 108, minWidthPt: 82, maxWidthPt: 180, isNumeric: true),
            Column(kind: .memory, widthPt: 112, minWidthPt: 82, maxWidthPt: 180, isNumeric: true)
        ]
        self.rows = Self.generateSampleRows(count: max(0, rowCount))
        self.filteredIndices = Array(0..<rows.count)
        rebuildFilteredLookup()
        registerDefaultShortcuts()
    }

    private func rebuildFilteredLookup() {
        filteredIDToPos.removeAll(keepingCapacity: true)
        filteredIDToPos.reserveCapacity(filteredIndices.count)
        for (pos, rowIdx) in filteredIndices.enumerated() {
            filteredIDToPos[rows[rowIdx].id] = pos
        }
    }

    public static func generateSampleRows(count: Int) -> [Row] {
        let services = [
            "metal-compositor", "glyph-atlas", "kawase-blur", "sdf-pipeline",
            "scroll-physics", "ax-voiceover", "ime-bridge", "video-420v",
            "edr-tonemap", "compute-wave", "canvas-camera", "snap-engine"
        ]
        let owners = ["Core GPU", "Typography", "Input & IME", "Accessibility", "Platform", "Layout"]
        var out: [Row] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            let st: Status
            switch i % 17 {
            case 0: st = .incident
            case 3, 9: st = .degraded
            default: st = .healthy
            }
            let baseLat: Float = (st == .incident) ? 14.2 : (st == .degraded ? 6.4 : 1.15)
            let jitter = Float((i * 37) % 100) * 0.04
            out.append(Row(
                id: String(format: "ZK-%06d", i + 1),
                numericID: i + 1,
                service: "\(services[i % services.count])-\((i / services.count) % 99 + 1)",
                status: st,
                owner: owners[(i / 3) % owners.count],
                latencyMs: baseLat + jitter,
                memoryMB: 24 + ((i * 19) % 480)
            ))
        }
        return out
    }

    private func registerDefaultShortcuts() {
        shortcuts.register(id: "table.selectAll", title: "Select All Rows", category: "Table", chord: .cmd("a")) { [weak self] in
            self?.selectAllFiltered()
        }
        shortcuts.register(id: "table.clearSelection", title: "Clear Selection", category: "Table", chord: .escape) { [weak self] in
            self?.selection.clearSelection()
        }
    }

    public func toggleSort(column: ColumnKind) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
        rebuildFilteredAndSorted()
    }

    public func selectAllFiltered() {
        let ids = filteredIndices.map { rows[$0].id }
        selection.selectAll(orderedIDs: ids)
    }

    private func rebuildFilteredAndSorted() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var indices: [Int] = []
        indices.reserveCapacity(rows.count)
        for idx in 0..<rows.count {
            let r = rows[idx]
            if let sf = statusFilter, r.status != sf { continue }
            if !q.isEmpty {
                if !r.id.lowercased().contains(q)
                    && !r.service.lowercased().contains(q)
                    && !r.owner.lowercased().contains(q)
                    && !r.status.rawValue.lowercased().contains(q) {
                    continue
                }
            }
            indices.append(idx)
        }

        let asc = sortAscending
        let col = sortColumn
        if !(col == .id && asc) {
            indices.sort { a, b in
                let ra = rows[a]
                let rb = rows[b]
                let ordered: Bool
                switch col {
                case .id:
                    ordered = ra.numericID < rb.numericID
                case .service:
                    ordered = ra.service != rb.service ? (ra.service < rb.service) : (ra.numericID < rb.numericID)
                case .status:
                    ordered = ra.status.rawValue != rb.status.rawValue ? (ra.status.rawValue < rb.status.rawValue) : (ra.numericID < rb.numericID)
                case .owner:
                    ordered = ra.owner != rb.owner ? (ra.owner < rb.owner) : (ra.numericID < rb.numericID)
                case .latency:
                    ordered = ra.latencyMs != rb.latencyMs ? (ra.latencyMs < rb.latencyMs) : (ra.numericID < rb.numericID)
                case .memory:
                    ordered = ra.memoryMB != rb.memoryMB ? (ra.memoryMB < rb.memoryMB) : (ra.numericID < rb.numericID)
                }
                return asc ? ordered : !ordered
            }
        }
        filteredIndices = indices
        lastVisibleRowRange = 0..<0
        rebuildFilteredLookup()
        // Prune any selections or anchors that were filtered out so Shift-range never references hidden rows
        if !selection.isEmpty || selection.anchorID != nil || selection.focusID != nil {
            let surviving = selection.selectedIDs.filter { filteredIDToPos[$0] != nil }
            if surviving.count != selection.selectedIDs.count
                || (selection.anchorID != nil && filteredIDToPos[selection.anchorID!] == nil)
                || (selection.focusID != nil && filteredIDToPos[selection.focusID!] == nil) {
                selection.clearSelection()
                let orderedSurviving = surviving.sorted { (filteredIDToPos[$0] ?? 0) < (filteredIDToPos[$1] ?? 0) }
                for id in orderedSurviving {
                    selection.handleClick(id: id, orderedIDs: orderedSurviving, modifiers: [.command])
                }
            }
        }
        clampScrollOffset()
    }

    private func clampScrollOffset() {
        let contentH = Float(CGFloat(filteredIndices.count) * rowHeightPt) + 8
        let vpH = Float(max(1, lastBodyRectPt.height))
        scrollY.updateExtents(content: contentH, viewport: vpH)
        let maxOff = max(0, contentH - vpH)
        if scrollY.offset > maxOff || scrollY.offset < 0 || scrollY.targetOffset != nil {
            scrollY.snapToTarget(max(0, min(maxOff, scrollY.offset)))
        }
    }

    public func ensureVisible(filteredPosition pos: Int) {
        guard pos >= 0 && pos < filteredIndices.count else { return }
        let contentH = Float(CGFloat(filteredIndices.count) * rowHeightPt) + 8
        let vpH = Float(max(1, lastBodyRectPt.height))
        scrollY.updateExtents(content: contentH, viewport: vpH)
        let top = Float(CGFloat(pos) * rowHeightPt)
        let bottom = top + Float(rowHeightPt)
        if top < scrollY.offset {
            scrollY.snapToTarget(top)
        } else if bottom > scrollY.offset + vpH {
            scrollY.snapToTarget(max(0, bottom - vpH))
        } else if scrollY.targetOffset != nil {
            scrollY.snapToTarget(scrollY.offset)
        }
    }

    @discardableResult
    public func step(dt: Float) -> Bool {
        scrollY.step(dt: dt)
    }

    @discardableResult
    public func handleAction(id: String, modifiers: KeyModifiers = []) -> Bool {
        if id == "dt_filter_all" {
            statusFilter = nil
            return true
        }
        if id.hasPrefix("dt_filter_") {
            let raw = String(id.dropFirst("dt_filter_".count))
            if let st = Status.allCases.first(where: { $0.rawValue.lowercased() == raw }) {
                statusFilter = (statusFilter == st) ? nil : st
                return true
            }
        }
        if id.hasPrefix("dt_sort_") {
            let raw = String(id.dropFirst("dt_sort_".count))
            if let col = ColumnKind.allCases.first(where: { $0.rawValue == raw }) {
                toggleSort(column: col)
                return true
            }
        }
        if id.hasPrefix("dt_row_") {
            let rowID = String(id.dropFirst("dt_row_".count))
            guard let targetPos = filteredIDToPos[rowID] else { return false }
            selection.handleClick(
                index: targetPos, count: filteredIndices.count, modifiers: modifiers,
                idAt: { rows[filteredIndices[$0]].id }, indexOf: { filteredIDToPos[$0] }
            )
            return true
        }
        return false
    }

    /// Hit region of a column's trailing edge: a focusable slider for Tab, the arrow keys, and VoiceOver.
    public static func resizeID(_ kind: ColumnKind) -> String { "dt_resize_\(kind.rawValue)" }

    /// The column whose drawn resize handle has this hit ID.
    private func resizableColumn(id: String?) -> Int? {
        columns.indices.first { Self.resizeID(columns[$0].kind) == id && dividerRects[$0] != nil }
    }

    private func columnLimitPt(forColumn index: Int) -> CGFloat {
        let col = columns[index]
        let visibleWidth = lastBodyRectPt.maxX - (columnStartXPt[index] ?? lastBodyRectPt.minX) - 18
        // The edge is drawn at the full `widthPt`, so a limit below it would make the drag jump.
        return max(col.minWidthPt, col.widthPt, visibleWidth)
    }

    private func resizeBehavior(forColumn index: Int) -> ResizeBehavior {
        let col = columns[index]
        return ResizeBehavior(
            valuePt: col.widthPt, minPt: col.minWidthPt, maxPt: col.maxWidthPt, defaultPt: col.defaultWidthPt,
            limitPt: columnLimitPt(forColumn: index)
        )
    }

    /// VoiceOver increment and decrement on a column's resize handle.
    @discardableResult
    public func handleSliderStep(id: String, delta: Int) -> Bool {
        guard columnResize == nil, let index = resizableColumn(id: id) else { return false }
        var resize = resizeBehavior(forColumn: index)
        resize.stepBy(delta)
        columns[index].widthPt = resize.valuePt
        return true
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint, clickCount: Int = 1) -> Bool {
        for (idx, rect) in dividerRects where rect.contains(pointPt) {
            var resize: ResizeBehavior
            if let live = columnResize, live.index == idx {
                // Continue the live drag on repeated pointer-down, keeping its original rollback width.
                resize = live.behavior
                resize.limitPt = columnLimitPt(forColumn: idx)
            } else {
                cancelLiveDrag()
                resize = resizeBehavior(forColumn: idx)
            }
            _ = resize.handlePointerDown(at: pointPt, handleRect: rect, clickCount: clickCount)
            columns[idx].widthPt = resize.valuePt
            columnResize = resize.isDragging ? (idx, resize) : nil
            return true
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        guard var resize = columnResize else { return }
        resize.behavior.limitPt = columnLimitPt(forColumn: resize.index)
        let changed = resize.behavior.handlePointerDrag(to: pointPt)
        columnResize = resize
        if changed {
            columns[resize.index].widthPt = resize.behavior.valuePt
        }
    }

    /// Ends a column resize; `cancelled` restores the pre-drag width.
    public func handlePointerUp(cancelled: Bool = false) {
        guard var resize = columnResize else { return }
        columnResize = nil
        resize.behavior.handlePointerUp(cancelled: cancelled)
        columns[resize.index].widthPt = resize.behavior.valuePt
    }

    /// Rolls back the live column resize, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard columnResize != nil else { return false }
        handlePointerUp(cancelled: true)
        return true
    }

    /// Pass the host's `focusedID` so Left/Right resize a focused column edge; Escape cancels a live resize either way.
    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String? = nil) -> Bool {
        if var live = columnResize {
            if live.behavior.handleKeyDown(event, isFocused: false).handled {
                columnResize = nil
                columns[live.index].widthPt = live.behavior.valuePt
                return true
            }
        } else if let index = resizableColumn(id: focusedID) {
            var resize = resizeBehavior(forColumn: index)
            if resize.handleKeyDown(event, isFocused: true).handled {
                columns[index].widthPt = resize.valuePt
                return true
            }
        }
        if shortcuts.dispatch(event, activeScopes: ["global"]) != nil {
            return true
        }
        guard let direction = CollectionNavigation.direction(forKeyCode: event.keyCode),
              direction != .left, direction != .right else { return false }
        let count = filteredIndices.count
        let pageRows = max(1, Int(lastBodyRectPt.height / rowHeightPt))
        let extend = event.modifiers.contains(.shift)
        let idAt = { [rows, filteredIndices] (position: Int) in rows[filteredIndices[position]].id }
        let indexOf = { [filteredIDToPos] (id: String) in filteredIDToPos[id] }
        // Without a focused row, PageDown lands one page down and every other key but End on the first row.
        if selection.focusID == nil, direction == .pageDown {
            selection.handleClick(
                index: min(count - 1, pageRows), count: count, modifiers: extend ? .shift : [], idAt: idAt, indexOf: indexOf
            )
        } else {
            selection.moveFocus(
                selection.focusID == nil && direction != .end ? .home : direction,
                count: count, pageRows: pageRows, extendSelection: extend, idAt: idAt, indexOf: indexOf
            )
        }
        guard let position = selection.focusID.flatMap(indexOf) else { return false }
        ensureVisible(filteredPosition: position)
        return true
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String? = nil,
        focusedID: String? = nil
    ) {
        let pal = ctx.palette
        let cornerR = ctx.themeRadius(14)
        ctx.addRect(boundsPt, radiusPt: cornerR, fill: pal.surface, layer: .baseChrome)

        // 1. Top Toolbar (44pt): rounded top corners matching container (zero sharp corner poke-through!) + filter ButtonAtoms
        let toolbarH: CGFloat = 44
        let toolbarRect = CGRect(x: boundsPt.minX, y: boundsPt.minY, width: boundsPt.width, height: toolbarH)
        let topRoundedFill = CGRect(x: boundsPt.minX, y: boundsPt.minY, width: boundsPt.width, height: toolbarH + CGFloat(cornerR))
        ctx.addRect(topRoundedFill, radiusPt: cornerR, fill: pal.surfaceSubtle, clipPt: toolbarRect, layer: .baseChrome)
        ctx.addRect(CGRect(x: toolbarRect.minX, y: toolbarRect.maxY - 0.75, width: toolbarRect.width, height: 0.75), fill: pal.border, clipPt: toolbarRect, layer: .baseChrome)

        let titleText = "Data Table · \(filteredIndices.count.formatted()) rows" + (selection.count > 0 ? " · \(selection.count) selected" : "")
        let titleY = ctx.centeredTextOriginY(text: titleText, centerYPt: toolbarRect.midY, role: .semibold, sizePt: 13, applyTextScale: false)
        ctx.drawText(titleText, xPt: Float(toolbarRect.minX + 16), yPt: titleY, role: .semibold, sizePt: 13, color: pal.textPrimary, maxWidthPt: max(80, toolbarRect.width - 310), clipPt: toolbarRect, layer: .baseChrome)

        let pillSpecs: [(id: String, label: String, active: Bool)] = [
            ("dt_filter_all", "All", statusFilter == nil),
            ("dt_filter_healthy", "Healthy", statusFilter == .healthy),
            ("dt_filter_degraded", "Degraded", statusFilter == .degraded),
            ("dt_filter_incident", "Incident", statusFilter == .incident)
        ]
        var pillX = toolbarRect.maxX - 14
        for spec in pillSpecs.reversed() {
            let labelW = ctx.measureWidth(spec.label, role: .medium, sizePt: 11.5, applyTextScale: true)
            let w: CGFloat = ceil(labelW) + 22
            pillX -= w
            guard pillX >= toolbarRect.minX + 180 else { break }
            let pr = CGRect(x: pillX, y: toolbarRect.minY + 9, width: w, height: 26)
            ButtonAtom.draw(
                into: ctx,
                id: spec.id,
                title: spec.label,
                variant: spec.active ? .primary : .secondary,
                cornerRadiusPt: 12,
                rectPt: pr,
                isHovered: hoveredID == spec.id,
                isPressed: ctx.pressedElementID == spec.id,
                isFocused: focusedID == spec.id,
                isSelected: spec.active,
                fontSizePt: 11.5,
                clipPt: toolbarRect,
                layer: .baseChrome,
                zOrder: 65
            )
            pillX -= 6
        }

        // 2. Sticky Column Header (34pt)
        let headerH: CGFloat = 34
        let headerRect = CGRect(x: boundsPt.minX, y: toolbarRect.maxY, width: boundsPt.width, height: headerH)
        ctx.addRect(headerRect, radiusPt: 0, fill: pal.surfaceElevated, clipPt: boundsPt, layer: .baseChrome)
        ctx.addRect(CGRect(x: headerRect.minX, y: headerRect.maxY - 0.75, width: headerRect.width, height: 0.75), fill: pal.border, clipPt: boundsPt, layer: .baseChrome)
        // Re-stroke rounded outer container border cleanly over top toolbar & header edges
        ctx.addRect(boundsPt, radiusPt: cornerR, fill: .zero, border: pal.border, borderWidthPt: 0.75, layer: .baseChrome)

        let bodyBottomPad: CGFloat = CGFloat(min(8, cornerR * 0.5))
        let bodyRect = CGRect(
            x: boundsPt.minX + 1,
            y: headerRect.maxY,
            width: max(1, boundsPt.width - 2),
            height: max(0, boundsPt.maxY - headerRect.maxY - bodyBottomPad)
        )
        lastBodyRectPt = bodyRect

        dividerRects.removeAll(keepingCapacity: true)
        columnStartXPt.removeAll(keepingCapacity: true)
        var colX = headerRect.minX + 12
        var colFrames: [(minX: CGFloat, width: CGFloat)] = []
        colFrames.reserveCapacity(columns.count)
        for (ci, col) in columns.enumerated() {
            let w = col.widthPt
            columnStartXPt[ci] = colX
            colFrames.append((colX, w))
            let hitW = max(12, min(w - 8, headerRect.maxX - colX - 4))
            if colX < headerRect.maxX - 12 && hitW >= 12 {
                let hr = CGRect(x: colX, y: headerRect.minY + 2, width: hitW, height: headerH - 4)
                let hid = "dt_sort_\(col.kind.rawValue)"
                if hoveredID == hid {
                    ctx.addRect(hr, radiusPt: ctx.themeRadius(6), fill: pal.surfaceSubtle, clipPt: headerRect, layer: .baseChrome)
                }
                let isSort = (sortColumn == col.kind)
                let label = isSort ? "\(col.kind.rawValue) \(sortAscending ? "↑" : "↓")" : col.kind.rawValue
                ctx.drawText(
                    label,
                    xPt: Float(hr.minX + 6),
                    yPt: Float(hr.minY + 8),
                    role: .semibold,
                    sizePt: 11.5,
                    color: isSort ? pal.accent : pal.textSecondary,
                    maxWidthPt: max(12, hr.width - 10),
                    clipPt: hr,
                    layer: .baseChrome
                )
                ctx.registerHit(HitRegion(
                    id: hid,
                    rectPt: hr,
                    clipRectPt: headerRect,
                    zOrder: 60,
                    role: .button,
                    label: "Sort by \(col.kind.rawValue)",
                    value: isSort ? (sortAscending ? "Ascending" : "Descending") : nil,
                    isFocused: focusedID == hid,
                    cursor: .pointingHand
                ))
            }

            // Column resize handle (non-overlapping with sort button)
            let divX = colX + w - 4
            if divX > headerRect.minX + 20 && divX < headerRect.maxX - 6 {
                let divRect = CGRect(x: divX, y: headerRect.minY + 4, width: 7, height: headerH - 8)
                dividerRects[ci] = divRect
                let resizeID = Self.resizeID(col.kind)
                let isFocused = focusedID == resizeID
                let isActive = isFocused || hoveredID == resizeID || columnResize?.index == ci
                ctx.addRect(CGRect(x: divX + 3, y: headerRect.minY + 7, width: 1, height: headerH - 14), radiusPt: 0, fill: isActive ? pal.accent : pal.border, clipPt: headerRect, layer: .baseChrome)
                if isFocused { ctx.drawFocusRing(around: divRect, cornerRadiusPt: 3, clipPt: headerRect, layer: .baseChrome) }
                ctx.registerHit(HitRegion(
                    id: resizeID, rectPt: divRect, clipRectPt: headerRect, zOrder: 61, role: .slider,
                    label: "Resize \(col.kind.rawValue) Column", value: "\(Int(w.rounded())) pt", isFocused: isFocused,
                    cursor: .resizeLeftRight, suppressDefaultFocusRing: true,
                    numericValue: Double(w), numericRange: resizeBehavior(forColumn: ci).numericRange
                ))
            }
            colX += w
        }

        // Refresh active column drag limit against the current frame's geometry.
        if var live = columnResize {
            live.behavior.limitPt = columnLimitPt(forColumn: live.index)
            columnResize = live
        }

        // 3. Virtualized Body (strictly O(visible rows); inset inside rounded frame so rows never poke past bottom corners)
        guard bodyRect.height > 1 else {
            lastVisibleRowRange = 0..<0
            return
        }

        scrollY.updateExtents(
            content: Float(CGFloat(filteredIndices.count) * rowHeightPt) + 8,
            viewport: Float(bodyRect.height)
        )
        let offsetY = CGFloat(scrollY.offset)

        let firstIdx = max(0, Int(floor(offsetY / rowHeightPt)))
        let lastIdx = min(filteredIndices.count, Int(ceil((offsetY + bodyRect.height) / rowHeightPt)) + 1)
        lastVisibleRowRange = firstIdx..<max(firstIdx, lastIdx)

        for pos in lastVisibleRowRange {
            let row = rows[filteredIndices[pos]]
            let y = bodyRect.minY + CGFloat(pos) * rowHeightPt - offsetY
            let r = CGRect(x: bodyRect.minX, y: y, width: bodyRect.width, height: rowHeightPt)
            guard r.maxY > bodyRect.minY && r.minY < bodyRect.maxY else { continue }

            let hitID = "dt_row_\(row.id)"
            let isSel = selection.isSelected(row.id)
            let isHov = (hoveredID == hitID)
            let isFoc = (focusedID == hitID)
            let zebra: SIMD4<Float> = (pos % 2 == 1) ? pal.surfaceSubtle : pal.surface
            let fill = isSel ? pal.accentSoft : (isHov ? pal.surfaceElevated : zebra)
            ctx.addRect(r, radiusPt: 0, fill: fill, clipPt: bodyRect, layer: .baseChrome)
            if isFoc {
                ctx.addRect(r.insetBy(dx: 1, dy: 1), radiusPt: ctx.themeRadius(4), fill: .zero, border: pal.accent, borderWidthPt: 1.5, clipPt: bodyRect, layer: .baseChrome)
            }
            ctx.addRect(CGRect(x: r.minX, y: r.maxY - 0.5, width: r.width, height: 0.5), radiusPt: 0, fill: pal.border, clipPt: bodyRect, layer: .baseChrome)

            let textY = Float(r.minY + (rowHeightPt - 14) * 0.5)
            for (ci, col) in columns.enumerated() {
                let (cx, cw) = colFrames[ci]
                guard cx < bodyRect.maxX - 8 else { break }
                let cellClip = CGRect(x: cx, y: max(bodyRect.minY, r.minY), width: max(0, min(cw - 8, bodyRect.maxX - cx)), height: max(0, min(bodyRect.maxY, r.maxY) - max(bodyRect.minY, r.minY)))
                guard cellClip.width > 4 && cellClip.height > 4 else { continue }

                switch col.kind {
                case .id:
                    ctx.drawText(row.id, xPt: Float(cx + 6), yPt: textY, role: .mono, sizePt: 11.5, color: pal.textMuted, maxWidthPt: cw - 12, clipPt: cellClip, layer: .baseChrome)
                case .service:
                    ctx.drawText(row.service, xPt: Float(cx + 6), yPt: textY, role: .medium, sizePt: 12.5, color: pal.textPrimary, maxWidthPt: cw - 12, clipPt: cellClip, layer: .baseChrome)
                case .status:
                    let badgeColor: SIMD4<Float> = (row.status == .healthy) ? pal.good : (row.status == .degraded ? pal.warn : pal.danger)
                    let dotR = CGRect(x: cx + 6, y: r.midY - 3.5, width: 7, height: 7)
                    ctx.addRect(dotR, radiusPt: 3.5, fill: badgeColor, clipPt: cellClip, layer: .baseChrome)
                    ctx.drawText(row.status.rawValue, xPt: Float(cx + 18), yPt: textY, role: .medium, sizePt: 12, color: pal.textSecondary, maxWidthPt: cw - 22, clipPt: cellClip, layer: .baseChrome)
                case .owner:
                    ctx.drawText(row.owner, xPt: Float(cx + 6), yPt: textY, role: .regular, sizePt: 12, color: pal.textSecondary, maxWidthPt: cw - 12, clipPt: cellClip, layer: .baseChrome)
                case .latency:
                    let latStr = String(format: "%.2f", row.latencyMs)
                    ctx.drawText(latStr, xPt: Float(cx + 6), yPt: textY, role: .mono, sizePt: 12, color: row.latencyMs > 8.33 ? pal.danger : pal.textPrimary, maxWidthPt: cw - 12, clipPt: cellClip, layer: .baseChrome)
                case .memory:
                    ctx.drawText("\(row.memoryMB) MB", xPt: Float(cx + 6), yPt: textY, role: .mono, sizePt: 12, color: pal.textSecondary, maxWidthPt: cw - 12, clipPt: cellClip, layer: .baseChrome)
                }
            }

            // Clamp hit rect strictly to visible bodyRect so scrolled rows never overlap header/outside chrome
            let visibleHitRect = r.intersection(bodyRect)
            if visibleHitRect.height >= 4 {
                ctx.registerHit(HitRegion(
                    id: hitID,
                    rectPt: visibleHitRect,
                    clipRectPt: bodyRect,
                    zOrder: 30,
                    role: .row,
                    label: "\(row.id) \(row.service)",
                    value: "\(row.status.rawValue), \(String(format: "%.2f", row.latencyMs)) ms",
                    isSelected: isSel,
                    isFocused: isFoc,
                    cursor: .pointingHand
                ))
            }
        }
    }
}
