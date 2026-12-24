import CoreGraphics
import Foundation

/// Zero-collision edge insets for `ZeroKitCore` layouts (avoids colliding with `SwiftUI.EdgeInsets`
/// in hybrid repos that import both `SwiftUI` and `ZeroKitCore`).
public struct ZKEdgeInsets: Equatable, Sendable {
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

    public static let zero = ZKEdgeInsets()
    public static func all(_ v: Float) -> ZKEdgeInsets { ZKEdgeInsets(top: v, right: v, bottom: v, left: v) }
    public static func xy(_ h: Float, _ v: Float) -> ZKEdgeInsets { ZKEdgeInsets(top: v, right: h, bottom: v, left: h) }

    public var horizontal: Float { left + right }
    public var vertical: Float { top + bottom }
}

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

public struct LayoutBox: Sendable {
    public var id: String?
    public var axis: FlexAxis
    public var gap: Float
    public var padding: ZKEdgeInsets
    public var align: FlexAlign
    public var justify: FlexJustify
    public var width: Float?
    public var height: Float?
    public var minWidth: Float
    public var maxWidth: Float
    public var minHeight: Float
    public var flexGrow: Float
    public var flexShrink: Float
    public var aspectRatio: Float?
    public var alignSelf: FlexAlign?
    public var children: [LayoutBox]

    public init(
        id: String? = nil,
        axis: FlexAxis = .vertical,
        gap: Float = 0,
        padding: ZKEdgeInsets = .zero,
        align: FlexAlign = .stretch,
        justify: FlexJustify = .start,
        width: Float? = nil,
        height: Float? = nil,
        minWidth: Float = 0,
        maxWidth: Float = .greatestFiniteMagnitude,
        minHeight: Float = 0,
        flexGrow: Float = 0,
        flexShrink: Float = 1,
        aspectRatio: Float? = nil,
        alignSelf: FlexAlign? = nil,
        children: [LayoutBox] = []
    ) {
        self.id = id
        self.axis = axis
        self.gap = gap
        self.padding = padding
        self.align = align
        self.justify = justify
        self.width = width
        self.height = height
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.minHeight = minHeight
        self.flexGrow = flexGrow
        self.flexShrink = flexShrink
        self.aspectRatio = aspectRatio
        self.alignSelf = alignSelf
        self.children = children
    }
}

public struct ResolvedRect: Sendable {
    public let id: String?
    public let frame: CGRect
    public let children: [ResolvedRect]

