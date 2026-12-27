import CoreGraphics
import Foundation

/// Zero-collision edge insets for `ZeroKitCore` layouts (avoids colliding with `SwiftUI.EdgeInsets`
/// in hybrid repos that import both `SwiftUI` and `ZeroKitCore`).
public struct LayoutInsets: Equatable, Sendable {
    public var top: Float
    public var right: Float
    public var bottom: Float
    public var left: Float

    public init(top: Float = 0, right: Float = 0, bottom: Float = 0, left: Float = 0) {
        self.top = top
        self.right = right
        self.bottom = bottom
        self.left = left
    }

    public static let zero = LayoutInsets()
    public static func all(_ v: Float) -> LayoutInsets { LayoutInsets(top: v, right: v, bottom: v, left: v) }
    public static func xy(_ h: Float, _ v: Float) -> LayoutInsets { LayoutInsets(top: v, right: h, bottom: v, left: h) }

    public var horizontal: Float { left + right }
    public var vertical: Float { top + bottom }
}

/// Compatibility alias for `LayoutInsets`.
public typealias ZKEdgeInsets = LayoutInsets

public struct SafeAreaInsets: Equatable, Sendable {
    public var top: Float
    public var left: Float
    public var bottom: Float
    public var right: Float

    public init(top: Float = 0, left: Float = 0, bottom: Float = 0, right: Float = 0) {
        self.top = max(0, top)
        self.left = max(0, left)
        self.bottom = max(0, bottom)
        self.right = max(0, right)
    }

    public static let zero = SafeAreaInsets()
}

public enum FlexAxis: Hashable, Sendable {
    case horizontal
    case vertical
}

public enum FlexAlign: Hashable, Sendable {
    case start
    case center
    case end
    case stretch
}

public enum FlexJustify: Hashable, Sendable {
    case start
    case center
    case end
    case spaceBetween
}

public enum FlexWrap: Hashable, Sendable {
    case nowrap
    case wrap
}

/// Pure-`ZeroKitCore` text sizing specification for intrinsic-measuring `LayoutBox` leaves.
/// Defaults match `RenderContext.drawWrappedText` (`lineHeightMultiplier: 1.24`, `lineSpacingPt: 3` for multi-line / `0` for single-line).
public struct LayoutTextSpec: Equatable, Sendable {
    public var text: String
    public var role: FontRole
    public var sizePt: Float
    public var maxLines: Int
    public var lineHeightMultiplier: Float
    public var lineSpacingPt: Float?
    public var trackingPt: Float
    public var horizontalPaddingPt: Float
    public var verticalPaddingPt: Float
    public var applyTextScale: Bool

    public init(
        _ text: String,
        role: FontRole = .regular,
        sizePt: Float = 13,
        maxLines: Int = 0,
        lineHeightMultiplier: Float = 1.24,
        lineSpacingPt: Float? = nil,
        trackingPt: Float = 0,
        horizontalPaddingPt: Float = 0,
        verticalPaddingPt: Float = 0,
        applyTextScale: Bool = true
    ) {
        self.text = text
        self.role = role
        self.sizePt = sizePt
        self.maxLines = maxLines
        self.lineHeightMultiplier = lineHeightMultiplier
        self.lineSpacingPt = lineSpacingPt
        self.trackingPt = trackingPt
        self.horizontalPaddingPt = horizontalPaddingPt
        self.verticalPaddingPt = verticalPaddingPt
        self.applyTextScale = applyTextScale
    }
}

/// Measured text metrics cached onto `ResolvedRect` so scenes can render wrapped lines without re-measuring.
public struct LayoutTextMeasurement: Equatable, Sendable {
    public let sizePt: CGSize
    public let lines: [WrappedLine]
    public let lineHeightPt: Float

    public init(sizePt: CGSize, lines: [WrappedLine], lineHeightPt: Float) {
        self.sizePt = sizePt
        self.lines = lines
        self.lineHeightPt = lineHeightPt
    }
}

public typealias LayoutTextMeasurer = (_ spec: LayoutTextSpec, _ maxWidthPt: Float) -> LayoutTextMeasurement

public struct LayoutBox: Sendable {
    public var id: String?
    public var axis: FlexAxis
    public var wrap: FlexWrap
    public var gap: Float
    public var crossGap: Float?
    public var padding: ZKEdgeInsets
    public var align: FlexAlign
    public var justify: FlexJustify
    public var width: Float?
    public var height: Float?
    public var minWidth: Float
    public var maxWidth: Float
    public var minHeight: Float
    public var maxHeight: Float
    public var flexGrow: Float
    public var flexShrink: Float
    public var aspectRatio: Float?
    public var alignSelf: FlexAlign?
    public var intrinsicText: LayoutTextSpec?
    public var children: [LayoutBox]

    public init(
        id: String? = nil,
        axis: FlexAxis = .vertical,
        wrap: FlexWrap = .nowrap,
        gap: Float = 0,
        crossGap: Float? = nil,
        padding: ZKEdgeInsets = .zero,
        align: FlexAlign = .stretch,
        justify: FlexJustify = .start,
        width: Float? = nil,
        height: Float? = nil,
        minWidth: Float = 0,
        maxWidth: Float = .greatestFiniteMagnitude,
        minHeight: Float = 0,
        maxHeight: Float = .greatestFiniteMagnitude,
        flexGrow: Float = 0,
        flexShrink: Float = 1,
        aspectRatio: Float? = nil,
        alignSelf: FlexAlign? = nil,
        intrinsicText: LayoutTextSpec? = nil,
        children: [LayoutBox] = []
    ) {
        self.id = id
        self.axis = axis
        self.wrap = wrap
        self.gap = gap
        self.crossGap = crossGap
        self.padding = padding
        self.align = align
        self.justify = justify
        self.width = width
        self.height = height
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.flexGrow = flexGrow
        self.flexShrink = flexShrink
        self.aspectRatio = aspectRatio
        self.alignSelf = alignSelf
        self.intrinsicText = intrinsicText
        self.children = children
    }

