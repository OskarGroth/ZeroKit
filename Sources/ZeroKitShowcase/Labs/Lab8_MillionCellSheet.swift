import AppKit
import Foundation
import Metal
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import ZeroKitMac
import simd

/// Lab 8 — The Million-Cell Spreadsheet (`1024 × 1024 = 1,048,576` Editable Cells)
///
/// Destroys `NSTableView` + SwiftUI `Table` + synchronized `NSScrollView`s:
/// - Renders all 1,048,576 cells on ONE Metal surface.
/// - Zoomed out (`overview`): displays a vibrant 1024×1024 GPU heatmap portrait of all 1M live values.
/// - Pinch / click `Dive to Cells`: zooms smoothly at 120Hz into crisp editable cells with frozen
///   headers (`A..AMJ` & `1..1024`), live formula bar (`=SUM(...)`), and pure-Metal `TextEditorState` editing.
/// - Editing a cell updates dependent formulas AND the 1M-cell overview texture in real time!
@MainActor
public final class MillionCellSheetLab {
    public let rows = 1024
    public let cols = 1024
    public var totalCells: Int { rows * cols }

    public var zoomSpring = Spring1D.apple(response: 0.42, dampingFraction: 0.86, initial: 0.0) // Start in 1M Overview so click/pinch dives into live editable cells!
    public var scrollX = ScrollAxisState()
    public var scrollY = ScrollAxisState()

    public var selectedRow: Int = 1
    public var selectedCol: Int = 2
    public var isEditingCell: Bool = false
    public var formulaEditor = TextEditorState(text: "0.84")
    public var activeFormulaContext: ActiveTextInputContext?

    /// Sparse user numeric edits and formula strings over the 1,048,576 procedural cells.
    public var overrides: [UInt64: Double] = [:] {
        didSet {
            formulaResultCache.removeAll(keepingCapacity: true)
            overviewDirty = true
        }
    }
    public var formulaOverrides: [UInt64: String] = [:] {
        didSet {
            formulaResultCache.removeAll(keepingCapacity: true)
            overviewDirty = true
        }
    }
    private var formulaResultCache: [UInt64: CellEvaluation] = [:]
    public static let maxFormulaTraversalSteps: Int = 16_384
    public static let maxFormulaDepth: Int = 64
    private var overviewTex: MTLTexture?
    private var overviewPixels: [UInt8] = []
    private var overviewDirty = true
    public private(set) var gridRectPt: CGRect = .zero
    public private(set) var lastOverviewRectPt: CGRect = .zero
    private var lastCellW: Float = 86
    private var lastCellH: Float = 26

    private let baseCellW: Float = 86
    private let baseCellH: Float = 26
    private let rowHeaderW: Float = 56
    private let colHeaderH: Float = 28

    public init() {
        scrollX.snapTo(0)
        scrollY.snapTo(0)
        syncFormulaEditor()
    }

    private func cellKey(_ r: Int, _ c: Int) -> UInt64 {
        (UInt64(r) << 20) | UInt64(c)
    }

    public static func columnName(_ col: Int) -> String {
        var n = col + 1
        var out = ""
        while n > 0 {
            let rem = (n - 1) % 26
            out = String(UnicodeScalar(65 + rem)!) + out
            n = (n - 1) / 26
        }
        return out
    }