    public func rect(_ id: String) -> CGRect? {
        if self.id == id { return frame }
        for c in children {
            if let found = c.rect(id) { return found }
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

/// Zero-dependency pure-Swift two-pass Flexbox + Grid layout engine.
/// Designed for agent-authored UI: plain Swift arrays, zero `@resultBuilder` type-checker bloat,
/// sub-microsecond solve time, and deterministic ID lookup.
public enum FlexLayout {
    public static func compute(_ root: LayoutBox, in bounds: CGRect) -> ResolvedRect {
        let clampedMaxW = max(root.minWidth, root.maxWidth)
        let rootW = root.width.map { min(clampedMaxW, max(root.minWidth, $0)) }
            ?? min(clampedMaxW, max(root.minWidth, Float(bounds.width)))
        let rootH = root.height.map { max(root.minHeight, $0) }
            ?? max(root.minHeight, Float(bounds.height))
        let frame = CGRect(x: bounds.origin.x, y: bounds.origin.y, width: CGFloat(max(0, rootW)), height: CGFloat(max(0, rootH)))
        return resolve(root, in: frame)
    }

    public static func computeGrid(
        itemCount: Int,
        columns: Int,
        gapX: Float,
        gapY: Float,
        itemHeight: Float,
        in bounds: CGRect
    ) -> [CGRect] {
        guard itemCount > 0, columns > 0 else { return [] }
        let totalGapX = gapX * Float(columns - 1)
        let cellW = max(0, (Float(bounds.width) - totalGapX) / Float(columns))
        let cellH = max(0, itemHeight)
        let stepX = cellW + gapX
        let stepY = cellH + gapY

        var rects: [CGRect] = []
        rects.reserveCapacity(itemCount)
        for i in 0..<itemCount {
            let col = i % columns
            let row = i / columns
            rects.append(CGRect(
                x: bounds.origin.x + CGFloat(Float(col) * stepX),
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
        in bounds: CGRect
    ) -> (columns: Int, rects: [CGRect], totalHeight: Float) {
        guard itemCount > 0, bounds.width > 1 else { return (1, [], 0) }
        let safeMinW = max(16, minColumnWidth)
        let safeGapX = max(0, gapX)
        let safeGapY = max(0, gapY)
        let fitCols = Int(floorf((Float(bounds.width) + safeGapX) / (safeMinW + safeGapX)))
        let cols = max(1, min(max(1, maxColumns), fitCols))
        let cellW = max(1, (Float(bounds.width) - safeGapX * Float(cols - 1)) / Float(cols))
        let cellH = cellW / max(0.1, aspectRatio)
        let rects = computeGrid(itemCount: itemCount, columns: cols, gapX: safeGapX, gapY: safeGapY, itemHeight: cellH, in: bounds)
        let rows = (itemCount + cols - 1) / cols
        let totalH = Float(rows) * cellH + Float(max(0, rows - 1)) * safeGapY
        return (cols, rects, totalH)
    }

    private static func resolve(_ box: LayoutBox, in frame: CGRect) -> ResolvedRect {
        guard !box.children.isEmpty else {
            return ResolvedRect(id: box.id, frame: frame, children: [])
        }
        let innerX = Float(frame.origin.x) + box.padding.left
        let innerY = Float(frame.origin.y) + box.padding.top
        let innerW = max(0, Float(frame.width) - box.padding.horizontal)
        let innerH = max(0, Float(frame.height) - box.padding.vertical)

        let isRow = (box.axis == .horizontal)
        let mainAvail = isRow ? innerW : innerH
        let crossAvail = isRow ? innerH : innerW
        let totalGap = box.gap * Float(max(0, box.children.count - 1))

        var mainSizes = [Float](repeating: 0, count: box.children.count)
        var fixedSum: Float = 0
        var totalGrow: Float = 0
        var totalShrink: Float = 0

        for (i, child) in box.children.enumerated() {
            let base = isRow
                ? (child.width ?? child.minWidth)
                : (child.height ?? child.minHeight)
            mainSizes[i] = max(0, base)
            fixedSum += mainSizes[i]
            totalGrow += max(0, child.flexGrow)
            totalShrink += max(0, child.flexShrink) * mainSizes[i]
        }

        let freeSpace = mainAvail - fixedSum - totalGap
        if freeSpace > 0.01 && totalGrow > 0 {
            for (i, child) in box.children.enumerated() where child.flexGrow > 0 {
                let added = freeSpace * (child.flexGrow / totalGrow)
                let maxM = isRow ? child.maxWidth : .greatestFiniteMagnitude
                let minM = isRow ? child.minWidth : child.minHeight
                mainSizes[i] = min(maxM, max(minM, mainSizes[i] + added))
            }
        } else if freeSpace < -0.01 && totalShrink > 0 {
            let deficit = -freeSpace
            for (i, child) in box.children.enumerated() where child.flexShrink > 0 {
                let share = (child.flexShrink * mainSizes[i]) / totalShrink
                let minM = isRow ? child.minWidth : child.minHeight
                mainSizes[i] = max(minM, mainSizes[i] - deficit * share)
            }
        }

        let usedMain = mainSizes.reduce(0, +) + totalGap
        let leftover = max(0, mainAvail - usedMain)
        var cursor: Float
        var gapStep: Float = box.gap

        switch box.justify {
        case .start:
            cursor = 0
        case .center:
            cursor = leftover * 0.5
        case .end:
            cursor = leftover
        case .spaceBetween:
            cursor = 0
            if box.children.count > 1 {
                gapStep = box.gap + leftover / Float(box.children.count - 1)
            }
        }

        var resolvedChildren: [ResolvedRect] = []
        resolvedChildren.reserveCapacity(box.children.count)

        for (i, child) in box.children.enumerated() {
            let mSize = mainSizes[i]
            let effectiveAlign = child.alignSelf ?? box.align
            let explicitCross = isRow ? child.height : child.width
            let minCross = isRow ? child.minHeight : child.minWidth
            let cSize: Float
            if let exp = explicitCross {
                cSize = max(minCross, exp)
            } else if let ar = child.aspectRatio, ar > 0.01 {
                cSize = max(minCross, isRow ? (mSize / ar) : (mSize * ar))
            } else if effectiveAlign == .stretch {
                cSize = max(minCross, crossAvail)
            } else {
                cSize = max(minCross, min(crossAvail, isRow ? 32 : innerW))
            }

            let crossOffset: Float
            switch effectiveAlign {
            case .start, .stretch: crossOffset = 0
            case .center: crossOffset = (crossAvail - cSize) * 0.5
            case .end: crossOffset = crossAvail - cSize
            }

            let childFrame: CGRect
            if isRow {
                childFrame = CGRect(
                    x: CGFloat(innerX + cursor),
                    y: CGFloat(innerY + crossOffset),
                    width: CGFloat(mSize),
                    height: CGFloat(cSize)
                )
            } else {
                childFrame = CGRect(
                    x: CGFloat(innerX + crossOffset),
                    y: CGFloat(innerY + cursor),
                    width: CGFloat(cSize),
                    height: CGFloat(mSize)
                )
            }
            resolvedChildren.append(resolve(child, in: childFrame))
            cursor += mSize + gapStep
        }

        return ResolvedRect(id: box.id, frame: frame, children: resolvedChildren)
    }
}

/// O(log N) prefix-sum virtualizer for 10,000+ variable-height rows with zero per-frame allocations.
public struct VirtualListLayout: Sendable {
    /// `offsets[i]` is the top Y of item `i`; `offsets[count]` is total content height.
    public private(set) var offsets: [Float] = [0]
    public private(set) var itemSpacing: Float = 0

    public var count: Int { max(0, offsets.count - 1) }
    public var totalHeight: Float { offsets.last ?? 0 }

    public init() {}

    public mutating func rebuild(heights: [Float], spacing: Float = 0) {
        self.itemSpacing = spacing
        offsets.removeAll(keepingCapacity: true)
        offsets.reserveCapacity(heights.count + 1)
        var y: Float = 0
        offsets.append(0)
        for (i, h) in heights.enumerated() {
            y += max(1, h)
            if i + 1 < heights.count {
                y += spacing
            }
            offsets.append(y)
        }
    }

    /// Appends a single row height in O(1) time without rebuilding the entire prefix-sum table.
    public mutating func append(height: Float) {
        let clampedH = max(1, height)
        if count == 0 {
            offsets = [0, clampedH]
            return
        }
        let prevEnd = offsets[offsets.count - 1]
        offsets[offsets.count - 1] = prevEnd + itemSpacing
        offsets.append(prevEnd + itemSpacing + clampedH)
    }

    public func topY(for index: Int) -> Float {
        guard index >= 0 && index < count else { return 0 }
        return offsets[index]
    }

    public func height(for index: Int) -> Float {
        guard index >= 0 && index < count else { return 0 }
        let span = offsets[index + 1] - offsets[index]
        return index + 1 < count ? max(1, span - itemSpacing) : max(1, span)
    }

    /// Binary searches the exact visible index range in O(log N) time.
    public func visibleRange(scrollOffsetY: Float, viewportHeight: Float, overscan: Float = 120) -> Range<Int> {
        let n = count
        guard n > 0 else { return 0..<0 }
        let minY = max(0, scrollOffsetY - overscan)
        let maxY = scrollOffsetY + viewportHeight + overscan

        // Lower bound: first index whose bottom > minY
        var lo = 0, hi = n
        while lo < hi {
            let mid = (lo + hi) >> 1
            if offsets[mid + 1] <= minY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let first = min(lo, n)

        // Upper bound: first index whose top > maxY
        lo = first
        hi = n
        while lo < hi {
            let mid = (lo + hi) >> 1
            if offsets[mid] < maxY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return first..<min(lo, n)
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