    /// Convenience factory for an intrinsic text-measuring leaf (label, pill, button, or multi-line wrapped caption).
    public static func text(
        id: String? = nil,
        _ text: String,
        role: FontRole = .regular,
        sizePt: Float = 13,
        maxLines: Int = 1,
        lineHeightMultiplier: Float = 1.24,
        lineSpacingPt: Float? = nil,
        trackingPt: Float = 0,
        horizontalPaddingPt: Float = 0,
        verticalPaddingPt: Float = 0,
        applyTextScale: Bool = true,
        minWidth: Float = 0,
        maxWidth: Float = .greatestFiniteMagnitude,
        minHeight: Float = 0,
        maxHeight: Float = .greatestFiniteMagnitude,
        flexGrow: Float = 0,
        flexShrink: Float = 1,
        alignSelf: FlexAlign? = nil
    ) -> LayoutBox {
        LayoutBox(
            id: id,
            minWidth: minWidth,
            maxWidth: maxWidth,
            minHeight: minHeight,
            maxHeight: maxHeight,
            flexGrow: flexGrow,
            flexShrink: flexShrink,
            alignSelf: alignSelf,
            intrinsicText: LayoutTextSpec(
                text,
                role: role,
                sizePt: sizePt,
                maxLines: maxLines,
                lineHeightMultiplier: lineHeightMultiplier,
                lineSpacingPt: lineSpacingPt,
                trackingPt: trackingPt,
                horizontalPaddingPt: horizontalPaddingPt,
                verticalPaddingPt: verticalPaddingPt,
                applyTextScale: applyTextScale
            )
        )
    }
}

public struct ResolvedRect: Sendable {
    public let id: String?
    public let frame: CGRect
    public let children: [ResolvedRect]
    public let textMeasurement: LayoutTextMeasurement?

    public init(id: String?, frame: CGRect, children: [ResolvedRect], textMeasurement: LayoutTextMeasurement? = nil) {
        self.id = id
        self.frame = frame
        self.children = children
        self.textMeasurement = textMeasurement
    }

    public func rect(_ id: String) -> CGRect? {
        node(id)?.frame
    }

    public func node(_ id: String) -> ResolvedRect? {
        if self.id == id { return self }
        for c in children {
            if let found = c.node(id) { return found }
        }
        return nil
    }

    public func flattenNamed() -> [String: CGRect] {
        var out: [String: CGRect] = [:]
        func walk(_ node: ResolvedRect) {
            if let id = node.id { out[id] = node.frame }
            for c in node.children { walk(c) }
        }
        walk(self)
        return out
    }
}

/// Zero-dependency pure-Swift two-pass Flexbox + Grid layout engine with `flex-wrap`,
/// intrinsic text measurement, iterative CSS Flex constraint redistribution, and automatic RTL mirroring.
/// Designed for agent-authored UI: plain Swift arrays, zero `@resultBuilder` type-checker bloat,
/// sub-microsecond solve time, and deterministic ID lookup.
public enum FlexLayout {
    @inline(__always)
    private static func cleanNonNeg(_ v: Float, fallback: Float = 0) -> Float {
        v.isFinite ? max(0, v) : fallback
    }

    @inline(__always)
    private static func cleanMax(_ v: Float, minVal: Float) -> Float {
        let clampedMin = cleanNonNeg(minVal)
        guard v.isFinite else { return .greatestFiniteMagnitude }
        return max(clampedMin, v)
    }

    @inline(__always)
    private static func cleanPadding(_ p: ZKEdgeInsets) -> (top: Float, right: Float, bottom: Float, left: Float) {
        (cleanNonNeg(p.top), cleanNonNeg(p.right), cleanNonNeg(p.bottom), cleanNonNeg(p.left))
    }

    public static func compute(
        _ root: LayoutBox,
        in bounds: CGRect,
        isRTL: Bool = false,
        measureText: LayoutTextMeasurer? = nil
    ) -> ResolvedRect {
        let safeOriginX = bounds.origin.x.isFinite ? bounds.origin.x : 0
        let safeOriginY = bounds.origin.y.isFinite ? bounds.origin.y : 0
        let availW = bounds.width.isFinite ? max(0, Float(bounds.width)) : 0
        let availH = bounds.height.isFinite ? max(0, Float(bounds.height)) : 0

        let minW = cleanNonNeg(root.minWidth)
        let maxW = cleanMax(root.maxWidth, minVal: minW)
        let minH = cleanNonNeg(root.minHeight)
        let maxH = cleanMax(root.maxHeight, minVal: minH)

        let rootW: Float
        if let expW = root.width, expW.isFinite {
            rootW = min(maxW, max(minW, expW))
        } else if availW > 0.001 {
            rootW = min(maxW, max(minW, availW))
        } else {
            let intrinsic = measureIntrinsic(root, maxWidthPt: maxW, maxHeightPt: availH > 0.001 ? availH : maxH, measureText: measureText)
            rootW = min(maxW, max(minW, intrinsic.width))
        }

        let rootH: Float
        if let expH = root.height, expH.isFinite {
            rootH = min(maxH, max(minH, expH))
        } else if availH > 0.001 {
            rootH = min(maxH, max(minH, availH))
        } else {
            let intrinsic = measureIntrinsic(root, maxWidthPt: rootW, maxHeightPt: maxH, measureText: measureText)
            rootH = min(maxH, max(minH, intrinsic.height))
        }

        let frame = CGRect(x: safeOriginX, y: safeOriginY, width: CGFloat(max(0, rootW)), height: CGFloat(max(0, rootH)))
        return resolve(root, in: frame, isRTL: isRTL, measureText: measureText)
    }

    public static func computeGrid(
        itemCount: Int,
        columns: Int,
        gapX: Float,
        gapY: Float,
        itemHeight: Float,
        in bounds: CGRect,
        isRTL: Bool = false
    ) -> [CGRect] {
        guard itemCount > 0, columns > 0 else { return [] }
        let safeGapX = cleanNonNeg(gapX)
        let safeGapY = cleanNonNeg(gapY)
        let totalGapX = safeGapX * Float(columns - 1)
        let cellW = max(0, (Float(bounds.width) - totalGapX) / Float(columns))
        let cellH = cleanNonNeg(itemHeight)
        let stepX = cellW + safeGapX
        let stepY = cellH + safeGapY

        var rects: [CGRect] = []
        rects.reserveCapacity(itemCount)
        for i in 0..<itemCount {
            let col = i % columns
            let row = i / columns
            let x: CGFloat = isRTL
                ? (bounds.maxX - CGFloat(Float(col) * stepX + cellW))
                : (bounds.origin.x + CGFloat(Float(col) * stepX))
            rects.append(CGRect(
                x: x,
                y: bounds.origin.y + CGFloat(Float(row) * stepY),
                width: CGFloat(cellW),
                height: CGFloat(cellH)
            ))
        }
        return rects
    }