    /// Parses a spreadsheet cell address like `A1` or `AMJ1024` into zero-based `(row, col)`.
    /// Uses overflow-safe bounded parsing so arbitrarily long malformed formulas (e.g. `=AAAAAAAAAAAAAA1`) never trap.
    public static func parseCellRef(_ raw: String) -> (row: Int, col: Int)? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var col = 0
        var letters = 0
        var idx = s.startIndex
        while idx < s.endIndex, let ascii = s[idx].asciiValue, ascii >= 65 && ascii <= 90 {
            letters += 1
            // Max valid column is AMJ (1024 -> 3 letters); reject anything longer before multiplying
            guard letters <= 4 else { return nil }
            let (mul, ov1) = col.multipliedReportingOverflow(by: 26)
            let (sum, ov2) = mul.addingReportingOverflow(Int(ascii - 64))
            guard !ov1 && !ov2 && sum <= 1024 else { return nil }
            col = sum
            idx = s.index(after: idx)
        }
        guard col >= 1 && col <= 1024, idx < s.endIndex else { return nil }
        let rowSlice = s[idx...]
        guard rowSlice.count <= 6, let row1 = Int(rowSlice), row1 >= 1 && row1 <= 1024 else { return nil }
        return (row1 - 1, col - 1)
    }

    /// Result of evaluating a spreadsheet cell formula with memoization, cycle detection, and bounded work budget.
    public enum CellEvaluation: Equatable, Sendable {
        case value(Double)
        case cycleError
        case budgetExceeded
    }

    private struct EvalState {
        var visiting = Set<UInt64>()
        var memo: [UInt64: CellEvaluation] = [:]
        var remainingSteps: Int
        let maxDepth: Int

        init(budget: Int = 16_384, maxDepth: Int = 64) {
            self.remainingSteps = budget
            self.maxDepth = maxDepth
        }
    }

    /// Evaluates any of the 1,048,576 cells with viewport-independent per-cell traversal budget,
    /// per-evaluation DAG memoization, explicit cycle propagation, and edit-invalidated caching.
    public func evaluateCell(row: Int, col: Int) -> CellEvaluation {
        let key = cellKey(row, col)
        let isUserFormula = (formulaOverrides[key] != nil)
        let isBuiltInFormula = (row == 1 && col >= 1 && col <= 12 && overrides[key] == nil)
        // Ordinary numeric cells NEVER consume formula budget and are always O(1) readable.
        guard isUserFormula || isBuiltInFormula else {
            return .value(rawCellValue(row: row, col: col))
        }
        if let cached = formulaResultCache[key] {
            return cached
        }
        var state = EvalState(budget: Self.maxFormulaTraversalSteps, maxDepth: Self.maxFormulaDepth)
        let result = evalCell(row: row, col: col, depth: 0, state: &state)
        formulaResultCache[key] = result
        return result
    }

    /// Evaluates any of the 1,048,576 cells into a numeric display value (`0` on cycle or budget overflow).
    public func cellValue(row: Int, col: Int) -> Double {
        if case .value(let v) = evaluateCell(row: row, col: col) { return v }
        return 0
    }

    private func evalCell(row: Int, col: Int, depth: Int, state: inout EvalState) -> CellEvaluation {
        let key = cellKey(row, col)
        if let cached = state.memo[key] { return cached }
        guard state.remainingSteps > 0 else { return .budgetExceeded }
        state.remainingSteps -= 1

        if let expr = formulaOverrides[key] {
            if state.visiting.contains(key) { return .cycleError }
            if depth >= state.maxDepth { return .budgetExceeded }
            state.visiting.insert(key)
            defer { state.visiting.remove(key) }
            let result = evaluateFormula(expr, depth: depth + 1, state: &state)
            if result != .budgetExceeded {
                state.memo[key] = result
            }
            return result
        }
        if row == 1 && col >= 1 && col <= 12 && overrides[key] == nil {
            if state.visiting.contains(key) { return .cycleError }
            if depth >= state.maxDepth { return .budgetExceeded }
            state.visiting.insert(key)
            defer { state.visiting.remove(key) }
            // Built-in live formula row: =SUM(col[2..8])
            var sum = 0.0
            for r in 2...8 {
                switch evalCell(row: r, col: col, depth: depth + 1, state: &state) {
                case .value(let v): sum += v
                case .cycleError:
                    state.memo[key] = .cycleError
                    return .cycleError
                case .budgetExceeded:
                    return .budgetExceeded
                }
            }
            let res = CellEvaluation.value(sum)
            state.memo[key] = res
            return res
        }
        return .value(rawCellValue(row: row, col: col))
    }

    private func evaluateFormula(_ raw: String, depth: Int, state: inout EvalState) -> CellEvaluation {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard s.hasPrefix("=") else { return .value(Double(s) ?? 0) }
        let body = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        if body.hasPrefix("SUM(") && body.hasSuffix(")") {
            let inner = String(body.dropFirst(4).dropLast())
            let parts = inner.split(separator: ":")
            if parts.count == 2,
               let a = Self.parseCellRef(String(parts[0])),
               let b = Self.parseCellRef(String(parts[1])) {
                let rLo = max(0, min(rows - 1, min(a.row, b.row)))
                let rHi = max(0, min(rows - 1, max(a.row, b.row)))
                let cLo = max(0, min(cols - 1, min(a.col, b.col)))
                let cHi = max(0, min(cols - 1, max(a.col, b.col)))
                // Cap range scan to 4096 cells to guarantee instant UI response
                guard (rHi - rLo + 1) * (cHi - cLo + 1) <= 4096 else { return .budgetExceeded }
                var sum = 0.0
                for r in rLo...rHi {
                    for c in cLo...cHi {
                        switch evalCell(row: r, col: c, depth: depth, state: &state) {
                        case .value(let v): sum += v
                        case .cycleError: return .cycleError
                        case .budgetExceeded: return .budgetExceeded
                        }
                    }
                }
                return .value(sum)
            }
        }
        // Simple binary expression: =A1+B1, =C3*2.5, etc.
        for op in ["+", "-", "*", "/"] {
            if let range = body.range(of: op) {
                let lhsRes = resolveTerm(String(body[..<range.lowerBound]), depth: depth, state: &state)
                guard case .value(let lhs) = lhsRes else { return lhsRes }
                let rhsRes = resolveTerm(String(body[range.upperBound...]), depth: depth, state: &state)
                guard case .value(let rhs) = rhsRes else { return rhsRes }
                switch op {
                case "+": return .value(lhs + rhs)
                case "-": return .value(lhs - rhs)
                case "*": return .value(lhs * rhs)
                case "/": return .value(abs(rhs) > 1e-9 ? lhs / rhs : 0)
                default: break
                }
            }
        }
        return resolveTerm(body, depth: depth, state: &state)
    }

    private func resolveTerm(_ term: String, depth: Int, state: inout EvalState) -> CellEvaluation {
        let t = term.trimmingCharacters(in: .whitespaces)
        if let d = Double(t) { return .value(d) }
        if let ref = Self.parseCellRef(t), ref.row < rows, ref.col < cols {
            return evalCell(row: ref.row, col: ref.col, depth: depth, state: &state)
        }
        return .value(0)
    }

    private func rawCellValue(row: Int, col: Int) -> Double {
        if let ov = overrides[cellKey(row, col)] { return ov }
        // Structured 1,024 x 1,024 telemetry / financial matrix:
        // 8 horizontal sectors (128 rows each) x 8 time epochs (128 cols each) with realistic correlated bands & hotspots.
        let sector = row / 128
        let localR = row % 128
        let epoch = col / 128
        let localC = col % 128
        // Crisp 1px dark interior sector/epoch dividers (skip row 0 and col 0 so Column A / Row 1 have real data!)
        if (row > 0 && localR == 0) || (col > 0 && localC == 0) { return 0.03 }

        let u = Double(col) / Double(cols)
        let v = Double(row) / Double(rows)
        let sectorBase = [0.16, 0.28, 0.20, 0.38, 0.24, 0.44, 0.18, 0.32][sector & 7]
        let epochTrend = 0.5 + 0.5 * sin(u * 6.2831853 * Double(1 + (sector % 3)) + Double(sector) * 1.15)
        let rowProfile = 0.5 + 0.5 * sin(Double(localR) / 128.0 * 3.14159265 + Double(epoch) * 0.45)

        // Realistic localized high-load / anomaly clusters across different (sector, epoch) quadrants
        let h1 = exp(-((u - 0.22) * (u - 0.22) / 0.008 + (v - 0.31) * (v - 0.31) / 0.005)) * 0.68
        let h2 = exp(-((u - 0.63) * (u - 0.63) / 0.012 + (v - 0.56) * (v - 0.56) / 0.006)) * 0.74
        let h3 = exp(-((u - 0.81) * (u - 0.81) / 0.007 + (v - 0.22) * (v - 0.22) / 0.004)) * 0.62
        let h4 = exp(-((u - 0.41) * (u - 0.41) / 0.010 + (v - 0.79) * (v - 0.79) / 0.007)) * 0.66

        // Subtle deterministic cell-level micro-variance (hash)
        let h = UInt64(row &* 2654435761 ^ col &* 2246822519) & 0xFF
        let jitter = (Double(h) / 255.0 - 0.5) * 0.06

        let val = min(0.995, max(0.02, sectorBase * (0.55 + 0.45 * rowProfile) + 0.20 * epochTrend * rowProfile + h1 + h2 + h3 + h4 + jitter))
        return (val * 1000.0).rounded() / 1000.0
    }

    public func isFormulaCell(row: Int, col: Int) -> Bool {
        if formulaOverrides[cellKey(row, col)] != nil { return true }
        return row == 1 && col >= 1 && col <= 12 && overrides[cellKey(row, col)] == nil
    }

    public func cellFormulaString(row: Int, col: Int) -> String {
        if let f = formulaOverrides[cellKey(row, col)] { return f }
        if row == 1 && col >= 1 && col <= 12 && overrides[cellKey(row, col)] == nil {
            let cn = Self.columnName(col)
            return "=SUM(\(cn)3:\(cn)9)"
        }
        return String(format: "%.3f", cellValue(row: row, col: col))
    }

    private func heatColor(_ v: Double, isLight: Bool) -> SIMD4<Float> {
        let t = Float(max(0, min(1, v)))
        // Clean institutional Nordic telemetry ramp: deep obsidian-navy -> slate cobalt -> arctic teal -> crisp emerald -> warm gold
        if t < 0.30 {
            let k = t / 0.30
            return SIMD4<Float>(0.04 + 0.04 * k, 0.06 + 0.12 * k, 0.12 + 0.22 * k, 1.0)
        } else if t < 0.65 {
            let k = (t - 0.30) / 0.35
            return SIMD4<Float>(0.08 + 0.06 * k, 0.18 + 0.38 * k, 0.34 + 0.26 * k, 1.0)
        } else {
            let k = (t - 0.65) / 0.35
            return SIMD4<Float>(0.14 + 0.76 * k, 0.56 + 0.26 * k, 0.60 - 0.32 * k, 1.0)
        }
    }

    private func ensureOverviewTexture(device: MTLDevice) -> MTLTexture? {
        // True 1024×1024 texture (1 pixel per live cell!) so editing ANY cell immediately updates the 1M overview.
        if overviewTex == nil {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: cols, height: rows, mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = device.zkCPUAccessibleTextureStorageMode
            overviewTex = device.makeTexture(descriptor: desc)
            overviewPixels = [UInt8](repeating: 255, count: cols * rows * 4)
            overviewDirty = true
        }
        guard let tex = overviewTex else { return nil }
        if overviewDirty {
            overviewDirty = false
            for r in 0..<rows {
                for c in 0..<cols {
                    let evalRes = evaluateCell(row: r, col: c)
                    let colRGBA: SIMD4<Float>
                    switch evalRes {
                    case .value(let raw):
                        let norm = isFormulaCell(row: r, col: c) ? min(1.0, raw / 6.0) : raw
                        colRGBA = heatColor(norm, isLight: false)
                    case .cycleError, .budgetExceeded:
                        colRGBA = SIMD4<Float>(0.95, 0.25, 0.32, 1.0)
                    }
                    let off = (r * cols + c) * 4
                    overviewPixels[off] = UInt8(clamping: Int(colRGBA.z * 255))
                    overviewPixels[off + 1] = UInt8(clamping: Int(colRGBA.y * 255))
                    overviewPixels[off + 2] = UInt8(clamping: Int(colRGBA.x * 255))
                    overviewPixels[off + 3] = 255
                }
            }
            tex.replace(region: MTLRegionMake2D(0, 0, cols, rows), mipmapLevel: 0, withBytes: overviewPixels, bytesPerRow: cols * 4)
        }
        return tex
    }

    public func syncFormulaEditor() {
        formulaEditor.setText(cellFormulaString(row: selectedRow, col: selectedCol))
    }

    public func commitFormulaEdit() {
        let trimmed = formulaEditor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = cellKey(selectedRow, selectedCol)
        if trimmed.hasPrefix("=") {
            formulaOverrides[key] = trimmed
            overrides.removeValue(forKey: key)
            overviewDirty = true
        } else if let num = Double(trimmed) {
            overrides[key] = num
            formulaOverrides.removeValue(forKey: key)
            overviewDirty = true
        }
        isEditingCell = false
    }

    public func step(dt: Float) -> Bool {
        var active = false
        if zoomSpring.step(dt: dt) { active = true }
        if scrollX.step(dt: dt) { active = true }
        if scrollY.step(dt: dt) { active = true }
        return active
    }

    public func buildScene(ctx: RenderContext, rect: CGRect, hoveredID: String?, pointerPt: CGPoint?, showCaret: Bool = true, device: MTLDevice?) {
        activeFormulaContext = nil
        let pad: CGFloat = 18
        let bar = CGRect(x: rect.minX + pad, y: rect.minY + 4, width: rect.width - pad * 2, height: 38)

        let zoomT = max(0, min(1, zoomSpring.position))

        // Formula bar (shown cleanly when zoomed into cells; overview stays calm and focused on the 1M matrix!)
        let cellAddr = "\(Self.columnName(selectedCol))\(selectedRow + 1)"
        ctx.badge(text: "1,048,576 CELLS", xPt: Float(bar.minX), yPt: Float(bar.minY + 7), color: ctx.palette.good, fontSizePt: 10.5)
        if zoomT > 0.35 || isEditingCell {
            ctx.badge(text: cellAddr, xPt: Float(bar.minX + 116), yPt: Float(bar.minY + 7), color: ctx.palette.accent, fontSizePt: 11)
            let formulaW = max(120, bar.width - 520)
            let formulaRect = CGRect(x: bar.minX + 178, y: bar.minY + 3, width: formulaW, height: 32)
            let fLayout = ctx.textEditor(
                id: "lab8_formula_bar",
                rect: formulaRect,
                state: formulaEditor,
                placeholder: "Enter numeric value and press Return…",
                role: .monoMedium,
                fontSizePt: 12,
                multiline: false,
                isFocused: isEditingCell,
                axRole: .textField,
                showSolidCaret: showCaret,
                zOrder: 40
            )
            if isEditingCell {
                activeFormulaContext = ActiveTextInputContext(id: "lab8_formula_bar", rectPt: formulaRect, layout: fLayout, multiline: false)
            }
        } else {
            ctx.drawText("1,024 × 1,024 live matrix · Click any point to zoom into cells", xPt: Float(bar.minX + 122), yPt: Float(bar.minY + 11), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: max(80, bar.width - 470))
        }

        let overviewBtn = CGRect(x: bar.maxX - 332, y: bar.minY + 4, width: 112, height: 30)
        let cellsBtn = CGRect(x: bar.maxX - 214, y: bar.minY + 4, width: 106, height: 30)
        let jumpBtn = CGRect(x: bar.maxX - 102, y: bar.minY + 4, width: 102, height: 30)
        ctx.eraButton(id: "lab8_zoom_overview", rect: overviewBtn, label: "1M Overview", symbol: "square.grid.4x3.fill", style: zoomSpring.target < 0.5 ? .primary : .subtle, isSelected: zoomSpring.target < 0.5, isHovered: hoveredID == "lab8_zoom_overview", fontSizePt: 11, radiusPt: 15, zOrder: 40)
        ctx.eraButton(id: "lab8_zoom_cells", rect: cellsBtn, label: "Dive to Cells", symbol: "tablecells", style: zoomSpring.target >= 0.5 ? .primary : .subtle, isSelected: zoomSpring.target >= 0.5, isHovered: hoveredID == "lab8_zoom_cells", fontSizePt: 11, radiusPt: 15, zOrder: 40)
        ctx.eraButton(id: "lab8_jump_center", rect: jumpBtn, label: "Center (512)", style: .subtle, isHovered: hoveredID == "lab8_jump_center", fontSizePt: 11, radiusPt: 15, zOrder: 40)

        let sheetRect = CGRect(x: rect.minX + pad, y: bar.maxY + 10, width: rect.width - pad * 2, height: max(160, rect.maxY - bar.maxY - 18))
        gridRectPt = sheetRect
        ctx.recordNamedRect("lab8_sheet", rectPt: sheetRect)
        ctx.registerScrollZone(id: "lab8_hscroll", rectPt: sheetRect, isHorizontal: true)

        // Reserve 18pt along bottom and right edges for scrollbars so thumbs & hit regions NEVER overlap cell clicks!
        let sbMargin: CGFloat = 18
        let bodyRect = CGRect(
            x: sheetRect.minX + CGFloat(rowHeaderW),
            y: sheetRect.minY + CGFloat(colHeaderH),
            width: max(80, sheetRect.width - CGFloat(rowHeaderW) - sbMargin),
            height: max(80, sheetRect.height - CGFloat(colHeaderH) - sbMargin)
        )
        scrollX.updateExtents(content: Float(cols) * baseCellW, viewport: Float(bodyRect.width))
        scrollY.updateExtents(content: Float(rows) * baseCellH, viewport: Float(bodyRect.height))

        ctx.addRect(sheetRect, radiusPt: 14, fill: ctx.palette.surface, border: ctx.palette.borderStrong, borderWidthPt: 0.75)

        // SINGLE CONTINUOUS PIXEL-LOCKED CAMERA ZOOM (0.0 = 1,024×1,024 overview -> 1.0 = live 86×26 cells!)
        // Every pixel of the live 1,024×1,024 heatmap texture expands geometrically 1:1 into its exact cell rect!
        let axisLeft: CGFloat = 54
        let axisTop: CGFloat = 34
        let legendRight: CGFloat = 96
        let footerH: CGFloat = 40
        let ovFrameRect = CGRect(
            x: sheetRect.minX + axisLeft,
            y: sheetRect.minY + axisTop,
            width: max(140, sheetRect.width - axisLeft - legendRight - 24),
            height: max(140, sheetRect.height - axisTop - footerH - 16)
        )
        // Smoothly morph the viewport frame from framed overview box (z=0) to exact cell bodyRect (z=1)
        let frameT = CGFloat(min(1.0, max(0.0, zoomT * 1.4)))
        let smoothFrameT = frameT * frameT * (3.0 - 2.0 * frameT)
        let viewRect = CGRect(
            x: ovFrameRect.minX + (bodyRect.minX - ovFrameRect.minX) * smoothFrameT,
            y: ovFrameRect.minY + (bodyRect.minY - ovFrameRect.minY) * smoothFrameT,
            width: ovFrameRect.width + (bodyRect.width - ovFrameRect.width) * smoothFrameT,
            height: ovFrameRect.height + (bodyRect.height - ovFrameRect.height) * smoothFrameT
        )
        lastOverviewRectPt = ovFrameRect

        // True exponential cell scale: at z=0 all 1,024 cols×rows fit viewRect; at z=1 cells are exact 86×26pt!
        let minCellW = max(0.2, Float(ovFrameRect.width) / Float(cols))
        let minCellH = max(0.2, Float(ovFrameRect.height) / Float(rows))
        let cellW = minCellW * powf(baseCellW / minCellW, zoomT)
        let cellH = minCellH * powf(baseCellH / minCellH, zoomT)
        lastCellW = cellW
        lastCellH = cellH

        // Continuous camera anchored on the exact target cell at the center of the full-scale viewport!
        let focusColF = (scrollX.offset + Float(bodyRect.width) * 0.5) / baseCellW
        let focusRowF = (scrollY.offset + Float(bodyRect.height) * 0.5) / baseCellH
        let totalW = Float(cols) * cellW
        let totalH = Float(rows) * cellH
        let camX = max(0, min(max(0, totalW - Float(viewRect.width)), focusColF * cellW - Float(viewRect.width) * 0.5))
        let camY = max(0, min(max(0, totalH - Float(viewRect.height)), focusRowF * cellH - Float(viewRect.height) * 0.5))

        // 1. Live 1,024×1,024 heatmap texture sampled at the EXACT camera UV sub-rectangle!
        //    Fades smoothly out ONLY once cells are large enough (> 54pt) to hand off 1:1 into exact cell fills!
        let ovAlpha = zoomT < 0.80 ? 1.0 : max(0.0, 1.0 - (zoomT - 0.80) / 0.18)
        if ovAlpha > 0.01, let dev = device, let tex = ensureOverviewTexture(device: dev) {
            let u0 = max(0, min(1, camX / max(1, totalW)))
            let u1 = max(u0 + 0.0001, min(1, (camX + Float(viewRect.width)) / max(1, totalW)))
            let v0 = max(0, min(1, camY / max(1, totalH)))
            let v1 = max(v0 + 0.0001, min(1, (camY + Float(viewRect.height)) / max(1, totalH)))
            ctx.addCard(
                viewRect,
                radiusPt: zoomT < 0.25 ? 10 : 4,
                border: ctx.palette.borderStrong,
                borderWidthPt: zoomT < 0.25 ? 1.0 : 0.5,
                shadowStrength: zoomT < 0.25 ? 0.55 : 0.0,
                rgbaTexture: tex,
                uvRectOverride: SIMD4<Float>(u0, v0, u1, v1),
                opacity: ovAlpha,
                clipPt: sheetRect,
                layer: .cards
            )

            if zoomT < 0.22 {
                let chromeAlpha = max(0, 1.0 - zoomT / 0.22)
                let colIndices = [0, 255, 511, 767, 1023]
                for cIdx in colIndices {
                    let lbl = "\(Self.columnName(cIdx)) (\(cIdx + 1))"
                    let frac = CGFloat(cIdx) / CGFloat(cols - 1)
                    let tx = ovFrameRect.minX + ovFrameRect.width * frac
                    let w = Float(ctx.atlas.measureWidth(text: lbl, role: .mono, sizePt: 10.5))
                    let clampedX = Float(min(ovFrameRect.maxX - CGFloat(w), max(ovFrameRect.minX, tx - CGFloat(w * 0.5))))
                    ctx.drawText(lbl, xPt: clampedX, yPt: Float(ovFrameRect.minY - 20), role: .mono, sizePt: 10.5, color: ctx.palette.textSecondary, opacity: chromeAlpha, clipPt: sheetRect, layer: .cardOverlays)
                }
                let rowTicks: [(Int, String)] = [(0, "1"), (255, "256"), (511, "512"), (767, "768"), (1023, "1024")]
                for (rIdx, lbl) in rowTicks {
                    let frac = CGFloat(rIdx) / CGFloat(rows - 1)
                    let ty = ovFrameRect.minY + ovFrameRect.height * frac
                    ctx.drawText(lbl, xPt: Float(sheetRect.minX + 12), yPt: Float(min(ovFrameRect.maxY - 13, max(ovFrameRect.minY, ty - 6))), role: .mono, sizePt: 10, color: ctx.palette.textSecondary, opacity: chromeAlpha, clipPt: sheetRect, layer: .cardOverlays)
                }

                // Glowing white "Current Viewport" minimap finder showing exactly where your spreadsheet window sits inside 1,048,576 cells!
                let visCols = min(Float(cols), Float(bodyRect.width) / baseCellW)
                let visRows = min(Float(rows), Float(bodyRect.height) / baseCellH)
                let vpX = ovFrameRect.minX + CGFloat(scrollX.offset / (Float(cols) * baseCellW)) * ovFrameRect.width
                let vpY = ovFrameRect.minY + CGFloat(scrollY.offset / (Float(rows) * baseCellH)) * ovFrameRect.height
                let vpW = max(14, CGFloat(visCols / Float(cols)) * ovFrameRect.width)
                let vpH = max(10, CGFloat(visRows / Float(rows)) * ovFrameRect.height)
                let vpBox = CGRect(x: min(ovFrameRect.maxX - vpW, max(ovFrameRect.minX, vpX)), y: min(ovFrameRect.maxY - vpH, max(ovFrameRect.minY, vpY)), width: vpW, height: vpH)
                ctx.addRect(vpBox, radiusPt: 2, fill: SIMD4<Float>(1, 1, 1, 0.14), border: SIMD4<Float>(1, 1, 1, 0.95), borderWidthPt: 1.5, opacity: chromeAlpha, clipPt: ovFrameRect, layer: .cardOverlays)

                // Color scale legend on the right margin
                let legX = ovFrameRect.maxX + 18
                let legH = min(220, ovFrameRect.height - 20)
                let legY = ovFrameRect.midY - legH * 0.5
                ctx.drawText("1.00", xPt: Float(legX + 16), yPt: Float(legY - 2), role: .mono, sizePt: 10, color: ctx.palette.textSecondary, opacity: chromeAlpha, clipPt: sheetRect, layer: .cardOverlays)
                ctx.drawText("0.50", xPt: Float(legX + 16), yPt: Float(legY + legH * 0.5 - 6), role: .mono, sizePt: 10, color: ctx.palette.textMuted, opacity: chromeAlpha, clipPt: sheetRect, layer: .cardOverlays)
                ctx.drawText("0.00", xPt: Float(legX + 16), yPt: Float(legY + legH - 10), role: .mono, sizePt: 10, color: ctx.palette.textSecondary, opacity: chromeAlpha, clipPt: sheetRect, layer: .cardOverlays)
                let steps = 16
                let segH = legH / CGFloat(steps)
                for i in 0..<steps {
                    let v = 1.0 - Double(i) / Double(steps - 1)
                    ctx.addRect(CGRect(x: legX, y: legY + CGFloat(i) * segH, width: 10, height: segH + 0.5), fill: heatColor(v, isLight: ctx.palette.isLight), opacity: chromeAlpha, clipPt: sheetRect, layer: .cardOverlays)
                }

                // Live hover crosshair + real cell inspector pill over the 1,048,576 live pixels!
                if let pt = pointerPt, ovFrameRect.contains(pt) {
                    let fx = max(0, min(0.9999, Double((pt.x - ovFrameRect.minX) / max(1, ovFrameRect.width))))
                    let fy = max(0, min(0.9999, Double((pt.y - ovFrameRect.minY) / max(1, ovFrameRect.height))))
                    let hc = Int(fx * Double(cols))
                    let hr = Int(fy * Double(rows))
                    let hv = cellValue(row: hr, col: hc)
                    ctx.addRect(CGRect(x: pt.x, y: ovFrameRect.minY, width: 1, height: ovFrameRect.height), fill: SIMD4<Float>(1, 1, 1, 0.32), clipPt: ovFrameRect, layer: .cardOverlays)
                    ctx.addRect(CGRect(x: ovFrameRect.minX, y: pt.y, width: ovFrameRect.width, height: 1), fill: SIMD4<Float>(1, 1, 1, 0.32), clipPt: ovFrameRect, layer: .cardOverlays)
                    let tip = "\(Self.columnName(hc))\(hr + 1) = \(String(format: "%.3f", hv))  ·  Click to zoom straight in"
                    let tipW = CGFloat(ctx.atlas.measureWidth(text: tip, role: .monoMedium, sizePt: 11)) + 20
                    let tipX = min(ovFrameRect.maxX - tipW - 6, max(ovFrameRect.minX + 6, pt.x + 12))
                    let tipY = max(ovFrameRect.minY + 6, pt.y - 32)
                    let tipRect = CGRect(x: tipX, y: tipY, width: tipW, height: 24)
                    ctx.addRect(tipRect, radiusPt: 7, fill: SIMD4<Float>(0.05, 0.06, 0.09, 0.92), border: ctx.palette.borderStrong, borderWidthPt: 0.75, clipPt: sheetRect, layer: .cardOverlays)
                    ctx.drawText(tip, xPt: Float(tipRect.minX + 10), yPt: Float(tipRect.minY + 5), role: .monoMedium, sizePt: 11, color: SIMD4<Float>(1, 1, 1, 0.96), clipPt: sheetRect, layer: .cardOverlays)
                }

                let caption = "1,048,576 live cells · Every pixel is 1 real cell · Click anywhere to zoom seamlessly to cell level"
                let capW = Float(ctx.atlas.measureWidth(text: caption, role: .regular, sizePt: 11.5))
                ctx.drawText(caption, xPt: Float(sheetRect.midX) - capW * 0.5, yPt: Float(sheetRect.maxY - 26), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, opacity: chromeAlpha, maxWidthPt: sheetRect.width - 32, clipPt: sheetRect, layer: .cardOverlays)
            }
        }

        // 2. Pixel-Locked Virtualized Spreadsheet Cells (ONLY materialize once cells reach >= 28pt wide,
        //    aligned to the EXACT SAME (viewRect, cellW, cellH, camX, camY) as the zooming heatmap!)
        if cellW >= 28.0 && zoomT > 0.70 {
            let gridAlpha = min(1.0, (zoomT - 0.70) / 0.25)
            let textAlpha = min(1.0, max(0.0, (cellW - 44.0) / 28.0))
            let animScrollX = camX
            let animScrollY = camY

            let firstCol = max(0, min(cols - 1, Int(floorf(animScrollX / cellW))))
            let lastCol = max(firstCol, min(cols - 1, Int(ceilf((animScrollX + Float(viewRect.width)) / cellW))))
            let firstRow = max(0, min(rows - 1, Int(floorf(animScrollY / cellH))))
            let lastRow = max(firstRow, min(rows - 1, Int(ceilf((animScrollY + Float(viewRect.height)) / cellH))))

            // Highlight referenced range C3:C9 when editing/selecting a formula cell in row 2!
            let selIsSumRow = isFormulaCell(row: selectedRow, col: selectedCol)

            // Render visible cells ONLY (typically ~14 × 24 = 336 cells out of 1,048,576!)
            // Uses the exact same viewport-independent cached evaluateCell(row:col:) as overview & formula inspection.
            for r in firstRow...lastRow {
                let y = Float(viewRect.minY) + Float(r) * cellH - animScrollY
                for c in firstCol...lastCol {
                    let x = Float(viewRect.minX) + Float(c) * cellW - animScrollX
                    let cr = CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(cellW), height: CGFloat(cellH))
                    let evalRes = evaluateCell(row: r, col: c)
                    let val: Double
                    let isError: Bool
                    let errorLabel: String
                    switch evalRes {
                    case .value(let v):
                        val = v; isError = false; errorLabel = ""
                    case .cycleError:
                        val = 0; isError = true; errorLabel = "#CYCLE!"
                    case .budgetExceeded:
                        val = 0; isError = true; errorLabel = "#LIMIT!"
                    }
                    let isSel = (r == selectedRow && c == selectedCol)
                    let isRef = selIsSumRow && (c == selectedCol) && (r >= 2 && r <= 8)
                    let isFormula = isFormulaCell(row: r, col: c)
                    let heat = heatColor(isFormula ? min(1, val / 6.0) : val, isLight: ctx.palette.isLight)
                    let fill = isError
                        ? SIMD4<Float>(ctx.palette.danger.x, ctx.palette.danger.y, ctx.palette.danger.z, 0.35)
                        : (isRef
                            ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, ctx.palette.isLight ? 0.24 : 0.28)
                            : SIMD4<Float>(heat.x, heat.y, heat.z, isFormula ? 0.50 : 0.42))
                    let border = isSel ? ctx.palette.accent : (isRef ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.65) : ctx.palette.border)
                    ctx.addRect(cr, radiusPt: 0, fill: fill, border: border, borderWidthPt: isSel ? 2.0 : (isRef ? 1.0 : 0.5), opacity: gridAlpha, clipPt: viewRect, layer: .cardOverlays)

                    if textAlpha > 0.05 {
                        let label = isError ? errorLabel : (isFormula ? String(format: "Σ %.2f", val) : String(format: "%.3f", val))
                        let role: FontRole = (isFormula || isSel || isError) ? .monoMedium : .mono
                        let lblW = Float(ctx.atlas.measureWidth(text: label, role: role, sizePt: 11))
                        let drawX = max(x + 6, x + cellW - lblW - 8)
                        ctx.drawText(
                            label,
                            xPt: drawX,
                            yPt: y + (cellH - 13) * 0.5,
                            role: role,
                            sizePt: 11,
                            color: isError ? ctx.palette.danger : (isFormula ? ctx.palette.good : ctx.palette.textPrimary),
                            opacity: textAlpha,
                            maxWidthPt: CGFloat(max(8, cellW - 12)),
                            clipPt: viewRect,
                            layer: .cardOverlays
                        )
                    }
                }
            }

            // Frozen Column Headers (A .. AMJ)
            let colHeaderBar = CGRect(x: bodyRect.minX, y: sheetRect.minY, width: bodyRect.width, height: CGFloat(colHeaderH))
            ctx.addRect(colHeaderBar, fill: ctx.palette.surfaceElevated, border: ctx.palette.borderStrong, borderWidthPt: 0.75, opacity: gridAlpha, layer: .cardOverlays)
            for c in firstCol...lastCol {
                let x = Float(bodyRect.minX) + Float(c) * cellW - animScrollX
                let hr = CGRect(x: CGFloat(x), y: sheetRect.minY, width: CGFloat(cellW), height: CGFloat(colHeaderH))
                let colName = Self.columnName(c)
                if c == selectedCol {
                    ctx.addRect(hr, fill: ctx.palette.accentSoft, opacity: gridAlpha, clipPt: colHeaderBar, layer: .cardOverlays)
                }
                ctx.drawText(colName, xPt: x + cellW * 0.5 - Float(colName.count) * 3.5, yPt: Float(sheetRect.minY) + 7, role: .semibold, sizePt: 11, color: c == selectedCol ? ctx.palette.accent : ctx.palette.textSecondary, opacity: gridAlpha, clipPt: colHeaderBar, layer: .cardOverlays)
            }

            // Frozen Row Headers (1 .. 1024)
            let rowHeaderBar = CGRect(x: sheetRect.minX, y: bodyRect.minY, width: CGFloat(rowHeaderW), height: bodyRect.height)
            ctx.addRect(rowHeaderBar, fill: ctx.palette.surfaceElevated, border: ctx.palette.borderStrong, borderWidthPt: 0.75, opacity: gridAlpha, layer: .cardOverlays)
            for r in firstRow...lastRow {
                let y = Float(bodyRect.minY) + Float(r) * cellH - animScrollY
                let rr = CGRect(x: sheetRect.minX, y: CGFloat(y), width: CGFloat(rowHeaderW), height: CGFloat(cellH))
                if r == selectedRow {
                    ctx.addRect(rr, fill: ctx.palette.accentSoft, opacity: gridAlpha, clipPt: rowHeaderBar, layer: .cardOverlays)
                }
                ctx.drawText("\(r + 1)", xPt: Float(sheetRect.minX) + 10, yPt: y + (cellH - 13) * 0.5, role: .mono, sizePt: 10.5, color: r == selectedRow ? ctx.palette.accent : ctx.palette.textMuted, opacity: gridAlpha, clipPt: rowHeaderBar, layer: .cardOverlays)
            }

            // Frozen top-left corner cell
            ctx.addRect(CGRect(x: sheetRect.minX, y: sheetRect.minY, width: CGFloat(rowHeaderW), height: CGFloat(colHeaderH)), fill: ctx.palette.surfaceElevated, border: ctx.palette.borderStrong, borderWidthPt: 0.75, opacity: gridAlpha, layer: .cardOverlays)
            ctx.drawText("1M", xPt: Float(sheetRect.minX) + 18, yPt: Float(sheetRect.minY) + 7, role: .bold, sizePt: 11, color: ctx.palette.accent, opacity: gridAlpha, layer: .cardOverlays)

            ctx.scrollbar(
                id: "sb_lab8_y",
                trackRect: CGRect(x: sheetRect.maxX - 9, y: bodyRect.minY + 4, width: 7, height: max(24, bodyRect.height - 20)),
                contentExtent: Float(rows) * baseCellH,
                viewportExtent: Float(bodyRect.height),
                scrollOffset: scrollY.offset,
                isHorizontal: false,
                isHovered: hoveredID == "sb_lab8_y",
                layer: .overlay
            )
            ctx.scrollbar(
                id: "sb_lab8_x",
                trackRect: CGRect(x: bodyRect.minX + 4, y: sheetRect.maxY - 9, width: max(24, bodyRect.width - 20), height: 7),
                contentExtent: Float(cols) * baseCellW,
                viewportExtent: Float(bodyRect.width),
                scrollOffset: scrollX.offset,
                isHorizontal: true,
                isHovered: hoveredID == "sb_lab8_x",
                layer: .overlay
            )
        }
    }

    public func handleAction(id: String) -> Bool {
        switch id {
        case "lab8_zoom_overview":
            isEditingCell = false
            zoomSpring.animate(to: 0.0)
            return true
        case "lab8_zoom_cells":
            zoomSpring.animate(to: 1.0)
            return true
        case "lab8_jump_center":
            // Exact 1-based column/row 512 = 0-based index 511 (SR512), with extents ensured before scrolling!
            let estW = max(80, Float(gridRectPt.width) - rowHeaderW - 18)
            let estH = max(80, Float(gridRectPt.height) - colHeaderH - 18)
            scrollX.updateExtents(content: Float(cols) * baseCellW, viewport: estW)
            scrollY.updateExtents(content: Float(rows) * baseCellH, viewport: estH)
            zoomSpring.animate(to: 1.0)
            selectedRow = 511
            selectedCol = 511
            scrollX.animateTo(max(0, Float(selectedCol - 4) * baseCellW))
            scrollY.animateTo(max(0, Float(selectedRow - 8) * baseCellH))
            syncFormulaEditor()
            return true
        case "lab8_formula_bar":
            isEditingCell = true
            return true
        default:
            return false
        }
    }

    public func handlePointerDown(pointPt: CGPoint, clickCount: Int) -> Bool {
        guard gridRectPt.contains(pointPt) else { return false }
        if isEditingCell { commitFormulaEdit() }
        if zoomSpring.position < 0.35 {
            // Ensure full grid scroll extents BEFORE animating so first click NEVER clamps to 0!
            let estW = max(80, Float(gridRectPt.width) - rowHeaderW - 18)
            let estH = max(80, Float(gridRectPt.height) - colHeaderH - 18)
            scrollX.updateExtents(content: Float(cols) * baseCellW, viewport: estW)
            scrollY.updateExtents(content: Float(rows) * baseCellH, viewport: estH)

            let refRect = lastOverviewRectPt.width > 10 ? lastOverviewRectPt : gridRectPt
            let fx = max(0, min(0.9999, Float((pointPt.x - refRect.minX) / max(1, refRect.width))))
            let fy = max(0, min(0.9999, Float((pointPt.y - refRect.minY) / max(1, refRect.height))))
            selectedCol = Int(fx * Float(cols))
            selectedRow = Int(fy * Float(rows))
            scrollX.animateTo(max(0, Float(selectedCol - 3) * baseCellW))
            scrollY.animateTo(max(0, Float(selectedRow - 5) * baseCellH))
            syncFormulaEditor()
            zoomSpring.animate(to: 1.0)
            return true
        }
        let bodyOriginX = gridRectPt.minX + CGFloat(rowHeaderW)
        let bodyOriginY = gridRectPt.minY + CGFloat(colHeaderH)
        let bodyMaxX = gridRectPt.maxX - 18
        let bodyMaxY = gridRectPt.maxY - 18
        guard pointPt.x >= bodyOriginX && pointPt.x < bodyMaxX && pointPt.y >= bodyOriginY && pointPt.y < bodyMaxY else { return false }
        let cw = max(12, lastCellW)
        let ch = max(12, lastCellH)
        let scaleX = cw / baseCellW
        let scaleY = ch / baseCellH
        let bodyW = max(40, Float(bodyMaxX - bodyOriginX))
        let bodyH = max(40, Float(bodyMaxY - bodyOriginY))
        let animScrollX = max(0, min(max(0, Float(cols) * cw - bodyW), scrollX.offset * scaleX))
        let animScrollY = max(0, min(max(0, Float(rows) * ch - bodyH), scrollY.offset * scaleY))
        let c = max(0, min(cols - 1, Int(floorf((Float(pointPt.x - bodyOriginX) + animScrollX) / cw))))
        let r = max(0, min(rows - 1, Int(floorf((Float(pointPt.y - bodyOriginY) + animScrollY) / ch))))
        selectedRow = r
        selectedCol = c
        syncFormulaEditor()
        isEditingCell = (clickCount >= 2)
        return true
    }

    public func handleArrowKey(keyCode: UInt16) -> Bool {
        guard zoomSpring.target >= 0.5 else { return false }
        switch keyCode {
        case 123: selectedCol = max(0, selectedCol - 1)        // Left
        case 124: selectedCol = min(cols - 1, selectedCol + 1) // Right
        case 125: selectedRow = min(rows - 1, selectedRow + 1) // Down
        case 126: selectedRow = max(0, selectedRow - 1)        // Up
        case 36: // Return enters cell editing
            isEditingCell = true
            return true
        default:
            return false
        }
        syncFormulaEditor()
        // Keep arrow-key scroll targets strictly in logical full-scale (baseCellW/baseCellH) coordinates
        let cellX = Float(selectedCol) * baseCellW
        let cellY = Float(selectedRow) * baseCellH
        if cellX < scrollX.offset { scrollX.animateTo(cellX) }
        else if cellX + baseCellW > scrollX.offset + scrollX.viewportExtent { scrollX.animateTo(cellX + baseCellW - scrollX.viewportExtent) }
        if cellY < scrollY.offset { scrollY.animateTo(cellY) }
        else if cellY + baseCellH > scrollY.offset + scrollY.viewportExtent { scrollY.animateTo(cellY + baseCellH - scrollY.viewportExtent) }
        return true
    }

    public func handlePinch(delta: Float, phase: NSEvent.Phase, timestamp: Double) {
        if phase == .ended || phase == .cancelled {
            zoomSpring.endGesture(snapTargets: (0, 1))
        } else {
            zoomSpring.trackGesture(delta: delta * 1.4, timestamp: timestamp, minVal: 0, maxVal: 1)
        }
    }
}
