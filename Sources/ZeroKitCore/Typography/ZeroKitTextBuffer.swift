import Foundation

/// High-performance, platform-pure UTF-16 Piece-Table text buffer for editing multi-megabyte
/// documents (10 MB+ / 100,000+ lines) at 120 Hz with zero full-document string copies.
///
/// Architecture:
/// - `original`: immutable UTF-16 code units loaded once on `init` (never copied on edit).
/// - `added`: append-only UTF-16 storage for all insertions during the editing session.
/// - `pieces`: ordered descriptor table pointing into `original` or `added`, each caching its
///   own newline (`\n`) count for fast line navigation and viewport-only text extraction.
/// - Undo / redo snapshots store only the compact `[Piece]` table (`O(pieces)` bytes) rather than
///   duplicating multi-megabyte document text.
/// Compatibility alias for `TextBuffer`.

public final class TextBuffer {
    public enum BufferSource: Sendable, Equatable {
        case original
        case added
    }

    public struct Piece: Sendable, Equatable {
        public var source: BufferSource
        public var start: Int
        public var length: Int
        public var lineBreaks: Int

        @inline(__always)
        public init(source: BufferSource, start: Int, length: Int, lineBreaks: Int) {
            self.source = source
            self.start = start
            self.length = length
            self.lineBreaks = lineBreaks
        }
    }

    private struct Snapshot {
        let pieces: [Piece]
        let utf16Length: Int
        let lineBreakCount: Int
    }

    private static let newlineUTF16: UInt16 = 0x000A // '\n'

    private let original: [UInt16]
    private let originalNewlines: [Int]
    private var added: [UInt16] = []
    private var addedNewlines: [Int] = []
    private var pieces: [Piece] = [] {
        didSet { prefixIndexDirty = true }
    }
    // Cached O(log P) cumulative prefix sums rebuilt lazily whenever `pieces` mutates
    private var pieceUTF16Ends: [Int] = []
    private var pieceLineEnds: [Int] = []
    private var prefixIndexDirty: Bool = true

    /// Total length in UTF-16 code units (matches `NSString.length` / `NSTextInputClient` / CoreText 1:1).
    public private(set) var utf16Length: Int = 0

    /// Total number of `\n` line breaks in the buffer.
    public private(set) var lineBreakCount: Int = 0

    /// Total number of logical lines (`lineBreakCount + 1`, always `>= 1`).
    public var lineCount: Int { lineBreakCount + 1 }

    /// Current number of piece-table entries (compact even after thousands of edits).
    public var pieceCount: Int { pieces.count }

    /// Monotonically incremented on every mutation, undo, or redo (ideal for layout cache invalidation).
    public private(set) var editVersion: UInt64 = 0

    public var maxUndoDepth: Int = 200
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public init(_ initialText: String = "") {
        let units = Array(initialText.utf16)
        self.original = units
        var nlIdx: [Int] = []
        if !units.isEmpty {
            nlIdx.reserveCapacity(max(16, units.count / 48))
            for i in units.indices where units[i] == Self.newlineUTF16 {
                nlIdx.append(i)
            }
            self.originalNewlines = nlIdx
            self.pieces = [Piece(source: .original, start: 0, length: units.count, lineBreaks: nlIdx.count)]
            self.utf16Length = units.count
            self.lineBreakCount = nlIdx.count
        } else {
            self.originalNewlines = []
        }
    }

    // MARK: - Internal Helpers (O(log L) Indexed Newline Queries)