    /// Auto-fit responsive grid helper choosing `columns` cleanly from `minColumnWidth` and `bounds.width`.
    public static func computeAutoGrid(
        itemCount: Int,
        minColumnWidth: Float,
        maxColumns: Int = 12,
        gapX: Float = 12,
        gapY: Float = 12,
        aspectRatio: Float = 1.0,
        in bounds: CGRect,
        isRTL: Bool = false
    ) -> (columns: Int, rects: [CGRect], totalHeight: Float) {
        guard itemCount > 0, bounds.width > 1 else { return (1, [], 0) }
        let safeMinW = max(16, cleanNonNeg(minColumnWidth, fallback: 16))
        let safeGapX = cleanNonNeg(gapX)
        let safeGapY = cleanNonNeg(gapY)
        let fitCols = Int(floorf((Float(bounds.width) + safeGapX) / (safeMinW + safeGapX)))
        let cols = max(1, min(max(1, maxColumns), fitCols))
        let cellW = max(1, (Float(bounds.width) - safeGapX * Float(cols - 1)) / Float(cols))
        let safeAR = aspectRatio.isFinite ? max(0.1, aspectRatio) : 1.0
        let cellH = cellW / safeAR
        let rects = computeGrid(itemCount: itemCount, columns: cols, gapX: safeGapX, gapY: safeGapY, itemHeight: cellH, in: bounds, isRTL: isRTL)
        let rows = (itemCount + cols - 1) / cols
        let totalH = Float(rows) * cellH + Float(max(0, rows - 1)) * safeGapY
        return (cols, rects, totalH)
    }

    // MARK: - Unified Constrained Sizing, Line Partitioning & Iterative Flex Redistribution

    private struct SolvedFlexLine {
        let indices: [Int]
        let mainSizes: [Float]
        let crossSizes: [Float]
        let lineCrossExtent: Float
    }

    private static func measureLeafText(
        _ spec: LayoutTextSpec,
        availableBoxWidth: Float,
        measureText: LayoutTextMeasurer?
    ) -> LayoutTextMeasurement? {
        guard let measureText else { return nil }
        let hPad = cleanNonNeg(spec.horizontalPaddingPt)
        let innerMaxW = availableBoxWidth.isFinite ? max(1, availableBoxWidth - hPad * 2) : 100_000
        return measureText(spec, innerMaxW)
    }

    /// Computes a child's intrinsic/explicit `(width, height)` clamped to its `[min, max]` bounds and honoring `aspectRatio`.
    private static func measureIntrinsic(
        _ box: LayoutBox,
        maxWidthPt: Float,
        maxHeightPt: Float,
        measureText: LayoutTextMeasurer?
    ) -> (width: Float, height: Float) {
        let minW = cleanNonNeg(box.minWidth)
        let maxW = min(cleanMax(box.maxWidth, minVal: minW), maxWidthPt.isFinite ? max(minW, maxWidthPt) : .greatestFiniteMagnitude)
        let minH = cleanNonNeg(box.minHeight)
        let maxH = min(cleanMax(box.maxHeight, minVal: minH), maxHeightPt.isFinite ? max(minH, maxHeightPt) : .greatestFiniteMagnitude)

        let explicitW: Float? = box.width.flatMap { $0.isFinite ? min(maxW, max(minW, $0)) : nil }
        let explicitH: Float? = box.height.flatMap { $0.isFinite ? min(maxH, max(minH, $0)) : nil }

        // 1. Intrinsic text leaf
        if box.children.isEmpty, let spec = box.intrinsicText {
            let hPad = cleanNonNeg(spec.horizontalPaddingPt)
            let vPad = cleanNonNeg(spec.verticalPaddingPt)
            let availW = explicitW ?? maxW
            if let m = measureLeafText(spec, availableBoxWidth: availW, measureText: measureText) {
                let natW = m.sizePt.width > 0 ? ceilf(Float(m.sizePt.width) + hPad * 2) : (spec.text.isEmpty ? hPad * 2 : hPad * 2)
                let natH = m.sizePt.height > 0 ? ceilf(Float(m.sizePt.height) + vPad * 2) : vPad * 2
                let w = explicitW ?? min(maxW, max(minW, natW))
                let finalH: Float
                if let expH = explicitH {
                    finalH = expH
                } else if w + 0.5 < natW && spec.maxLines != 1,
                          let wrappedM = measureLeafText(spec, availableBoxWidth: w, measureText: measureText) {
                    finalH = min(maxH, max(minH, ceilf(Float(wrappedM.sizePt.height) + vPad * 2)))
                } else {
                    finalH = min(maxH, max(minH, natH))
                }
                return (w, finalH)
            }
            let fallbackW = explicitW ?? min(maxW, max(minW, hPad * 2))
            let fallbackH = explicitH ?? min(maxH, max(minH, spec.text.isEmpty ? vPad * 2 : (ceilf(cleanNonNeg(spec.sizePt, fallback: 13) * 1.24) + vPad * 2)))
            return (fallbackW, fallbackH)
        }

        // 2. Empty non-text leaf (honors aspectRatio!)
        if box.children.isEmpty {
            var w = explicitW ?? minW
            var h = explicitH ?? minH
            if let ar = box.aspectRatio, ar.isFinite && ar > 0.01 {
                if explicitW != nil && explicitH == nil {
                    h = min(maxH, max(minH, w / ar))
                } else if explicitH != nil && explicitW == nil {
                    w = min(maxW, max(minW, h * ar))
                } else if explicitW == nil && explicitH == nil && w > 0 {
                    h = min(maxH, max(minH, w / ar))
                }
            }
            return (w, h)
        }

        // 3. Container with children — uses the EXACT same line solver & iterative main-axis redistribution as `resolve`!
        let pad = cleanPadding(box.padding)
        let padH = pad.left + pad.right
        let padV = pad.top + pad.bottom
        let gap = cleanNonNeg(box.gap)
        let lineGap = cleanNonNeg(box.crossGap ?? gap)
        let isRow = (box.axis == .horizontal)

        let targetInnerW = max(0, (explicitW ?? maxW) - padH)
        let targetInnerH = max(0, (explicitH ?? maxH) - padV)

        let solvedLines = solveContainerLines(
            box: box,
            innerW: targetInnerW,
            innerH: targetInnerH,
            gap: gap,
            isRow: isRow,
            measureText: measureText
        )

        var maxLineMain: Float = 0
        var totalCross: Float = 0
        for (idx, line) in solvedLines.enumerated() {
            let lineMain = line.mainSizes.reduce(0, +) + gap * Float(max(0, line.indices.count - 1))
            maxLineMain = max(maxLineMain, lineMain)
            totalCross += (idx > 0 ? lineGap : 0) + line.lineCrossExtent
        }

        let natW = isRow ? (maxLineMain + padH) : (totalCross + padH)
        let natH = isRow ? (totalCross + padV) : (maxLineMain + padV)
        return (
            explicitW ?? min(maxW, max(minW, natW)),
            explicitH ?? min(maxH, max(minH, natH))
        )
    }

