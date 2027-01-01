import CoreGraphics
import Foundation
import ZeroKitCore

/// Exact styled glyph run inside a `SelectableLine` (supports mixed bold/italic/padded inline code chips).
public struct SelectableRun: Sendable {
    public let text: String
    /// Leading X offset of this run relative to `SelectableLine.rectPt.minX`.
    public let xOffsetPt: CGFloat
    /// Total advance width occupied by this run (including inline chip padding).
    public let widthPt: CGFloat
    /// Inner leading inset where glyphs actually begin inside the run (e.g. `5 pt` for inline code chips).
    public let textInsetPt: CGFloat
    public let role: FontRole
    public let sizePt: CGFloat

    public init(
        text: String,
        xOffsetPt: CGFloat,
        widthPt: CGFloat,
        textInsetPt: CGFloat = 0,
        role: FontRole,
        sizePt: CGFloat
    ) {
        self.text = text
        self.xOffsetPt = xOffsetPt
        self.widthPt = widthPt
        self.textInsetPt = textInsetPt
        self.role = role
        self.sizePt = sizePt
    }
}

/// Read-only cross-line selectable text region with stable `(blockIndex, utf16Offset)` document coordinates and `⌘F` find support.
public struct SelectableLine: Sendable {
    public let blockID: String
    public let blockIndex: Int
    public let lineOrdinal: Int
    /// UTF-16 offset of this line's first character within its block's plain text (`nil` auto-accumulates per `blockIndex`).
    public let blockUTF16Start: Int?
    public let text: String
    public let rectPt: CGRect
    public let role: FontRole
    public let sizePt: CGFloat
    public let trailingJoin: LineJoinSeparator
    /// Optional per-segment styled run geometry for pixel-exact hit-testing across mixed fonts & code chips.
    public let runs: [SelectableRun]

    public init(
        blockID: String,
        blockIndex: Int = 0,
        lineOrdinal: Int,
        blockUTF16Start: Int? = nil,
        text: String,
        rectPt: CGRect,
        role: FontRole,
        sizePt: CGFloat,
        trailingJoin: LineJoinSeparator = .newline,
        runs: [SelectableRun] = []
    ) {
        self.blockID = blockID
        self.blockIndex = blockIndex
        self.lineOrdinal = lineOrdinal
        self.blockUTF16Start = blockUTF16Start
        self.text = text
        self.rectPt = rectPt
        self.role = role
        self.sizePt = sizePt
        self.trailingJoin = trailingJoin
        self.runs = runs
    }
}

/// Stable document-coordinate anchor surviving virtualization scrolling and line re-wrapping.
public struct TextSelectionAnchor: Equatable, Comparable, Sendable {
    public let blockIndex: Int
    public let utf16Offset: Int

    public init(blockIndex: Int, utf16Offset: Int) {
        self.blockIndex = blockIndex
        self.utf16Offset = utf16Offset
    }

    public static func < (lhs: TextSelectionAnchor, rhs: TextSelectionAnchor) -> Bool {
        if lhs.blockIndex != rhs.blockIndex { return lhs.blockIndex < rhs.blockIndex }
        return lhs.utf16Offset < rhs.utf16Offset
    }
}

public final class NativeTextSelection {
    private struct RegisteredLine {
        let line: SelectableLine
        let resolvedBlockUTF16Start: Int
        let utf16Length: Int
    }

    private var entries: [RegisteredLine] = []
    private var nextAutoOffsetByBlock: [Int: Int] = [:]
    private var cachedBlockTexts: [Int: String] = [:]

    public var lines: [SelectableLine] { entries.map(\.line) }
    public var anchor: TextSelectionAnchor?
    public var head: TextSelectionAnchor?
    public var isDragging: Bool = false
    public var searchQuery: String = ""

    public init() {}

    public func beginFrame() {
        entries.removeAll(keepingCapacity: true)
        nextAutoOffsetByBlock.removeAll(keepingCapacity: true)
    }

