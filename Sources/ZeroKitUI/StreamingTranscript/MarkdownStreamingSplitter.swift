import Foundation

/// Result of scanning a streaming Markdown string for a safe top-level block split point.
public enum StableStreamingSplitResult: Equatable, Sendable {
    /// Safe UTF-8 byte offset where top-level block parsing of `prefix` + `suffix`
    /// produces the exact same block stream as parsing the full document.
    case split(utf8Offset: Int)
    /// Input requires full re-parse (e.g., invalid start offset or `\r` line endings).
    case fallbackFullParse
}

/// Pure-Swift UTF-8 incremental streaming Markdown splitter.
///
/// Instead of re-parsing an entire 5,000-token assistant message on every arriving token,
/// call `findStableStreamingSplitUTF8Offset(_:fromUTF8Offset:)` starting from the previously
/// committed stable offset. Completed paragraphs, fenced code blocks, `<thinking>` blocks,
/// horizontal rules, GFM pipe tables, and blockquotes before the returned byte offset can be
/// cached permanently while only the active streaming tail is re-parsed.
public enum MarkdownStreamingSplitter {
    /// Scans `source` from a previously verified top-level UTF-8 byte offset (`fromUTF8Offset`)
    /// and returns the latest top-level blank-line boundary where splitting `source` into
    /// `prefix` and `suffix` preserves identical block structure.
    public static func findStableStreamingSplitUTF8Offset(
        _ source: String,
        fromUTF8Offset startOffset: Int = 0
    ) -> StableStreamingSplitResult {
        let utf8 = source.utf8
        guard startOffset >= 0, startOffset <= utf8.count else {
            return .fallbackFullParse
        }
        guard startOffset < utf8.count else {
            return .split(utf8Offset: startOffset)
        }

        struct LineSpan {
            let start: String.Index
            let end: String.Index
            let hasNewline: Bool
            let nextUTF8Offset: Int
        }

        let startIdx = utf8.index(utf8.startIndex, offsetBy: startOffset)
        var lines: [LineSpan] = []
        lines.reserveCapacity(32)

        var curIdx = startIdx
        var curOffset = startOffset
        let endIdx = utf8.endIndex
        while curIdx < endIdx {
            let lineStart = curIdx
            var scanIdx = curIdx
            var scanOffset = curOffset
            var foundNewline = false
            while scanIdx < endIdx {
                let b = utf8[scanIdx]
                if b == 0x0D { // CR -> bail out so CRLF normalization never diverges from UTF-8 slicing
                    return .fallbackFullParse
                }
                if b == 0x0A {
                    foundNewline = true
                    break
                }
                scanIdx = utf8.index(after: scanIdx)
                scanOffset += 1
            }
            let lineEnd = scanIdx
            let nextOffset: Int
            let nextIdx: String.Index
            if foundNewline {
                nextIdx = utf8.index(after: lineEnd)
                nextOffset = scanOffset + 1
            } else {
                nextIdx = endIdx
                nextOffset = scanOffset
            }
            lines.append(LineSpan(
                start: lineStart,
                end: lineEnd,
                hasNewline: foundNewline,
                nextUTF8Offset: nextOffset
            ))
            curIdx = nextIdx
            curOffset = nextOffset
        }

        @inline(__always)
        func trimHorizontalWS(_ sub: Substring) -> Substring {
            var s = sub.startIndex
            var e = sub.endIndex
            let u = source.utf8
            while s < e {
                let b = u[s]
                if b == 0x20 || b == 0x09 {
                    s = u.index(after: s)
                } else {
                    break
                }
            }
            while e > s {
                let prev = u.index(before: e)
                let b = u[prev]
                if b == 0x20 || b == 0x09 {
                    e = prev
                } else {
                    break
                }
            }
            let asciiTrimmed = source[s..<e]
            if asciiTrimmed.isEmpty { return asciiTrimmed }
            let firstB = u[s]
            let lastB = u[u.index(before: e)]
            if firstB >= 0x80 || lastB >= 0x80 {
                return Substring(String(asciiTrimmed).trimmingCharacters(in: .whitespaces))
            }
            return asciiTrimmed
        }

        @inline(__always)
        func thinkingOpenTag(in trimmed: Substring) -> String? {
            if trimmed.hasPrefix("<thinking>") { return "<thinking>" }
            if trimmed.hasPrefix("<think>") { return "<think>" }
            return nil
        }

        var seenNonEmpty = (startOffset > 0)
        var lastSafeSplitOffset = startOffset
        var i = 0
        while i < lines.count {
            let span = lines[i]
            let lineSub = source[span.start..<span.end]
            let trimmed = trimHorizontalWS(lineSub)

            // 1. Fenced code block (``` ... ```)
            if trimmed.hasPrefix("```") {
                seenNonEmpty = true
                i += 1
                while i < lines.count {
                    let cl = source[lines[i].start..<lines[i].end]
                    if trimHorizontalWS(cl).hasPrefix("```") {
                        i += 1
                        break
                    }
                    i += 1
                }
                continue
            }

            // 2. Thinking block (<thinking>...</thinking> or <think>...</think>)
            if let openTag = thinkingOpenTag(in: trimmed) {
                seenNonEmpty = true
                let closeTag = (openTag == "<thinking>") ? "</thinking>" : "</think>"
                let afterOpen = trimmed.dropFirst(openTag.count)
                if afterOpen.range(of: closeTag) != nil {
                    i += 1
                } else {
                    i += 1
                    while i < lines.count {
                        let tl = source[lines[i].start..<lines[i].end]
                        if tl.range(of: closeTag) != nil {
                            i += 1
                            break
                        }
                        i += 1
                    }
                }
                continue
            }

            // 3. Top-level blank line breaks paragraphs and establishes a safe commit boundary
            if trimmed.isEmpty {
                if seenNonEmpty && span.hasNewline {
                    lastSafeSplitOffset = span.nextUTF8Offset
                }
                i += 1
                continue
            }

            // 4. Horizontal rule (---, ***, ___)
            if isHorizontalRule(trimmed) {
                seenNonEmpty = true
                i += 1
                continue
            }

            // 5. GFM pipe table (consumes header + delimiter + up to 32 rows)
            if trimmed.contains("|"),
               i + 1 < lines.count,
               isTableDelimiterRow(source[lines[i + 1].start..<lines[i + 1].end]),
               hasTableCells(trimmed) {
                seenNonEmpty = true
                i += 2
                var rowCount = 0
                while i < lines.count && rowCount < 32 {
                    let rowTrimmed = trimHorizontalWS(source[lines[i].start..<lines[i].end])
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") || !hasTableCells(rowTrimmed) {
                        break
                    }
                    rowCount += 1
                    i += 1
                }
                continue
            }

            // 6. Blockquote (> ...)
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                seenNonEmpty = true
                i += 1
                while i < lines.count {
                    let qt = trimHorizontalWS(source[lines[i].start..<lines[i].end])
                    if qt.hasPrefix("> ") || qt == ">" {
                        i += 1
                    } else {
                        break
                    }
                }
                continue
            }