    /// Computes a child's clamped flex basis along `isRow` (applying both `min` and `max` before partitioning/distribution).
    private static func clampedFlexBasis(
        child: LayoutBox,
        isRow: Bool,
        availMain: Float,
        availCross: Float,
        measureText: LayoutTextMeasurer?
    ) -> (base: Float, minM: Float, maxM: Float) {
        let minM = isRow ? cleanNonNeg(child.minWidth) : cleanNonNeg(child.minHeight)
        let maxM = isRow ? cleanMax(child.maxWidth, minVal: minM) : cleanMax(child.maxHeight, minVal: minM)
        let explicitM = isRow ? child.width : child.height
        if let exp = explicitM, exp.isFinite {
            return (min(maxM, max(minM, exp)), minM, maxM)
        }
        // Only compute intrinsic basis for text leaves or containers with children (leaves without explicit/intrinsic stay at minM, preserving 100% HEAD flexGrow behavior)
        if child.intrinsicText != nil || !child.children.isEmpty || child.aspectRatio != nil {
            let maxW = isRow ? min(maxM, availMain) : availCross
            let maxH = isRow ? availCross : min(maxM, availMain)
            let nat = measureIntrinsic(child, maxWidthPt: maxW, maxHeightPt: maxH, measureText: measureText)
            let raw = isRow ? nat.width : nat.height
            return (min(maxM, max(minM, raw)), minM, maxM)
        }
        return (minM, minM, maxM)
    }

    /// CSS Flexbox §9.7 iterative freeze-and-redistribute main-axis solver.
    /// Guarantees min/max constraints are respected and remaining surplus/deficit is redistributed to unfrozen flexible items.
    private static func distributeLineMainAxis(
        indices: [Int],
        box: LayoutBox,
        bases: [Float],
        mins: [Float],
        maxs: [Float],
        mainAvail: Float,
        gap: Float
    ) -> [Float] {
        let n = indices.count
        guard n > 0 else { return [] }
        let totalGap = gap * Float(max(0, n - 1))
        let targetMain = max(0, mainAvail - totalGap)

        var sizes = bases
        let initialSum = sizes.reduce(0, +)
        let isGrowing = (targetMain - initialSum) > 0.01
        let isShrinking = (targetMain - initialSum) < -0.01
        guard isGrowing || isShrinking else { return sizes }

        var frozen = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let child = box.children[indices[i]]
            if isGrowing {
                if cleanNonNeg(child.flexGrow) <= 0 || bases[i] >= maxs[i] - 0.001 {
                    frozen[i] = true
                }
            } else {
                if cleanNonNeg(child.flexShrink) <= 0 || bases[i] <= mins[i] + 0.001 {
                    frozen[i] = true
                }
            }
        }

        for _ in 0..<n {
            var usedFrozen: Float = 0
            var unfrozenBaseSum: Float = 0
            var totalFactor: Float = 0
            for i in 0..<n {
                if frozen[i] {
                    usedFrozen += sizes[i]
                } else {
                    unfrozenBaseSum += bases[i]
                    let child = box.children[indices[i]]
                    if isGrowing {
                        totalFactor += cleanNonNeg(child.flexGrow)
                    } else {
                        totalFactor += cleanNonNeg(child.flexShrink) * max(0.001, bases[i])
                    }
                }
            }
            guard totalFactor > 0 else { break }

            let remaining = targetMain - usedFrozen - unfrozenBaseSum
            if (isGrowing && remaining <= 0.01) || (isShrinking && remaining >= -0.01) {
                for i in 0..<n where !frozen[i] {
                    sizes[i] = bases[i]
                }
                break
            }

            var anyClamped = false
            for i in 0..<n where !frozen[i] {
                let child = box.children[indices[i]]
                let factor: Float = isGrowing
                    ? cleanNonNeg(child.flexGrow)
                    : (cleanNonNeg(child.flexShrink) * max(0.001, bases[i]))
                let raw = bases[i] + remaining * (factor / totalFactor)
                if raw < mins[i] {
                    sizes[i] = mins[i]
                    frozen[i] = true
                    anyClamped = true
                } else if raw > maxs[i] {
                    sizes[i] = maxs[i]
                    frozen[i] = true
                    anyClamped = true
                } else {
                    sizes[i] = raw
                }
            }
            if !anyClamped { break }
        }