    /// Index of first element in sorted `arr` that is `>= target`.
    @inline(__always)
    private static func lowerBound(_ arr: [Int], _ target: Int) -> Int {
        var lo = 0, hi = arr.count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if arr[mid] < target { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    @inline(__always)
    private func newlineArray(for source: BufferSource) -> [Int] {
        switch source {
        case .original: return originalNewlines
        case .added: return addedNewlines
        }
    }

    @inline(__always)
    private func countNewlines(source: BufferSource, start: Int, length: Int) -> Int {
        guard length > 0 else { return 0 }
        let arr = newlineArray(for: source)
        let lo = Self.lowerBound(arr, start)
        let hi = Self.lowerBound(arr, start + length)
        return max(0, hi - lo)
    }

    /// Returns the index in the source buffer of the `k`-th newline (`0`-based) inside `start..<(start + length)`.
    @inline(__always)
    private func kthNewlineSourceIndex(source: BufferSource, start: Int, k: Int) -> Int? {
        let arr = newlineArray(for: source)
        let lo = Self.lowerBound(arr, start)
        let pos = lo + k
        guard pos >= 0 && pos < arr.count else { return nil }
        return arr[pos]
    }

    /// Returns the index in the source buffer of the last newline strictly before `limit` within `start..<limit`.
    @inline(__always)
    private func lastNewlineSourceIndex(source: BufferSource, start: Int, before limit: Int) -> Int? {
        let arr = newlineArray(for: source)
        let hi = Self.lowerBound(arr, limit)
        guard hi > 0 else { return nil }
        let candidate = arr[hi - 1]
        return candidate >= start ? candidate : nil
    }

    @inline(__always)
    private func codeUnit(source: BufferSource, index: Int) -> UInt16 {
        switch source {
        case .original: return original[index]
        case .added: return added[index]
        }
    }

    private func pushUndoSnapshot() {
        undoStack.append(Snapshot(pieces: pieces, utf16Length: utf16Length, lineBreakCount: lineBreakCount))
        if maxUndoDepth > 0 && undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll(keepingCapacity: true)
    }

    private func ensurePrefixIndex() {
        guard prefixIndexDirty else { return }
        pieceUTF16Ends.removeAll(keepingCapacity: true)
        pieceLineEnds.removeAll(keepingCapacity: true)
        pieceUTF16Ends.reserveCapacity(pieces.count)
        pieceLineEnds.reserveCapacity(pieces.count)
        var accU = 0
        var accL = 0
        for p in pieces {
            accU += p.length
            accL += p.lineBreaks
            pieceUTF16Ends.append(accU)
            pieceLineEnds.append(accL)
        }
        prefixIndexDirty = false
    }

    /// Finds the piece index and offset within that piece for a document UTF-16 offset `0...utf16Length` in O(log P).
    private func locate(utf16Offset target: Int) -> (pieceIndex: Int, offsetInPiece: Int) {
        if target <= 0 || pieces.isEmpty { return (0, 0) }
        if target >= utf16Length {
            let lastIdx = pieces.count - 1
            return (lastIdx, pieces[lastIdx].length)
        }
        ensurePrefixIndex()
        var lo = 0
        var hi = pieceUTF16Ends.count - 1
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if pieceUTF16Ends[mid] <= target {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let startOffset = lo > 0 ? pieceUTF16Ends[lo - 1] : 0
        return (lo, target - startOffset)
    }

    /// Returns the UTF-16 code unit at `utf16Offset`, or `nil` if out of bounds.
    public func codeUnit(atUTF16 offset: Int) -> UInt16? {
        guard offset >= 0, offset < utf16Length else { return nil }
        let (pIdx, off) = locate(utf16Offset: offset)
        let p = pieces[pIdx]
        return codeUnit(source: p.source, index: p.start + off)
    }

    /// Snaps a UTF-16 offset away from the middle of a UTF-16 surrogate pair so edits never corrupt emoji/non-BMP scalars.
    public func snapToUnicodeScalarBoundary(_ rawOffset: Int) -> Int {
        let clamped = max(0, min(utf16Length, rawOffset))
        guard clamped > 0, clamped < utf16Length else { return clamped }
        if let cu = codeUnit(atUTF16: clamped), (0xDC00...0xDFFF).contains(cu),
           let prev = codeUnit(atUTF16: clamped - 1), (0xD800...0xDBFF).contains(prev) {
            return clamped - 1
        }
        return clamped
    }

    /// Snaps a UTF-16 offset forward across a trailing surrogate so range upper bounds never split a surrogate pair.
    public func snapUpperBoundToUnicodeScalarBoundary(_ rawOffset: Int) -> Int {
        let clamped = max(0, min(utf16Length, rawOffset))
        guard clamped > 0, clamped < utf16Length else { return clamped }
        if let cu = codeUnit(atUTF16: clamped), (0xDC00...0xDFFF).contains(cu),
           let prev = codeUnit(atUTF16: clamped - 1), (0xD800...0xDBFF).contains(prev) {
            return min(utf16Length, clamped + 1)
        }
        return clamped
    }

    // MARK: - Editing (Insert / Delete / Replace)

    /// Inserts `text` at UTF-16 offset `offset` (clamped and snapped to a valid Unicode scalar boundary).
    public func insert(_ text: String, atUTF16 offset: Int, recordUndo: Bool = true) {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return }
        if recordUndo {
            pushUndoSnapshot()
        } else {
            redoStack.removeAll(keepingCapacity: true)
        }
        let safeOffset = snapToUnicodeScalarBoundary(offset)
        insertUnits(units, atUTF16: safeOffset)
        editVersion &+= 1
    }

    /// Deletes the UTF-16 half-open range `utf16Range` (normalized to complete Unicode scalar boundaries).
    public func delete(utf16Range rawRange: Range<Int>, recordUndo: Bool = true) {
        guard !rawRange.isEmpty else { return }
        let lo = snapToUnicodeScalarBoundary(rawRange.lowerBound)
        let hi = max(lo, snapUpperBoundToUnicodeScalarBoundary(rawRange.upperBound))
        guard hi > lo else { return }
        if recordUndo {
            pushUndoSnapshot()
        } else {
            redoStack.removeAll(keepingCapacity: true)
        }
        deleteUnits(lo..<hi)
        editVersion &+= 1
    }

    /// Atomically replaces `utf16Range` with `text` as a single undoable edit (scalar-boundary safe).
    /// When `recordUndo` is `false` (provisional IME composition), `preserveRedo` keeps prior redo history intact.
    public func replace(utf16Range rawRange: Range<Int>, with text: String, recordUndo: Bool = true, preserveRedo: Bool = false) {
        let lo = snapToUnicodeScalarBoundary(rawRange.lowerBound)
        let hi: Int = rawRange.isEmpty ? lo : max(lo, snapUpperBoundToUnicodeScalarBoundary(rawRange.upperBound))
        let units = Array(text.utf16)
        guard hi > lo || !units.isEmpty else { return }
        if recordUndo {
            pushUndoSnapshot()
        } else if !preserveRedo {
            redoStack.removeAll(keepingCapacity: true)
        }
        if hi > lo {
            deleteUnits(lo..<hi)
        }
        if !units.isEmpty {
            insertUnits(units, atUTF16: lo)
        }
        editVersion &+= 1
    }

    private func insertUnits(_ units: [UInt16], atUTF16 offset: Int) {
        let addStart = added.count
        added.append(contentsOf: units)
        let addLen = units.count
        var addNL = 0
        for i in 0..<addLen where units[i] == Self.newlineUTF16 {
            addedNewlines.append(addStart + i)
            addNL += 1
        }
        let newPiece = Piece(source: .added, start: addStart, length: addLen, lineBreaks: addNL)

        if pieces.isEmpty {
            pieces.append(newPiece)
            utf16Length += addLen
            lineBreakCount += addNL
            return
        }

        // Fast path: append at end of document — coalesce directly into last `.added` piece if contiguous.
        if offset == utf16Length {
            let lastIdx = pieces.count - 1
            if pieces[lastIdx].source == .added && (pieces[lastIdx].start + pieces[lastIdx].length == addStart) {
                pieces[lastIdx].length += addLen
                pieces[lastIdx].lineBreaks += addNL
            } else {
                pieces.append(newPiece)
            }
            utf16Length += addLen
            lineBreakCount += addNL
            return
        }

        let (pIdx, off) = locate(utf16Offset: offset)
        if off == 0 {
            // Coalesce with preceding `.added` piece if its tail is immediately before `addStart`.
            if pIdx > 0,
               pieces[pIdx - 1].source == .added,
               pieces[pIdx - 1].start + pieces[pIdx - 1].length == addStart {
                pieces[pIdx - 1].length += addLen
                pieces[pIdx - 1].lineBreaks += addNL
            } else {
                pieces.insert(newPiece, at: pIdx)
            }
        } else if off == pieces[pIdx].length {
            if pieces[pIdx].source == .added && (pieces[pIdx].start + pieces[pIdx].length == addStart) {
                pieces[pIdx].length += addLen
                pieces[pIdx].lineBreaks += addNL
            } else {
                pieces.insert(newPiece, at: pIdx + 1)
            }
        } else {
            let orig = pieces[pIdx]
            let leftLen = off
            let rightLen = orig.length - off
            let leftNL = countNewlines(source: orig.source, start: orig.start, length: leftLen)
            let rightNL = orig.lineBreaks - leftNL
            let left = Piece(source: orig.source, start: orig.start, length: leftLen, lineBreaks: leftNL)
            let right = Piece(source: orig.source, start: orig.start + leftLen, length: rightLen, lineBreaks: rightNL)
            pieces.replaceSubrange(pIdx...pIdx, with: [left, newPiece, right])
        }

        utf16Length += addLen
        lineBreakCount += addNL
    }

    private func deleteUnits(_ range: Range<Int>) {
        let lo = range.lowerBound
        let hi = range.upperBound
        let deleteLen = hi - lo
        guard deleteLen > 0, !pieces.isEmpty else { return }

        var newPieces: [Piece] = []
        newPieces.reserveCapacity(pieces.count + 1)
        var acc = 0
        var removedNL = 0

        for piece in pieces {
            let pStart = acc
            let pEnd = acc + piece.length
            acc = pEnd

            if pEnd <= lo || pStart >= hi {
                newPieces.append(piece)
                continue
            }
            if pStart >= lo && pEnd <= hi {
                removedNL += piece.lineBreaks
                continue
            }

            // Partial overlap
            let keepLeftLen = max(0, lo - pStart)
            let keepRightLen = max(0, pEnd - hi)
            var keptNL = 0

            if keepLeftLen > 0 {
                let leftNL = countNewlines(source: piece.source, start: piece.start, length: keepLeftLen)
                keptNL += leftNL
                newPieces.append(Piece(source: piece.source, start: piece.start, length: keepLeftLen, lineBreaks: leftNL))
            }
            if keepRightLen > 0 {
                let rightStart = piece.start + (piece.length - keepRightLen)
                let rightNL = countNewlines(source: piece.source, start: rightStart, length: keepRightLen)
                keptNL += rightNL
                newPieces.append(Piece(source: piece.source, start: rightStart, length: keepRightLen, lineBreaks: rightNL))
            }
            removedNL += max(0, piece.lineBreaks - keptNL)
        }

        pieces = newPieces
        utf16Length -= deleteLen
        lineBreakCount -= removedNL
    }

    // MARK: - Undo / Redo (O(pieces) Snapshots)

    @discardableResult
    public func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(Snapshot(pieces: pieces, utf16Length: utf16Length, lineBreakCount: lineBreakCount))
        pieces = prev.pieces
        utf16Length = prev.utf16Length
        lineBreakCount = prev.lineBreakCount
        editVersion &+= 1
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(Snapshot(pieces: pieces, utf16Length: utf16Length, lineBreakCount: lineBreakCount))
        pieces = next.pieces
        utf16Length = next.utf16Length
        lineBreakCount = next.lineBreakCount
        editVersion &+= 1
        return true
    }

    public func clearHistory() {
        undoStack.removeAll(keepingCapacity: false)
        redoStack.removeAll(keepingCapacity: false)
    }

    // MARK: - Viewport-Only Text Extraction & Line Queries

    /// Extracts only the UTF-16 slice in `utf16Range` without materializing the rest of the document (O(log P + K)).
    public func substring(utf16Range rawRange: Range<Int>) -> String {
        let lo = max(0, min(utf16Length, rawRange.lowerBound))
        let hi = max(lo, min(utf16Length, rawRange.upperBound))
        guard hi > lo, !pieces.isEmpty else { return "" }

        ensurePrefixIndex()
        var out: [UInt16] = []
        out.reserveCapacity(hi - lo)
        let (startPiece, _) = locate(utf16Offset: lo)
        for i in startPiece..<pieces.count {
            let piece = pieces[i]
            let pEnd = pieceUTF16Ends[i]
            let pStart = pEnd - piece.length
            if pStart >= hi { break }
            let sliceStart = max(0, lo - pStart)
            let sliceEnd = min(piece.length, hi - pStart)
            let srcStart = piece.start + sliceStart
            let srcEnd = piece.start + sliceEnd
            switch piece.source {
            case .original: out.append(contentsOf: original[srcStart..<srcEnd])
            case .added: out.append(contentsOf: added[srcStart..<srcEnd])
            }
        }
        return String(decoding: out, as: UTF16.self)
    }

    /// Materializes the entire buffer as a Swift `String` (intended for file save / export).
    public func fullString() -> String {
        substring(utf16Range: 0..<utf16Length)
    }

    /// Returns the UTF-16 start offset of 0-based `lineIndex` (`0..<lineCount`) in `O(log P + log L)`.
    public func lineStartOffset(forLine lineIndex: Int) -> Int {
        let targetLine = max(0, min(lineCount - 1, lineIndex))
        if targetLine == 0 || pieces.isEmpty { return 0 }

        ensurePrefixIndex()
        var lo = 0
        var hi = pieceLineEnds.count - 1
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if pieceLineEnds[mid] < targetLine {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let linesBefore = lo > 0 ? pieceLineEnds[lo - 1] : 0
        let pieceStartUTF16 = lo > 0 ? pieceUTF16Ends[lo - 1] : 0
        let piece = pieces[lo]
        let k = targetLine - linesBefore - 1
        if k >= 0,
           let nlSrc = kthNewlineSourceIndex(source: piece.source, start: piece.start, k: k),
           nlSrc < piece.start + piece.length {
            return pieceStartUTF16 + (nlSrc - piece.start) + 1
        }
        return utf16Length
    }

    /// Returns the UTF-16 range of 0-based `lineIndex`, excluding any trailing `\n` or `\r\n`.
    public func lineRange(forLine lineIndex: Int) -> Range<Int> {
        let clamped = max(0, min(lineCount - 1, lineIndex))
        let start = lineStartOffset(forLine: clamped)
        if clamped == lineCount - 1 {
            return start..<utf16Length
        }
        let nextStart = lineStartOffset(forLine: clamped + 1)
        var end = max(start, nextStart - 1)
        if end > start, let prevCR = codeUnit(atUTF16: end - 1), prevCR == 0x000D {
            end -= 1
        }
        return start..<end
    }

    /// Extracts the text of 0-based `lineIndex` (excluding trailing `\n`) without touching other lines.
    public func lineText(forLine lineIndex: Int) -> String {
        substring(utf16Range: lineRange(forLine: lineIndex))
    }

    /// Converts a UTF-16 document offset to 0-based `(line, column)` in `O(log P + log L)`.
    public func lineAndColumn(forUTF16Offset rawOffset: Int) -> (line: Int, column: Int) {
        let offset = max(0, min(utf16Length, rawOffset))
        guard !pieces.isEmpty, offset > 0 else { return (line: 0, column: 0) }
        ensurePrefixIndex()
        let (pIdx, localLen) = locate(utf16Offset: offset)
        let linesBefore = pIdx > 0 ? pieceLineEnds[pIdx - 1] : 0
        let piece = pieces[pIdx]
        let nlInside = localLen > 0 ? countNewlines(source: piece.source, start: piece.start, length: localLen) : 0
        let line = linesBefore + nlInside
        let lineStart = lineStartOffset(forLine: line)
        return (line: line, column: max(0, offset - lineStart))
    }

    /// Converts 0-based `(line, column)` (clamped to that line's length) back to a UTF-16 document offset.
    public func utf16Offset(line: Int, column: Int) -> Int {
        let range = lineRange(forLine: line)
        let col = max(0, min(range.count, column))
        return range.lowerBound + col
    }

    // MARK: - Grapheme-Cluster Boundary Helpers (Line-Scoped, Never Truncates Clusters)

    /// Extracts the enclosing line slice around `offset` (including any trailing `\n` boundary),
    /// capped to a generous ±16,384 UTF-16 unit window for pathological single-line multi-MB files.
    private func graphemeWindow(around offset: Int) -> (start: Int, slice: String) {
        let clamped = max(0, min(utf16Length, offset))
        let lc = lineAndColumn(forUTF16Offset: clamped)
        let lr = lineRange(forLine: lc.line)
        let lineEndWithNL = min(utf16Length, lr.upperBound + (lr.upperBound < utf16Length ? 1 : 0))
        let maxHalf = 16384
        let winStart = snapToUnicodeScalarBoundary(max(lr.lowerBound, clamped - maxHalf))
        var winEnd = min(lineEndWithNL, clamped + maxHalf)
        if winEnd < utf16Length, snapToUnicodeScalarBoundary(winEnd) < winEnd {
            winEnd = min(utf16Length, winEnd + 1)
        }
        return (winStart, substring(utf16Range: winStart..<winEnd))
    }

    /// Snaps a UTF-16 offset downward to the start of its enclosing Unicode extended grapheme cluster
    /// (preserving surrogate pairs, ZWJ emoji sequences like 👨‍👩‍👧‍👦, flags, skin tones, and combining marks).
    public func snapToGraphemeBoundary(_ rawOffset: Int) -> Int {
        let clamped = max(0, min(utf16Length, rawOffset))
        if clamped == 0 || clamped == utf16Length { return clamped }
        let (winStart, slice) = graphemeWindow(around: clamped)
        let localTarget = clamped - winStart
        var utf16Cursor = 0
        for ch in slice {
            let len = ch.utf16.count
            if localTarget < utf16Cursor + len {
                return winStart + utf16Cursor
            }
            utf16Cursor += len
        }
        return clamped
    }

    /// Snaps an upper-bound UTF-16 offset upward to the end of its enclosing grapheme cluster when inside one.
    public func snapUpperBoundToGraphemeBoundary(_ rawOffset: Int) -> Int {
        let clamped = max(0, min(utf16Length, rawOffset))
        if clamped == 0 || clamped == utf16Length { return clamped }
        let (winStart, slice) = graphemeWindow(around: clamped)
        let localTarget = clamped - winStart
        var utf16Cursor = 0
        for ch in slice {
            let len = ch.utf16.count
            if localTarget == utf16Cursor {
                return winStart + utf16Cursor
            }
            if localTarget < utf16Cursor + len {
                return min(utf16Length, winStart + utf16Cursor + len)
            }
            utf16Cursor += len
        }
        return clamped
    }

    /// Returns the UTF-16 start offset of the extended grapheme cluster immediately preceding `rawOffset`.
    public func previousGraphemeBoundary(beforeUTF16 rawOffset: Int) -> Int {
        let clamped = max(0, min(utf16Length, rawOffset))
        if clamped == 0 { return 0 }
        // Stepping back from offset 0 of a line crosses the preceding '\n' (or '\r\n' as one CRLF grapheme) cleanly
        if let prevUnit = codeUnit(atUTF16: clamped - 1), prevUnit == Self.newlineUTF16 {
            if clamped >= 2, let cr = codeUnit(atUTF16: clamped - 2), cr == 0x000D {
                return clamped - 2
            }
            return clamped - 1
        }
        let (winStart, slice) = graphemeWindow(around: clamped)
        let localTarget = clamped - winStart
        var prevBoundary = 0
        var utf16Cursor = 0
        for ch in slice {
            let len = ch.utf16.count
            if utf16Cursor + len >= localTarget {
                return winStart + utf16Cursor
            }
            utf16Cursor += len
            prevBoundary = utf16Cursor
        }
        return winStart + prevBoundary
    }

    /// Returns the UTF-16 end offset of the extended grapheme cluster starting at or enclosing `rawOffset`.
    public func nextGraphemeBoundary(afterUTF16 rawOffset: Int) -> Int {
        let clamped = max(0, min(utf16Length, rawOffset))
        if clamped >= utf16Length { return utf16Length }
        let (winStart, slice) = graphemeWindow(around: clamped)
        let localTarget = clamped - winStart
        var utf16Cursor = 0
        for ch in slice {
            let len = ch.utf16.count
            if utf16Cursor + len > localTarget {
                return min(utf16Length, winStart + utf16Cursor + len)
            }
            utf16Cursor += len
        }
        return min(utf16Length, clamped + 1)
    }
}