    public func register(_ line: SelectableLine) {
        let len = (line.text as NSString).length
        let start = line.blockUTF16Start ?? (nextAutoOffsetByBlock[line.blockIndex] ?? 0)
        entries.append(RegisteredLine(line: line, resolvedBlockUTF16Start: start, utf16Length: len))
        let sepLen = (line.trailingJoin.separatorString as NSString).length
        nextAutoOffsetByBlock[line.blockIndex] = start + len + sepLen
    }

    public var hasSelection: Bool {
        guard let a = anchor, let h = head else { return false }
        return a != h
    }

    public func clear() {
        anchor = nil
        head = nil
        isDragging = false
        cachedBlockTexts.removeAll(keepingCapacity: true)
    }

    public func beginDrag(at pointPt: CGPoint, atlas: GlyphAtlas) -> Bool {
        guard let hit = hitAnchor(at: pointPt, atlas: atlas) else {
            clear()
            return false
        }
        cachedBlockTexts.removeAll(keepingCapacity: true)
        anchor = hit
        head = hit
        isDragging = true
        snapshotVisibleSelectedBlocks()
        return true
    }

    public func updateDrag(at pointPt: CGPoint, atlas: GlyphAtlas) {
        guard isDragging, let hit = hitAnchor(at: pointPt, atlas: atlas) else { return }
        head = hit
        snapshotVisibleSelectedBlocks()
    }

    public func endDrag() {
        isDragging = false
        snapshotVisibleSelectedBlocks()
    }

    /// Resolves the word directly under `pointPt` (in view points) along with its document anchors and bounding rect.
    public func wordAt(pointPt: CGPoint, atlas: GlyphAtlas) -> (word: String, anchor: TextSelectionAnchor, head: TextSelectionAnchor, rectPt: CGRect)? {
        for entry in entries {
            let line = entry.line
            guard line.rectPt.insetBy(dx: -4, dy: -2).contains(pointPt) else { continue }
            let ns = line.text as NSString
            guard ns.length > 0 else { continue }
            var idx = characterIndex(in: line, atLocalXPt: pointPt.x - line.rectPt.minX, atlas: atlas)
            if idx >= ns.length { idx = ns.length - 1 }
            guard idx >= 0 else { continue }

            func isWordUnit(_ u: unichar) -> Bool {
                guard let sc = UnicodeScalar(u) else { return false }
                return CharacterSet.alphanumerics.contains(sc) || u == 95 || u == 45 // '_' or '-'
            }

            if !isWordUnit(ns.character(at: idx)) {
                if idx > 0 && isWordUnit(ns.character(at: idx - 1)) {
                    idx -= 1
                } else if idx + 1 < ns.length && isWordUnit(ns.character(at: idx + 1)) {
                    idx += 1
                } else {
                    return nil
                }
            }

            var start = idx
            while start > 0 && isWordUnit(ns.character(at: start - 1)) { start -= 1 }
            var end = idx + 1
            while end < ns.length && isWordUnit(ns.character(at: end)) { end += 1 }
            guard end > start else { continue }

            let word = ns.substring(with: NSRange(location: start, length: end - start))
            let x0 = xOffset(in: line, utf16Index: start, atlas: atlas)
            let x1 = xOffset(in: line, utf16Index: end, atlas: atlas)
            let rect = CGRect(
                x: line.rectPt.minX + min(x0, x1),
                y: line.rectPt.minY,
                width: max(4, abs(x1 - x0)),
                height: line.rectPt.height
            )
            let a = TextSelectionAnchor(blockIndex: line.blockIndex, utf16Offset: entry.resolvedBlockUTF16Start + start)
            let h = TextSelectionAnchor(blockIndex: line.blockIndex, utf16Offset: entry.resolvedBlockUTF16Start + end)
            return (word, a, h, rect)
        }
        return nil
    }

    /// Selects the word under `pointPt` (for double-click, right-click Look Up, and Force Click) and returns its text and rect.
    @discardableResult
    public func selectWord(at pointPt: CGPoint, atlas: GlyphAtlas) -> (word: String, rectPt: CGRect)? {
        guard let found = wordAt(pointPt: pointPt, atlas: atlas) else { return nil }
        cachedBlockTexts.removeAll(keepingCapacity: true)
        anchor = found.anchor
        head = found.head
        isDragging = false
        snapshotVisibleSelectedBlocks()
        return (found.word, found.rectPt)
    }