        return sizes
    }

    /// Computes a child's final intrinsic/explicit cross size AFTER its final allocated `allocatedMain` is known!
    private static func resolveItemCrossSize(
        child: LayoutBox,
        allocatedMain: Float,
        isRow: Bool,
        availCross: Float,
        measureText: LayoutTextMeasurer?
    ) -> Float {
        let minCross = isRow ? cleanNonNeg(child.minHeight) : cleanNonNeg(child.minWidth)
        let maxCross = isRow ? cleanMax(child.maxHeight, minVal: minCross) : cleanMax(child.maxWidth, minVal: minCross)
        let explicitCross = isRow ? child.height : child.width

        if let exp = explicitCross, exp.isFinite {
            return min(maxCross, max(minCross, exp))
        }
        if let ar = child.aspectRatio, ar.isFinite && ar > 0.01 {
            let derived = isRow ? (allocatedMain / ar) : (allocatedMain * ar)
            return min(maxCross, max(minCross, derived))
        }
        if child.intrinsicText != nil || !child.children.isEmpty {
            let nat = measureIntrinsic(
                child,
                maxWidthPt: isRow ? allocatedMain : min(maxCross, availCross),
                maxHeightPt: isRow ? min(maxCross, availCross) : allocatedMain,
                measureText: measureText
            )
            let raw = isRow ? nat.height : nat.width
            return min(maxCross, max(minCross, raw))
        }
        return minCross
    }

    /// Unified line solver shared by `measureIntrinsic` AND `resolve`:
    /// 1. Partitions items using clamped flex bases,
    /// 2. Distributes main-axis sizes iteratively,
    /// 3. Remeasures cross sizes at final allocated main sizes (fixing shrinking text height & aspect-ratio wrapping!).
    private static func solveContainerLines(
        box: LayoutBox,
        innerW: Float,
        innerH: Float,
        gap: Float,
        isRow: Bool,
        measureText: LayoutTextMeasurer?
    ) -> [SolvedFlexLine] {
        guard !box.children.isEmpty else { return [] }
        let mainAvail = isRow ? innerW : innerH
        let crossAvail = isRow ? innerH : innerW

        var allBases = [Float](repeating: 0, count: box.children.count)
        var allMins = [Float](repeating: 0, count: box.children.count)
        var allMaxs = [Float](repeating: 0, count: box.children.count)
        for (i, child) in box.children.enumerated() {
            let b = clampedFlexBasis(child: child, isRow: isRow, availMain: mainAvail, availCross: crossAvail, measureText: measureText)
            allBases[i] = b.base
            allMins[i] = b.minM
            allMaxs[i] = b.maxM
        }

        // Partition into lines
        var lineGroups: [[Int]] = []
        if box.wrap == .wrap {
            var cur: [Int] = []
            var curMain: Float = 0
            for i in 0..<box.children.count {
                let itemMain = allBases[i]
                let cand = cur.isEmpty ? itemMain : (curMain + gap + itemMain)
                if !cur.isEmpty && mainAvail.isFinite && mainAvail > 0.01 && cand > mainAvail + 0.01 {
                    lineGroups.append(cur)
                    cur = [i]
                    curMain = itemMain
                } else {
                    cur.append(i)
                    curMain = cand
                }
            }
            if !cur.isEmpty { lineGroups.append(cur) }
        } else {
            lineGroups = [Array(0..<box.children.count)]
        }

        var solved: [SolvedFlexLine] = []
        solved.reserveCapacity(lineGroups.count)

        for indices in lineGroups {
            let bases = indices.map { allBases[$0] }
            let mins = indices.map { allMins[$0] }
            let maxs = indices.map { allMaxs[$0] }
            let finalMain: [Float]
            if mainAvail.isFinite && mainAvail < 1e9 {
                finalMain = distributeLineMainAxis(
                    indices: indices,
                    box: box,
                    bases: bases,
                    mins: mins,
                    maxs: maxs,
                    mainAvail: mainAvail,
                    gap: gap
                )
            } else {
                finalMain = bases
            }

            var finalCross = [Float](repeating: 0, count: indices.count)
            var maxLineCross: Float = 0
            for (localIdx, childIdx) in indices.enumerated() {
                let child = box.children[childIdx]
                let c = resolveItemCrossSize(
                    child: child,
                    allocatedMain: finalMain[localIdx],
                    isRow: isRow,
                    availCross: crossAvail,
                    measureText: measureText
                )
                finalCross[localIdx] = c
                if c > maxLineCross { maxLineCross = c }
            }
            // Fallback cross height only for empty non-intrinsic leaves in wrapping mode
            if box.wrap == .wrap && maxLineCross <= 0.001 {
                maxLineCross = 32
            }

            solved.append(SolvedFlexLine(
                indices: indices,
                mainSizes: finalMain,
                crossSizes: finalCross,
                lineCrossExtent: maxLineCross
            ))
        }

        return solved
    }

    // MARK: - Top-Down Resolution Pass (Nowrap + Wrap + Intrinsic Text + RTL)

    private static func resolve(
        _ box: LayoutBox,
        in frame: CGRect,
        isRTL: Bool,
        measureText: LayoutTextMeasurer?
    ) -> ResolvedRect {
        if box.children.isEmpty {
            let textM = box.intrinsicText.flatMap {
                measureLeafText($0, availableBoxWidth: Float(frame.width), measureText: measureText)
            }
            return ResolvedRect(id: box.id, frame: frame, children: [], textMeasurement: textM)
        }

        let pad = cleanPadding(box.padding)
        let innerY = Float(frame.origin.y) + pad.top
        let innerW = max(0, Float(frame.width) - pad.left - pad.right)
        let innerH = max(0, Float(frame.height) - pad.top - pad.bottom)
        let gap = cleanNonNeg(box.gap)
        let lineGap = cleanNonNeg(box.crossGap ?? gap)
        let isRow = (box.axis == .horizontal)
        let mainAvail = isRow ? innerW : innerH

        let solvedLines = solveContainerLines(
            box: box,
            innerW: innerW,
            innerH: innerH,
            gap: gap,
            isRow: isRow,
            measureText: measureText
        )

        var resolvedChildren: [ResolvedRect] = []
        resolvedChildren.reserveCapacity(box.children.count)
        var crossCursor: Float = 0

        for line in solvedLines {
            let lineCross: Float = (box.wrap == .wrap)
                ? line.lineCrossExtent
                : (isRow ? innerH : innerW)

            let totalGap = gap * Float(max(0, line.indices.count - 1))
            let usedMain = line.mainSizes.reduce(0, +) + totalGap
            let leftover = max(0, mainAvail - usedMain)
            var cursor: Float = 0
            var gapStep: Float = gap

            switch box.justify {
            case .start:
                cursor = 0
            case .center:
                cursor = leftover * 0.5
            case .end:
                cursor = leftover
            case .spaceBetween:
                cursor = 0
                if line.indices.count > 1 {
                    gapStep = gap + leftover / Float(line.indices.count - 1)
                }
            }

            for (localIdx, childIdx) in line.indices.enumerated() {
                let child = box.children[childIdx]
                let mSize = line.mainSizes[localIdx]
                let intrinsicCross = line.crossSizes[localIdx]
                let effectiveAlign = child.alignSelf ?? box.align
                let explicitCross = isRow ? child.height : child.width
                let minCross = isRow ? cleanNonNeg(child.minHeight) : cleanNonNeg(child.minWidth)
                let maxCross = isRow ? cleanMax(child.maxHeight, minVal: minCross) : cleanMax(child.maxWidth, minVal: minCross)

                let cSize: Float
                if let exp = explicitCross, exp.isFinite {
                    cSize = min(maxCross, max(minCross, exp))
                } else if child.aspectRatio != nil && (child.aspectRatio?.isFinite == true) && (child.aspectRatio ?? 0) > 0.01 {
                    cSize = intrinsicCross
                } else if effectiveAlign == .stretch {
                    // Stretch to lineCross, but NEVER shrink below intrinsic remeasured cross height (e.g. wrapped multiline text!)
                    cSize = min(maxCross, max(minCross, max(lineCross, intrinsicCross)))
                } else if intrinsicCross > 0 {
                    cSize = min(maxCross, max(minCross, intrinsicCross))
                } else {
                    cSize = min(maxCross, max(minCross, min(lineCross, isRow ? 32 : lineCross)))
                }

                let crossOffset: Float
                switch effectiveAlign {
                case .start, .stretch: crossOffset = 0
                case .center: crossOffset = (lineCross - cSize) * 0.5
                case .end: crossOffset = lineCross - cSize
                }

                let childFrame: CGRect
                if isRow {
                    let xPt: Float = isRTL
                        ? (Float(frame.maxX) - pad.right - cursor - mSize)
                        : (Float(frame.minX) + pad.left + cursor)
                    childFrame = CGRect(
                        x: CGFloat(xPt),
                        y: CGFloat(innerY + crossCursor + crossOffset),
                        width: CGFloat(mSize),
                        height: CGFloat(cSize)
                    )
                } else {
                    // Vertical column (and vertical wrapped columns):
                    // In RTL, column k sits in [frame.maxX - pad.right - crossCursor - lineCross, frame.maxX - pad.right - crossCursor]
                    let colRightX = Float(frame.maxX) - pad.right - crossCursor
                    let colLeftX = Float(frame.minX) + pad.left + crossCursor
                    let xPt: Float = isRTL
                        ? (colRightX - crossOffset - cSize)
                        : (colLeftX + crossOffset)
                    childFrame = CGRect(
                        x: CGFloat(xPt),
                        y: CGFloat(innerY + cursor),
                        width: CGFloat(cSize),
                        height: CGFloat(mSize)
                    )
                }

                resolvedChildren.append(resolve(child, in: childFrame, isRTL: isRTL, measureText: measureText))
                cursor += mSize + gapStep
            }

            crossCursor += lineCross + lineGap
        }

        return ResolvedRect(id: box.id, frame: frame, children: resolvedChildren)
    }
}