            // 7. Headings, lists, or paragraph lines
            seenNonEmpty = true
            i += 1
        }

        return .split(utf8Offset: lastSafeSplitOffset)
    }

    /// Convenience helper that slices `source` into `(stablePrefix, activeTail, nextStableOffset)`
    /// or returns `nil` if a full parse fallback is required.
    public static func splitStableAndTail(
        _ source: String,
        fromUTF8Offset startOffset: Int = 0
    ) -> (stablePrefix: Substring, activeTail: Substring, nextStableOffset: Int)? {
        guard case .split(let offset) = findStableStreamingSplitUTF8Offset(source, fromUTF8Offset: startOffset) else {
            return nil
        }
        let splitIdx = source.utf8.index(source.utf8.startIndex, offsetBy: offset)
        return (source[..<splitIdx], source[splitIdx...], offset)
    }

    // MARK: - Block Classification Helpers

    private static func isHorizontalRule(_ trimmed: Substring) -> Bool {
        var marker: Character?
        var count = 0
        for ch in trimmed {
            if ch == " " || ch == "\t" { continue }
            if ch == "-" || ch == "*" || ch == "_" {
                if let m = marker, m != ch { return false }
                marker = ch
                count += 1
            } else {
                return false
            }
        }
        return count >= 3
    }

    private static func hasTableCells(_ trimmed: Substring) -> Bool {
        let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
        return !stripped.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func isTableDelimiterRow(_ rawLine: Substring) -> Bool {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
        let cells = stripped.split(separator: "|", omittingEmptySubsequences: false)
        guard !cells.isEmpty else { return false }
        for cell in cells {
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { return false }
            var dashCount = 0
            for (idx, ch) in c.enumerated() {
                if ch == "-" {
                    dashCount += 1
                } else if ch == ":" && (idx == 0 || idx == c.count - 1) {
                    continue
                } else {
                    return false
                }
            }
            if dashCount < 1 { return false }
        }
        return true
    }
}