    private func snapshotVisibleSelectedBlocks() {
        guard let a = anchor, let h = head else { return }
        let lo = min(a, h)
        let hi = max(a, h)
        var byBlock: [Int: [RegisteredLine]] = [:]
        for e in entries where e.line.blockIndex >= lo.blockIndex && e.line.blockIndex <= hi.blockIndex {
            byBlock[e.line.blockIndex, default: []].append(e)
        }
        for (bIdx, list) in byBlock {
            cachedBlockTexts[bIdx] = assembleBlockText(from: list)
        }
    }

    private func assembleBlockText(from list: [RegisteredLine]) -> String {
        let sorted = list.sorted { $0.resolvedBlockUTF16Start < $1.resolvedBlockUTF16Start }
        var out = ""
        for (i, item) in sorted.enumerated() {
            out += item.line.text
            if i + 1 < sorted.count {
                out += item.line.trailingJoin.separatorString
            }
        }
        return out
    }

    /// Resolves selected text across virtualized blocks using stable document `(blockIndex, utf16Offset)` coordinates.
    /// Copies the entire requested block range without silent truncation (unless an explicit `maxBlocks` cap is passed).
    public func selectedText(resolveBlockText: ((Int) -> String?)? = nil, maxBlocks: Int? = nil) -> String {
        guard let a = anchor, let h = head, a != h else { return "" }
        let lo = min(a, h)
        let hi = max(a, h)

        var visibleByBlock: [Int: [RegisteredLine]] = [:]
        for e in entries where e.line.blockIndex >= lo.blockIndex && e.line.blockIndex <= hi.blockIndex {
            visibleByBlock[e.line.blockIndex, default: []].append(e)
        }

        let endBlock: Int
        if let cap = maxBlocks {
            endBlock = min(hi.blockIndex, lo.blockIndex + max(0, cap - 1))
        } else {
            endBlock = hi.blockIndex
        }
        var pieces: [String] = []
        pieces.reserveCapacity(min(1024, endBlock - lo.blockIndex + 1))

        for bIdx in lo.blockIndex...endBlock {
            let fullText: String?
            if let resolved = resolveBlockText?(bIdx) {
                fullText = resolved
            } else if let vis = visibleByBlock[bIdx], !vis.isEmpty {
                fullText = assembleBlockText(from: vis)
            } else {
                fullText = cachedBlockTexts[bIdx]
            }
            guard let blockText = fullText, !blockText.isEmpty else { continue }
            let ns = blockText as NSString
            let s = (bIdx == lo.blockIndex) ? max(0, min(ns.length, lo.utf16Offset)) : 0
            let e = (bIdx == hi.blockIndex) ? max(0, min(ns.length, hi.utf16Offset)) : ns.length
            if e > s {
                pieces.append(ns.substring(with: NSRange(location: s, length: e - s)))
            }
        }
        return pieces.joined(separator: "\n")
    }

    private func xOffset(in line: SelectableLine, utf16Index: Int, atlas: GlyphAtlas) -> CGFloat {
        guard !line.runs.isEmpty else {
            return atlas.xOffset(in: line.text, utf16Index: utf16Index, role: line.role, sizePt: line.sizePt)
        }
        var cursor = 0
        for run in line.runs {
            let runLen = (run.text as NSString).length
            if utf16Index <= cursor {
                return run.xOffsetPt + run.textInsetPt
            }
            if utf16Index < cursor + runLen {
                let local = utf16Index - cursor
                return run.xOffsetPt + run.textInsetPt + atlas.xOffset(in: run.text, utf16Index: local, role: run.role, sizePt: run.sizePt)
            }
            if utf16Index == cursor + runLen {
                return run.xOffsetPt + run.textInsetPt + atlas.xOffset(in: run.text, utf16Index: runLen, role: run.role, sizePt: run.sizePt)
            }
            cursor += runLen
        }
        if let last = line.runs.last {
            return last.xOffsetPt + last.widthPt
        }
        return 0
    }