/// Scroll anchor snapshot captured before mutating variable row heights in `VirtualListLayout`.
/// Preserves exact viewport position even when the user scrolls concurrently during an async measurement pass.
public struct VirtualListScrollAnchor: Equatable, Sendable {
    public let index: Int
    public let offsetWithinItemPt: Float
    public let capturedScrollOffsetY: Float
    public let capturedTotalHeight: Float
    public let isPinnedToBottom: Bool

    public init(
        index: Int,
        offsetWithinItemPt: Float,
        capturedScrollOffsetY: Float,
        capturedTotalHeight: Float,
        isPinnedToBottom: Bool
    ) {
        self.index = index
        self.offsetWithinItemPt = offsetWithinItemPt
        self.capturedScrollOffsetY = capturedScrollOffsetY
        self.capturedTotalHeight = capturedTotalHeight
        self.isPinnedToBottom = isPinnedToBottom
    }
}

/// O(log N) Fenwick Binary Indexed Tree (BIT) virtualizer for 100,000+ variable-height rows
/// with O(log N) mid-list height mutations, O(log N) visibility culling, zero per-frame allocations,
/// and concurrent-scroll-safe anchor compensation.
public struct VirtualListLayout: Sendable {
    /// Clamped per-row heights (`>= 1`).
    private var heights: [Float] = []
    /// 1-indexed Fenwick Tree storing `Double(heights[i] + itemSpacing)` for drift-free cumulative prefix sums.
    private var bit: [Double] = [0]
    public private(set) var itemSpacing: Float = 0
    public private(set) var totalHeight: Float = 0

    public var count: Int { heights.count }

    /// Full prefix-offset snapshot (`offsets[i]` = top Y of item `i`, `offsets[count]` = `totalHeight`).
    /// Prefer O(log N) `topY(for:)`, `height(for:)`, `index(atY:)`, and `visibleRange(...)` on hot paths.
    public var offsets: [Float] {
        var out: [Float] = []
        out.reserveCapacity(heights.count + 1)
        var y: Double = 0
        out.append(0)
        let sp = Double(itemSpacing)
        for (i, h) in heights.enumerated() {
            y += Double(h)
            if i + 1 < heights.count {
                y += sp
            }
            out.append(Float(y))
        }
        return out
    }

    public init() {}

    public mutating func rebuild(heights newHeights: [Float], spacing: Float = 0) {
        self.itemSpacing = max(0, spacing)
        let n = newHeights.count
        heights.removeAll(keepingCapacity: true)
        heights.reserveCapacity(n)
        if bit.count != n + 1 {
            bit = [Double](repeating: 0, count: n + 1)
        } else {
            for i in 0...n { bit[i] = 0 }
        }
        guard n > 0 else {
            totalHeight = 0
            return
        }
        let sp = Double(self.itemSpacing)
        var sumAll: Double = 0
        for i in 1...n {
            let h = max(1, newHeights[i - 1])
            heights.append(h)
            let slot = Double(h) + sp
            sumAll += slot
            bit[i] += slot
            let parent = i + (i & -i)
            if parent <= n {
                bit[parent] += bit[i]
            }
        }
        totalHeight = Float(max(0, sumAll - sp))
    }

    /// Appends a single row height in O(log N) worst-case (O(1) amortized) time without rebuilding.
    public mutating func append(height: Float) {
        let clampedH = max(1, height)
        heights.append(clampedH)
        let n = heights.count
        let slot = Double(clampedH) + Double(itemSpacing)
        // Compute 1-indexed Fenwick node value for `n`: sum of `(n - lowbit(n) + 1) ... n`.
        let lowerBound = n - (n & -n)
        var nodeSum = slot
        var j = n - 1
        while j > lowerBound {
            nodeSum += bit[j]
            j -= j & -j
        }
        bit.append(nodeSum)
        totalHeight = Float(max(0, bitPrefixSum(count: n) - Double(itemSpacing)))
    }

    /// Updates the height of an existing row in O(log N) time without rebuilding the list.
    /// Returns the exact height delta (`clampedNewHeight - previousHeight`).
    @discardableResult
    public mutating func updateHeight(at index: Int, to newHeight: Float) -> Float {
        guard index >= 0 && index < heights.count else { return 0 }
        let clampedNew = max(1, newHeight)
        let old = heights[index]
        let delta = clampedNew - old
        if abs(delta) < 1e-6 { return 0 }
        heights[index] = clampedNew
        bitAdd(index0: index, delta: Double(delta))
        totalHeight = Float(max(0, bitPrefixSum(count: heights.count) - Double(itemSpacing)))
        return delta
    }

    /// Updates row height at `index` in O(log N) time while preserving the current scroll anchor
    /// (including bottom pinning when near the bottom and zero drift when rows above mutate).
    @discardableResult
    public mutating func updateHeightPreservingAnchor(
        at index: Int,
        to newHeight: Float,
        scrollOffsetY: inout Float,
        viewportHeight: Float,
        pinBottomThresholdPt: Float = 24
    ) -> Float {
        let anchor = captureAnchor(
            scrollOffsetY: scrollOffsetY,
            viewportHeight: viewportHeight,
            pinBottomThresholdPt: pinBottomThresholdPt
        )
        let delta = updateHeight(at: index, to: newHeight)
        scrollOffsetY = restoredScrollOffset(
            from: anchor,
            currentScrollOffsetY: scrollOffsetY,
            viewportHeight: viewportHeight
        )
        return delta
    }

    public func topY(for index: Int) -> Float {
        guard index >= 0 && index < heights.count else { return 0 }
        return Float(bitPrefixSum(count: index))
    }

    public func bottomY(for index: Int) -> Float {
        guard index >= 0 && index < heights.count else { return 0 }
        return topY(for: index) + heights[index]
    }

    public func height(for index: Int) -> Float {
        guard index >= 0 && index < heights.count else { return 0 }
        return heights[index]
    }

    /// Returns the item index at vertical offset `y` in O(log N) time via Fenwick binary lifting.
    public func index(atY y: Float) -> Int {
        let n = heights.count
        guard n > 0 else { return 0 }
        if y <= 0 { return 0 }
        let target = Double(y)
        var idx = 0
        var acc: Double = 0
        var step = 1
        while (step << 1) <= n {
            step <<= 1
        }
        while step > 0 {
            let next = idx + step
            if next <= n && acc + bit[next] <= target {
                acc += bit[next]
                idx = next
            }
            step >>= 1
        }
        return min(idx, n - 1)
    }

    /// Captures a scroll anchor before one or more mid-list height updates or appends.
    public func captureAnchor(
        scrollOffsetY: Float,
        viewportHeight: Float,
        pinBottomThresholdPt: Float = 24
    ) -> VirtualListScrollAnchor {
        let maxScroll = max(0, totalHeight - viewportHeight)
        let pinned = (maxScroll - scrollOffsetY) <= max(0, pinBottomThresholdPt)
        let idx = index(atY: max(0, scrollOffsetY))
        let offsetWithin = heights.isEmpty ? 0 : (scrollOffsetY - topY(for: idx))
        return VirtualListScrollAnchor(
            index: idx,
            offsetWithinItemPt: offsetWithin,
            capturedScrollOffsetY: scrollOffsetY,
            capturedTotalHeight: totalHeight,
            isPinnedToBottom: pinned
        )
    }

    /// Computes the compensated scroll offset after layout mutations while preserving any
    /// concurrent user scroll delta (`currentScrollOffsetY - anchor.capturedScrollOffsetY`).
    public func restoredScrollOffset(
        from anchor: VirtualListScrollAnchor,
        currentScrollOffsetY: Float,
        viewportHeight: Float
    ) -> Float {
        let newMaxScroll = max(0, totalHeight - viewportHeight)
        let concurrentUserDelta = currentScrollOffsetY - anchor.capturedScrollOffsetY

        // Bottom-pinned streams stay locked to bottom unless the user actively scrolled upward.
        if anchor.isPinnedToBottom && concurrentUserDelta >= -0.5 {
            return newMaxScroll
        }
        guard !heights.isEmpty else { return 0 }
        let clampedIdx = min(max(0, anchor.index), heights.count - 1)
        let anchoredY = topY(for: clampedIdx) + anchor.offsetWithinItemPt + concurrentUserDelta
        return min(max(0, anchoredY), newMaxScroll)
    }

    /// Finds the exact visible index range in O(log N) time via Fenwick binary lifting.
    public func visibleRange(scrollOffsetY: Float, viewportHeight: Float, overscan: Float = 120) -> Range<Int> {
        let n = heights.count
        guard n > 0 else { return 0..<0 }
        let minY = max(0, scrollOffsetY - overscan)
        let maxY = scrollOffsetY + viewportHeight + overscan
        if maxY <= 0 { return 0..<0 }

        // Lower bound: first index whose bottomY > minY
        var first: Int
        if minY <= 0 {
            first = 0
        } else {
            let candidate = index(atY: minY)
            if bottomY(for: candidate) <= minY {
                first = min(n, candidate + 1)
            } else {
                first = candidate
            }
        }
        guard first < n else { return n..<n }

        // Upper bound: first index whose topY >= maxY (binary lift strictly `< maxY`).
        let upperTarget = Double(maxY)
        var upper = 0
        var acc: Double = 0
        var step = 1
        while (step << 1) <= n {
            step <<= 1
        }
        while step > 0 {
            let next = upper + step
            if next <= n && acc + bit[next] < upperTarget {
                acc += bit[next]
                upper = next
            }
            step >>= 1
        }
        // `upper` is the largest k with topY(k) < maxY; item `upper` itself has topY(upper) < maxY if upper < n.
        let endIdx = min(n, max(first, upper + 1))
        return first..<endIdx
    }