    private func characterIndex(in line: SelectableLine, atLocalXPt localX: CGFloat, atlas: GlyphAtlas) -> Int {
        guard !line.runs.isEmpty else {
            return atlas.characterIndex(in: line.text, atXPt: localX, role: line.role, sizePt: line.sizePt)
        }
        var cursor = 0
        for (idx, run) in line.runs.enumerated() {
            let runLen = (run.text as NSString).length
            let runEndX = run.xOffsetPt + run.widthPt
            if localX <= runEndX || idx == line.runs.count - 1 {
                let glyphLocalX = max(0, localX - run.xOffsetPt - run.textInsetPt)
                let localIdx = atlas.characterIndex(in: run.text, atXPt: glyphLocalX, role: run.role, sizePt: run.sizePt)
                return cursor + localIdx
            }
            cursor += runLen
        }
        return cursor
    }

    public func selectionRects(atlas: GlyphAtlas) -> [CGRect] {
        guard let a = anchor, let h = head, a != h else { return [] }
        let lo = min(a, h)
        let hi = max(a, h)
        var rects: [CGRect] = []
        for entry in entries {
            let line = entry.line
            if line.blockIndex < lo.blockIndex || line.blockIndex > hi.blockIndex { continue }
            let lineStart = entry.resolvedBlockUTF16Start
            let lineEnd = lineStart + entry.utf16Length
            if line.blockIndex == lo.blockIndex && lineEnd <= lo.utf16Offset { continue }
            if line.blockIndex == hi.blockIndex && lineStart >= hi.utf16Offset { continue }

            let s = (line.blockIndex == lo.blockIndex) ? max(0, min(entry.utf16Length, lo.utf16Offset - lineStart)) : 0
            let e = (line.blockIndex == hi.blockIndex) ? max(0, min(entry.utf16Length, hi.utf16Offset - lineStart)) : entry.utf16Length
            guard e > s else { continue }
            let x0 = xOffset(in: line, utf16Index: s, atlas: atlas)
            let x1 = xOffset(in: line, utf16Index: e, atlas: atlas)
            rects.append(CGRect(
                x: line.rectPt.minX + min(x0, x1),
                y: line.rectPt.minY,
                width: max(4, abs(x1 - x0)),
                height: line.rectPt.height
            ))
        }
        return rects
    }

    public func searchMatchRects(atlas: GlyphAtlas) -> [CGRect] {
        guard !searchQuery.isEmpty else { return [] }
        var rects: [CGRect] = []
        let q = searchQuery
        for entry in entries {
            let line = entry.line
            let ns = line.text as NSString
            var searchRange = NSRange(location: 0, length: ns.length)
            while searchRange.length > 0 {
                let found = ns.range(of: q, options: [.caseInsensitive], range: searchRange)
                if found.location == NSNotFound { break }
                let x0 = xOffset(in: line, utf16Index: found.location, atlas: atlas)
                let x1 = xOffset(in: line, utf16Index: found.location + found.length, atlas: atlas)
                rects.append(CGRect(
                    x: line.rectPt.minX + min(x0, x1),
                    y: line.rectPt.minY,
                    width: max(4, abs(x1 - x0)),
                    height: line.rectPt.height
                ))
                let nextLoc = found.location + max(1, found.length)
                searchRange = NSRange(location: nextLoc, length: max(0, ns.length - nextLoc))
            }
        }
        return rects
    }

    private func hitAnchor(at pt: CGPoint, atlas: GlyphAtlas) -> TextSelectionAnchor? {
        for entry in entries {
            let line = entry.line
            if line.rectPt.insetBy(dx: -4, dy: -2).contains(pt) {
                let offset = characterIndex(in: line, atLocalXPt: pt.x - line.rectPt.minX, atlas: atlas)
                return TextSelectionAnchor(blockIndex: line.blockIndex, utf16Offset: entry.resolvedBlockUTF16Start + offset)
            }
        }
        return nil
    }
}