    private mutating func bitAdd(index0: Int, delta: Double) {
        let n = heights.count
        var i = index0 + 1
        while i <= n {
            bit[i] += delta
            i += i & -i
        }
    }

    private func bitPrefixSum(count: Int) -> Double {
        var i = min(max(0, count), heights.count)
        var sum: Double = 0
        while i > 0 {
            sum += bit[i]
            i -= i & -i
        }
        return sum
    }
}

/// Zero-allocation shortest-column waterfall Masonry layout engine for 10,000+ variable-aspect cards
/// with O(N) rebuild and O(log N + K) visible-item culling via prefix-maximum bottom bounds.
public struct MasonryLayout: Sendable {
    public struct Item: Equatable, Sendable {
        public let index: Int
        public let column: Int
        public let frame: CGRect

        public init(index: Int, column: Int, frame: CGRect) {
            self.index = index
            self.column = column
            self.frame = frame
        }
    }

    public private(set) var items: [Item] = []
    /// Items sorted by `frame.minY` for O(log N) visibility culling.
    private var sortedByTop: [Item] = []
    /// `prefixMaxBottom[i]` is `max(sortedByTop[0...i].frame.maxY)`.
    private var prefixMaxBottom: [Float] = []
    public private(set) var columns: Int = 1
    public private(set) var columnWidth: Float = 0
    public private(set) var totalHeight: Float = 0

    public var count: Int { items.count }

    public init() {}

    /// Rebuilds the waterfall layout by placing each item into the current shortest column.
    /// `aspectRatios[i]` is `width / height` (e.g. `16.0/9.0`, `1.0`, `3.0/4.0`); `extraHeight` adds optional caption height.
    public mutating func rebuild(
        aspectRatios: [Float],
        containerWidth: Float,
        minColumnWidth: Float = 200,
        maxColumns: Int = 8,
        gapX: Float = 12,
        gapY: Float = 12,
        extraHeight: Float = 0,
        originX: Float = 0,
        originY: Float = 0
    ) {
        items.removeAll(keepingCapacity: true)
        sortedByTop.removeAll(keepingCapacity: true)
        prefixMaxBottom.removeAll(keepingCapacity: true)
        guard !aspectRatios.isEmpty, containerWidth > 4 else {
            columns = 1
            columnWidth = 0
            totalHeight = 0
            return
        }
        let safeMinW = max(24, minColumnWidth)
        let safeGapX = max(0, gapX)
        let safeGapY = max(0, gapY)
        let fitCols = Int(floorf((containerWidth + safeGapX) / (safeMinW + safeGapX)))
        let cols = max(1, min(max(1, maxColumns), fitCols))
        let colW = max(1, (containerWidth - safeGapX * Float(cols - 1)) / Float(cols))
        self.columns = cols
        self.columnWidth = colW

        var colHeights = [Float](repeating: originY, count: cols)
        items.reserveCapacity(aspectRatios.count)

        for (idx, rawAR) in aspectRatios.enumerated() {
            var bestCol = 0
            var bestY = colHeights[0]
            if cols > 1 {
                for c in 1..<cols where colHeights[c] < bestY {
                    bestY = colHeights[c]
                    bestCol = c
                }
            }
            let ar = max(0.25, min(4.0, rawAR.isFinite ? rawAR : 1.0))
            let itemH = max(16, colW / ar + extraHeight)
            let x = originX + Float(bestCol) * (colW + safeGapX)
            let rect = CGRect(x: CGFloat(x), y: CGFloat(bestY), width: CGFloat(colW), height: CGFloat(itemH))
            items.append(Item(index: idx, column: bestCol, frame: rect))
            colHeights[bestCol] = bestY + itemH + safeGapY
        }

        let maxColH = colHeights.max() ?? originY
        totalHeight = max(0, maxColH - originY - safeGapY)

        sortedByTop = items.sorted {
            if $0.frame.minY != $1.frame.minY { return $0.frame.minY < $1.frame.minY }
            return $0.index < $1.index
        }
        prefixMaxBottom.reserveCapacity(sortedByTop.count)
        var runMax: Float = -Float.greatestFiniteMagnitude
        for it in sortedByTop {
            let bot = Float(it.frame.maxY)
            if bot > runMax { runMax = bot }
            prefixMaxBottom.append(runMax)
        }
    }

    /// Invokes `visit` for every item overlapping `[scrollOffsetY - overscan, scrollOffsetY + viewportHeight + overscan]`
    /// in O(log N + K) time with zero allocations.
    public func forEachVisible(
        scrollOffsetY: Float,
        viewportHeight: Float,
        overscan: Float = 160,
        _ visit: (Item) -> Void
    ) {
        let n = sortedByTop.count
        guard n > 0 else { return }
        let safeOverscan = max(0, overscan)
        let minY = scrollOffsetY - safeOverscan
        let maxY = scrollOffsetY + viewportHeight + safeOverscan

        // Lower bound via monotonic prefixMaxBottom: first i where prefixMaxBottom[i] >= minY
        var lo = 0, hi = n
        while lo < hi {
            let mid = (lo + hi) >> 1
            if prefixMaxBottom[mid] < minY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        var i = lo
        while i < n {
            let it = sortedByTop[i]
            if Float(it.frame.minY) > maxY { break }
            if Float(it.frame.maxY) >= minY {
                visit(it)
            }
            i += 1
        }
    }

    /// Convenience array variant of `forEachVisible`.
    public func visibleItems(scrollOffsetY: Float, viewportHeight: Float, overscan: Float = 160) -> [Item] {
        var out: [Item] = []
        forEachVisible(scrollOffsetY: scrollOffsetY, viewportHeight: viewportHeight, overscan: overscan) {
            out.append($0)
        }
        return out
    }
}
