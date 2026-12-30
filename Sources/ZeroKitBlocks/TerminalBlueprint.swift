import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

// MARK: - Pure-Swift VT100 / xterm-256color / 24-bit TrueColor Terminal Emulator

/// Single character cell in the pure-Metal terminal grid.
public struct ZeroKitTerminalCell: Equatable, Sendable {
    public static let defaultFg = SIMD4<Float>(0.88, 0.90, 0.94, 1.0)
    public static let defaultBg = SIMD4<Float>(0.0, 0.0, 0.0, 0.0)

    public var char: String
    public var fg: SIMD4<Float>
    public var bg: SIMD4<Float>
    public var bold: Bool
    public var dim: Bool
    public var inverse: Bool
    public var underline: Bool

    public init(
        char: String = " ",
        fg: SIMD4<Float> = ZeroKitTerminalCell.defaultFg,
        bg: SIMD4<Float> = ZeroKitTerminalCell.defaultBg,
        bold: Bool = false,
        dim: Bool = false,
        inverse: Bool = false,
        underline: Bool = false
    ) {
        self.char = char
        self.fg = fg
        self.bg = bg
        self.bold = bold
        self.dim = dim
        self.inverse = inverse
        self.underline = underline
    }
}

/// Semantic command block captured via `OSC 133;A/B/C/D[;exitCode]` shell integration markers.
public struct ZeroKitTerminalCommandBlock: Equatable, Sendable {
    public let id: UInt64
    public let promptAbsRow: Int
    public var outputAbsRow: Int?
    public var endAbsRow: Int?
    public var exitCode: Int?
    public var cwd: String?

    public init(
        id: UInt64,
        promptAbsRow: Int,
        outputAbsRow: Int? = nil,
        endAbsRow: Int? = nil,
        exitCode: Int? = nil,
        cwd: String? = nil
    ) {
        self.id = id
        self.promptAbsRow = promptAbsRow
        self.outputAbsRow = outputAbsRow
        self.endAbsRow = endAbsRow
        self.exitCode = exitCode
        self.cwd = cwd
    }
}

/// Immutable snapshot of terminal state for 120 Hz Metal rendering.
public struct ZeroKitTerminalSnapshot: Sendable {
    public let cols: Int
    public let rows: Int
    public let lines: [[ZeroKitTerminalCell]]
    public let cursorRow: Int
    public let cursorCol: Int
    public let cursorVisible: Bool
    public let title: String
    public let scrollbackCount: Int
    public let baseAbsRow: Int
    public let commandBlocks: [ZeroKitTerminalCommandBlock]
    public let currentWorkingDirectory: String?
}

/// Thread-safe, AppKit-free VT100 / xterm-256color / 24-bit TrueColor terminal emulator
/// with bounded ring scrollback, alternate screen buffer (`?1049h/l`), and `OSC 133` command blocks.
public final class ZeroKitTerminalEmulator: @unchecked Sendable {
    private enum ParserState {
        case ground
        case escape
        case csi
        case osc
        case oscEsc
    }

    private struct SGRStyle {
        var fg: SIMD4<Float> = ZeroKitTerminalCell.defaultFg
        var bg: SIMD4<Float> = ZeroKitTerminalCell.defaultBg
        var bold: Bool = false
        var dim: Bool = false
        var inverse: Bool = false
        var underline: Bool = false

        mutating func reset() {
            fg = ZeroKitTerminalCell.defaultFg
            bg = ZeroKitTerminalCell.defaultBg
            bold = false
            dim = false
            inverse = false
            underline = false
        }

        func cell(_ char: String = " ") -> ZeroKitTerminalCell {
            ZeroKitTerminalCell(
                char: char,
                fg: fg,
                bg: bg,
                bold: bold,
                dim: dim,
                inverse: inverse,
                underline: underline
            )
        }
    }

    private struct ScrollbackRing {
        private var storage: [[ZeroKitTerminalCell]] = []
        private var head: Int = 0
        private(set) var count: Int = 0
        let capacity: Int

        init(capacity: Int) {
            self.capacity = max(0, capacity)
            self.storage.reserveCapacity(min(self.capacity, 256))
        }

        @discardableResult
        mutating func append(_ line: [ZeroKitTerminalCell]) -> Bool {
            guard capacity > 0 else { return true }
            if storage.count < capacity {
                storage.append(line)
                count = storage.count
                return false
            }
            storage[head] = line
            head = (head + 1) % capacity
            count = capacity
            return true
        }

        mutating func removeAll() {
            storage.removeAll(keepingCapacity: true)
            head = 0
            count = 0
        }

        func allLines() -> [[ZeroKitTerminalCell]] {
            guard count > 0 else { return [] }
            if storage.count < capacity || head == 0 {
                return Array(storage.prefix(count))
            }
            return Array(storage[head..<capacity]) + Array(storage[0..<head])
        }
    }

    private let lock = NSLock()
    private var cols: Int
    private var rows: Int
    private var screen: [[ZeroKitTerminalCell]]
    private var savedPrimaryScreen: ([[ZeroKitTerminalCell]], Int, Int)?
    private var isAlternateScreen: Bool = false
    private var scrollback: ScrollbackRing
    private var baseAbsRow: Int = 0
    private var cursorRow: Int = 0
    private var cursorCol: Int = 0
    private var pendingWrap: Bool = false
    private var cursorVisible: Bool = true
    private var title: String = "zerokit-shell"
    private var cwd: String? = "~/ZeroKit"
    private var style = SGRStyle()
    private var state: ParserState = .ground
    private var csiBuf: String = ""
    private var oscBuf: String = ""
    private var pendingUTF8: [UInt8] = []
    private var nextBlockID: UInt64 = 1
    private var commandBlocks: [ZeroKitTerminalCommandBlock] = []
    private var activeBlockIndex: Int?

    public init(cols: Int = 92, rows: Int = 26, scrollbackCapacity: Int = 2000) {
        self.cols = max(20, cols)
        self.rows = max(4, rows)
        self.scrollback = ScrollbackRing(capacity: scrollbackCapacity)
        self.screen = Self.blankGrid(rows: self.rows, cols: self.cols)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        screen = Self.blankGrid(rows: rows, cols: cols)
        savedPrimaryScreen = nil
        isAlternateScreen = false
        scrollback.removeAll()
        baseAbsRow = 0
        cursorRow = 0
        cursorCol = 0
        pendingWrap = false
        cursorVisible = true
        style.reset()
        state = .ground
        csiBuf.removeAll(keepingCapacity: true)
        oscBuf.removeAll(keepingCapacity: true)
        pendingUTF8.removeAll(keepingCapacity: true)
        commandBlocks.removeAll(keepingCapacity: true)
        activeBlockIndex = nil
    }

    private static func resizedGrid(
        _ source: [[ZeroKitTerminalCell]],
        rows r: Int,
        cols c: Int
    ) -> [[ZeroKitTerminalCell]] {
        var next = Self.blankGrid(rows: r, cols: c)
        let copyR = min(r, source.count)
        for row in 0..<copyR {
            let copyC = min(c, source[row].count)
            for col in 0..<copyC {
                next[row][col] = source[row][col]
            }
        }
        return next
    }

    public func resize(cols newCols: Int, rows newRows: Int) {
        lock.lock()
        defer { lock.unlock() }
        let c = max(20, newCols)
        let r = max(4, newRows)
        guard c != cols || r != rows else { return }
        cols = c
        rows = r
        screen = Self.resizedGrid(screen, rows: r, cols: c)
        if let (saved, savedRow, savedCol) = savedPrimaryScreen {
            savedPrimaryScreen = (
                Self.resizedGrid(saved, rows: r, cols: c),
                min(savedRow, r - 1),
                min(savedCol, c - 1)
            )
        }
        cursorRow = min(cursorRow, rows - 1)
        cursorCol = min(cursorCol, cols - 1)
        pendingWrap = false
    }

    public func feed(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        if !pendingUTF8.isEmpty {
            let stray = String(decoding: pendingUTF8, as: UTF8.self)
            pendingUTF8.removeAll(keepingCapacity: true)
            for scalar in stray.unicodeScalars {
                processScalar(scalar)
            }
        }
        for scalar in text.unicodeScalars {
            processScalar(scalar)
        }
    }

    public func feed(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        pendingUTF8.append(contentsOf: data)
        let splitIndex = Self.completeUTF8PrefixEnd(in: pendingUTF8)
        guard splitIndex > 0 else { return }
        let decoded = String(decoding: pendingUTF8[0..<splitIndex], as: UTF8.self)
        if splitIndex == pendingUTF8.count {
            pendingUTF8.removeAll(keepingCapacity: true)
        } else {
            pendingUTF8.removeFirst(splitIndex)
        }
        for scalar in decoded.unicodeScalars {
            processScalar(scalar)
        }
    }

    /// Explicitly flushes any trailing incomplete UTF-8 byte sequence at end-of-stream as `U+FFFD`.
    public func flushPendingUTF8() {
        lock.lock()
        defer { lock.unlock() }
        guard !pendingUTF8.isEmpty else { return }
        let stray = String(decoding: pendingUTF8, as: UTF8.self)
        pendingUTF8.removeAll(keepingCapacity: true)
        for scalar in stray.unicodeScalars {
            processScalar(scalar)
        }
    }

    /// Returns the index just past the last complete UTF-8 byte sequence, preserving any trailing
    /// valid incomplete 1..3-byte multi-byte prefix (including RFC 3629 second-byte bounds) for the next `feed(_ data:)` chunk.
    private static func completeUTF8PrefixEnd(in bytes: [UInt8]) -> Int {
        let count = bytes.count
        guard count > 0 else { return 0 }
        let scanStart = max(0, count - 3)
        var leadIdx = count - 1
        while leadIdx > scanStart && (bytes[leadIdx] & 0xC0) == 0x80 {
            leadIdx -= 1
        }
        let lead = bytes[leadIdx]
        let expectedLen: Int
        if lead < 0x80 {
            expectedLen = 1
        } else if lead >= 0xC2 && lead <= 0xDF {
            expectedLen = 2
        } else if lead >= 0xE0 && lead <= 0xEF {
            expectedLen = 3
        } else if lead >= 0xF0 && lead <= 0xF4 {
            expectedLen = 4
        } else {
            return count
        }
        let avail = count - leadIdx
        guard expectedLen > 1 && avail < expectedLen else { return count }
        for i in (leadIdx + 1)..<count {
            if (bytes[i] & 0xC0) != 0x80 { return count }
        }
        // Validate RFC 3629 restricted second-byte ranges so already-invalid prefixes flush immediately.
        if avail >= 2 {
            let b1 = bytes[leadIdx + 1]
            if lead == 0xE0 && b1 < 0xA0 { return count }
            if lead == 0xED && b1 >= 0xA0 { return count }
            if lead == 0xF0 && b1 < 0x90 { return count }
            if lead == 0xF4 && b1 >= 0x90 { return count }
        }
        return leadIdx
    }

    public func snapshot() -> ZeroKitTerminalSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let sb = isAlternateScreen ? [] : scrollback.allLines()
        var all: [[ZeroKitTerminalCell]] = []
        all.reserveCapacity(sb.count + screen.count)
        all.append(contentsOf: sb)
        all.append(contentsOf: screen)
        return ZeroKitTerminalSnapshot(
            cols: cols,
            rows: rows,
            lines: all,
            cursorRow: cursorRow,
            cursorCol: cursorCol,
            cursorVisible: cursorVisible,
            title: title,
            scrollbackCount: sb.count,
            baseAbsRow: baseAbsRow,
            commandBlocks: isAlternateScreen ? [] : commandBlocks,
            currentWorkingDirectory: cwd
        )
    }

    // MARK: - Parser State Machine

    private var currentAbsRow: Int {
        baseAbsRow + scrollback.count + cursorRow
    }

    private func processScalar(_ scalar: UnicodeScalar) {
        let v = scalar.value
        switch state {
        case .ground:
            switch v {
            case 0x1B: // ESC
                state = .escape
            case 0x0D: // CR
                cursorCol = 0
                pendingWrap = false
            case 0x0A, 0x0B, 0x0C: // LF / VT / FF
                lineFeed()
            case 0x08: // BS
                pendingWrap = false
                cursorCol = max(0, cursorCol - 1)
            case 0x09: // TAB
                pendingWrap = false
                let nextTab = ((cursorCol / 8) + 1) * 8
                cursorCol = min(cols - 1, nextTab)
            case 0x07: // BEL
                break
            default:
                if v >= 0x20 {
                    putCharacter(String(scalar))
                }
            }

        case .escape:
            if v == 0x5B { // '[' -> CSI
                csiBuf.removeAll(keepingCapacity: true)
                state = .csi
            } else if v == 0x5D { // ']' -> OSC
                oscBuf.removeAll(keepingCapacity: true)
                state = .osc
            } else if v == 0x63 { // 'c' -> RIS reset
                style.reset()
                screen = Self.blankGrid(rows: rows, cols: cols)
                cursorRow = 0
                cursorCol = 0
                pendingWrap = false
                state = .ground
            } else {
                state = .ground
            }

        case .csi:
            if v >= 0x40 && v <= 0x7E {
                executeCSI(final: Character(scalar), paramsRaw: csiBuf)
                state = .ground
            } else if csiBuf.count < 128 {
                csiBuf.unicodeScalars.append(scalar)
            }

        case .osc:
            if v == 0x07 { // BEL terminates OSC
                executeOSC(oscBuf)
                state = .ground
            } else if v == 0x1B {
                state = .oscEsc
            } else if oscBuf.count < 512 {
                oscBuf.unicodeScalars.append(scalar)
            }

        case .oscEsc:
            if v == 0x5C { // ST (`ESC \`)
                executeOSC(oscBuf)
            }
            state = .ground
        }
    }

    private func putCharacter(_ ch: String) {
        if pendingWrap {
            cursorCol = 0
            lineFeed()
            pendingWrap = false
        }
        screen[cursorRow][cursorCol] = style.cell(ch)
        if cursorCol + 1 >= cols {
            pendingWrap = true
        } else {
            cursorCol += 1
        }
    }

    private func lineFeed() {
        pendingWrap = false
        if cursorRow + 1 < rows {
            cursorRow += 1
        } else {
            scrollUp(lines: 1)
        }
    }

    private func scrollUp(lines count: Int) {
        let n = min(rows, max(1, count))
        for _ in 0..<n {
            let evicted = screen.removeFirst()
            if !isAlternateScreen {
                if scrollback.append(evicted) {
                    baseAbsRow += 1
                    commandBlocks.removeAll { ($0.endAbsRow ?? $0.promptAbsRow) < baseAbsRow }
                }
            }
            screen.append(Array(repeating: ZeroKitTerminalCell(), count: cols))
        }
    }

    private func executeCSI(final: Character, paramsRaw: String) {
        let isPrivate = paramsRaw.hasPrefix("?")
        let stripped = isPrivate ? String(paramsRaw.dropFirst()) : paramsRaw
        let parts = stripped.isEmpty ? [] : stripped.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let p0 = parts.first ?? 0
        let p1 = parts.count > 1 ? parts[1] : 0

        if isPrivate {
            if final == "h" || final == "l" {
                let enable = (final == "h")
                for code in parts {
                    switch code {
                    case 25:
                        cursorVisible = enable
                    case 1049:
                        if enable && !isAlternateScreen {
                            savedPrimaryScreen = (screen, cursorRow, cursorCol)
                            isAlternateScreen = true
                            screen = Self.blankGrid(rows: rows, cols: cols)
                            cursorRow = 0
                            cursorCol = 0
                            pendingWrap = false
                        } else if !enable && isAlternateScreen {
                            isAlternateScreen = false
                            if let (saved, r, c) = savedPrimaryScreen {
                                if saved.count == rows && saved.first?.count == cols {
                                    screen = saved
                                } else {
                                    screen = Self.resizedGrid(saved, rows: rows, cols: cols)
                                }
                                cursorRow = min(r, rows - 1)
                                cursorCol = min(c, cols - 1)
                            }
                            savedPrimaryScreen = nil
                            pendingWrap = false
                        }
                    default:
                        break
                    }
                }
            }
            return
        }

        switch final {
        case "A": // CUU
            pendingWrap = false
            cursorRow = max(0, cursorRow - max(1, p0))
        case "B": // CUD
            pendingWrap = false
            cursorRow = min(rows - 1, cursorRow + max(1, p0))
        case "C": // CUF
            pendingWrap = false
            cursorCol = min(cols - 1, cursorCol + max(1, p0))
        case "D": // CUB
            pendingWrap = false
            cursorCol = max(0, cursorCol - max(1, p0))
        case "G": // CHA
            pendingWrap = false
            cursorCol = min(cols - 1, max(0, max(1, p0) - 1))
        case "H", "f": // CUP
            pendingWrap = false
            cursorRow = min(rows - 1, max(0, max(1, p0) - 1))
            cursorCol = min(cols - 1, max(0, max(1, p1) - 1))
        case "J": // ED
            switch p0 {
            case 0:
                for c in cursorCol..<cols { screen[cursorRow][c] = style.cell() }
                if cursorRow + 1 < rows {
                    for r in (cursorRow + 1)..<rows {
                        screen[r] = Array(repeating: style.cell(), count: cols)
                    }
                }
            case 1:
                for r in 0..<cursorRow { screen[r] = Array(repeating: style.cell(), count: cols) }
                for c in 0...cursorCol { screen[cursorRow][c] = style.cell() }
            case 2, 3:
                screen = Self.blankGrid(rows: rows, cols: cols)
                if p0 == 3 && !isAlternateScreen { scrollback.removeAll() }
            default:
                break
            }
        case "K": // EL
            switch p0 {
            case 0:
                for c in cursorCol..<cols { screen[cursorRow][c] = style.cell() }
            case 1:
                for c in 0...cursorCol { screen[cursorRow][c] = style.cell() }
            case 2:
                screen[cursorRow] = Array(repeating: style.cell(), count: cols)
            default:
                break
            }
        case "S": // SU
            scrollUp(lines: max(1, p0))
        case "m": // SGR
            applySGR(parts.isEmpty ? [0] : parts)
        default:
            break
        }
    }

    private func applySGR(_ codes: [Int]) {
        var i = 0
        while i < codes.count {
            let c = codes[i]
            switch c {
            case 0: style.reset()
            case 1: style.bold = true
            case 2: style.dim = true
            case 4: style.underline = true
            case 7: style.inverse = true
            case 22: style.bold = false; style.dim = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 30...37: style.fg = Self.ansi16Color(c - 30)
            case 39: style.fg = ZeroKitTerminalCell.defaultFg
            case 40...47: style.bg = Self.ansi16Color(c - 40)
            case 49: style.bg = ZeroKitTerminalCell.defaultBg
            case 90...97: style.fg = Self.ansi16Color(8 + (c - 90))
            case 100...107: style.bg = Self.ansi16Color(8 + (c - 100))
            case 38, 48:
                let isFg = (c == 38)
                if i + 2 < codes.count && codes[i + 1] == 5 {
                    let col = Self.ansi256Color(codes[i + 2])
                    if isFg { style.fg = col } else { style.bg = col }
                    i += 2
                } else if i + 4 < codes.count && codes[i + 1] == 2 {
                    let col = SIMD4<Float>(
                        Float(min(255, max(0, codes[i + 2]))) / 255.0,
                        Float(min(255, max(0, codes[i + 3]))) / 255.0,
                        Float(min(255, max(0, codes[i + 4]))) / 255.0,
                        1.0
                    )
                    if isFg { style.fg = col } else { style.bg = col }
                    i += 4
                }
            default:
                break
            }
            i += 1
        }
    }

    private func executeOSC(_ payload: String) {
        guard let semi = payload.firstIndex(of: ";") else { return }
        let code = String(payload[..<semi])
        let rest = String(payload[payload.index(after: semi)...])
        switch code {
        case "0", "2":
            title = rest
        case "7":
            if let url = URL(string: rest), url.isFileURL {
                cwd = url.path
            } else {
                cwd = rest
            }
        case "133":
            guard !isAlternateScreen else { return }
            let fields = rest.split(separator: ";").map(String.init)
            guard let marker = fields.first else { return }
            switch marker {
            case "A":
                let block = ZeroKitTerminalCommandBlock(id: nextBlockID, promptAbsRow: currentAbsRow, cwd: cwd)
                nextBlockID += 1
                commandBlocks.append(block)
                activeBlockIndex = commandBlocks.count - 1
            case "C":
                if let idx = activeBlockIndex, idx < commandBlocks.count {
                    commandBlocks[idx].outputAbsRow = currentAbsRow
                }
            case "D":
                if let idx = activeBlockIndex, idx < commandBlocks.count {
                    commandBlocks[idx].endAbsRow = currentAbsRow
                    if fields.count > 1, let codeVal = Int(fields[1]) {
                        commandBlocks[idx].exitCode = codeVal
                    }
                    activeBlockIndex = nil
                }
            default:
                break
            }
        default:
            break
        }
    }

    private static func blankGrid(rows: Int, cols: Int) -> [[ZeroKitTerminalCell]] {
        Array(repeating: Array(repeating: ZeroKitTerminalCell(), count: cols), count: rows)
    }

    public static func ansi16Color(_ index: Int) -> SIMD4<Float> {
        switch index {
        case 0:  return SIMD4(0.11, 0.12, 0.15, 1.0)
        case 1:  return SIMD4(0.95, 0.36, 0.40, 1.0)
        case 2:  return SIMD4(0.26, 0.84, 0.52, 1.0)
        case 3:  return SIMD4(0.96, 0.78, 0.32, 1.0)
        case 4:  return SIMD4(0.36, 0.66, 0.99, 1.0)
        case 5:  return SIMD4(0.84, 0.48, 0.98, 1.0)
        case 6:  return SIMD4(0.32, 0.85, 0.92, 1.0)
        case 7:  return SIMD4(0.86, 0.88, 0.92, 1.0)
        case 8:  return SIMD4(0.42, 0.46, 0.54, 1.0)
        case 9:  return SIMD4(0.99, 0.48, 0.50, 1.0)
        case 10: return SIMD4(0.40, 0.94, 0.62, 1.0)
        case 11: return SIMD4(0.99, 0.88, 0.48, 1.0)
        case 12: return SIMD4(0.52, 0.78, 1.00, 1.0)
        case 13: return SIMD4(0.92, 0.62, 1.00, 1.0)
        case 14: return SIMD4(0.48, 0.93, 0.98, 1.0)
        default: return SIMD4(0.98, 0.99, 1.00, 1.0)
        }
    }

    public static func ansi256Color(_ index: Int) -> SIMD4<Float> {
        let i = min(255, max(0, index))
        if i < 16 { return ansi16Color(i) }
        if i >= 232 {
            let v = Float(8 + (i - 232) * 10) / 255.0
            return SIMD4(v, v, v, 1.0)
        }
        let n = i - 16
        let r = n / 36
        let g = (n % 36) / 6
        let b = n % 6
        func level(_ c: Int) -> Float { c == 0 ? 0.0 : Float(55 + c * 40) / 255.0 }
        return SIMD4(level(r), level(g), level(b), 1.0)
    }
}

// MARK: - Copy-and-Own Pure-Metal TerminalBlueprint

/// Production copy-and-own pure-Metal VT100 / xterm-256color / 24-bit TrueColor terminal blueprint.
/// - Coalesced background quads & styled glyph runs (orders of magnitude fewer draw calls than per-cell rendering)
/// - Bounded ring scrollback, `OSC 133` semantic command block gutters & exit badges
/// - Interactive local command simulator (`help`, `ls`, `git status`, `swift test`, `colors`, `zerokit verify`, `clear`)
/// - Keyboard input + built-in demo presets + clean `0 Hz` idle settle.
///
/// Copy into your project with `swift run zerokit add terminal <DestDir>`.
public final class TerminalBlueprint {
    public let emulator: ZeroKitTerminalEmulator
    public var scroll = ScrollAxisState()
    public var isAutoFollow: Bool = true
    public var activePreset: String = "agent"

    private var commandInput: String = ""
    private var cursorBlinkSec: Float = 0
    private var idleAfterInputSec: Float = 0
    private var lastGridRect: CGRect = .zero
    private var lastCellW: Float = 7.4
    private var lastLineH: Float = 18.0

    public init(cols: Int = 96, rows: Int = 26) {
        self.emulator = ZeroKitTerminalEmulator(cols: cols, rows: rows)
        loadPreset("agent")
    }

    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var active = false
        if scroll.step(dt: dt) { active = true }
        if !reduceMotion && idleAfterInputSec < 3.5 {
            idleAfterInputSec += dt
            cursorBlinkSec += dt
            active = true
        }
        return active
    }

    public func loadPreset(_ preset: String) {
        activePreset = preset
        commandInput = ""
        idleAfterInputSec = 0
        isAutoFollow = true
        emulator.reset()
        switch preset {
        case "colors":
            emulator.feed("\u{1B}]2;TrueColor & 256-Color Palette\u{07}")
            emulator.feed("\u{1B}]133;A\u{07}\u{1B}[1;36m~/ZeroKit\u{1B}[0m \u{1B}[32m$\u{1B}[0m colors\r\n\u{1B}]133;C\u{07}")
            emulator.feed("\u{1B}[1m16-Color ANSI:\u{1B}[0m ")
            for i in 0..<16 {
                emulator.feed("\u{1B}[48;5;\(i)m  \u{1B}[0m")
            }
            emulator.feed("\r\n\r\n\u{1B}[1m24-Bit TrueColor Gradient:\u{1B}[0m\r\n")
            for step in 0..<48 {
                let t = Double(step) / 47.0
                let r = Int((sin(t * 3.14159) * 200 + 55).rounded())
                let g = Int((sin((t + 0.33) * 3.14159) * 200 + 55).rounded())
                let b = Int((sin((t + 0.66) * 3.14159) * 200 + 55).rounded())
                emulator.feed("\u{1B}[48;2;\(r);\(g);\(b)m \u{1B}[0m")
            }
            emulator.feed("\r\n\r\n\u{1B}[2mRendered straight to Metal via coalesced cell runs.\u{1B}[0m\r\n\u{1B}]133;D;0\u{07}")
            emitPrompt()

        case "build":
            emulator.feed("\u{1B}]2;swift test — ZeroKit\u{07}")
            emulator.feed("\u{1B}]133;A\u{07}\u{1B}[1;36m~/ZeroKit\u{1B}[0m \u{1B}[32m$\u{1B}[0m swift test --parallel\r\n\u{1B}]133;C\u{07}")
            emulator.feed("\u{1B}[2m[1/4] Compiling ZeroKitCore (arm64-apple-macosx14.0)...\u{1B}[0m\r\n")
            emulator.feed("\u{1B}[2m[2/4] Compiling ZeroKitMac...\u{1B}[0m\r\n")
            emulator.feed("\u{1B}[2m[3/4] Compiling ZeroKitUI (20 copy-and-own blueprints)...\u{1B}[0m\r\n")
            emulator.feed("\u{1B}[32m✔\u{1B}[0m SurfaceMaterialTests (8/8) \u{1B}[2m3.1s\u{1B}[0m\r\n")
            emulator.feed("\u{1B}[32m✔\u{1B}[0m ZeroKitInteractionContractsTests (6/6) \u{1B}[2m1.2s\u{1B}[0m\r\n")
            emulator.feed("\u{1B}[32m✔\u{1B}[0m ZeroKitTests (118/118) \u{1B}[2m18.4s\u{1B}[0m\r\n")
            emulator.feed("\u{1B}[1;32mPASS\u{1B}[0m 0 failures · 0 warnings · 0 Hz idle verified\r\n\u{1B}]133;D;0\u{07}")
            emitPrompt()

        default: // "agent"
            emulator.feed("\u{1B}]2;ZeroKit Agent Terminal\u{07}\u{1B}]7;file://localhost/Volumes/M2/ZeroKit\u{07}")
            emulator.feed("\u{1B}]133;A\u{07}\u{1B}[1;36m~/ZeroKit\u{1B}[0m \u{1B}[32m$\u{1B}[0m swift run zerokit verify --json\r\n\u{1B}]133;C\u{07}")
            emulator.feed("{\r\n")
            emulator.feed("  \u{1B}[36m\"passed\"\u{1B}[0m: \u{1B}[1;32mtrue\u{1B}[0m,\r\n")
            emulator.feed("  \u{1B}[36m\"cpuEncodeMs\"\u{1B}[0m: \u{1B}[33m0.14\u{1B}[0m,\r\n")
            emulator.feed("  \u{1B}[36m\"ghostClicks\"\u{1B}[0m: \u{1B}[32m0\u{1B}[0m,\r\n")
            emulator.feed("  \u{1B}[36m\"idleHz\"\u{1B}[0m: \u{1B}[32m0\u{1B}[0m\r\n")
            emulator.feed("}\r\n\u{1B}]133;D;0\u{07}")
            emulator.feed("\u{1B}]133;A\u{07}\u{1B}[1;36m~/ZeroKit\u{1B}[0m \u{1B}[32m$\u{1B}[0m git status -sb\r\n\u{1B}]133;C\u{07}")
            emulator.feed("\u{1B}[1;34m## main...origin/main\u{1B}[0m\r\n")
            emulator.feed("\u{1B}[32mA\u{1B}[0m  Sources/ZeroKitBlocks/DiffViewerBlueprint.swift\r\n")
            emulator.feed("\u{1B}[32mA\u{1B}[0m  Sources/ZeroKitBlocks/TerminalBlueprint.swift\r\n\u{1B}]133;D;0\u{07}")
            emulator.feed("\u{1B}[2mType a command (help, ls, colors, swift test, clear) and press Return.\u{1B}[0m\r\n")
            emitPrompt()
        }
    }

    private func emitPrompt() {
        emulator.feed("\u{1B}]133;A\u{07}\u{1B}[1;36m~/ZeroKit\u{1B}[0m \u{1B}[32m$\u{1B}[0m ")
    }

    public func runCommand(_ raw: String) {
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        emulator.feed("\r\n\u{1B}]133;C\u{07}")
        var exitCode = 0
        switch cmd {
        case "":
            break
        case "help":
            emulator.feed("\u{1B}[1mBuilt-in commands:\u{1B}[0m help · ls · git status · swift test · colors · zerokit verify · clear\r\n")
        case "ls":
            emulator.feed("\u{1B}[36mSources/\u{1B}[0m  \u{1B}[36mTests/\u{1B}[0m  \u{1B}[36mExamples/\u{1B}[0m  \u{1B}[36mDocs/\u{1B}[0m  Package.swift  README.md\r\n")
        case "git status":
            emulator.feed("On branch \u{1B}[32mmain\u{1B}[0m — working tree clean\r\n")
        case "swift test":
            emulator.feed("\u{1B}[32m✔ Executed 118 tests, with 0 failures in 18.2s\u{1B}[0m\r\n")
        case "colors":
            loadPreset("colors")
            return
        case "zerokit verify":
            emulator.feed("\u{1B}[32m[PASS]\u{1B}[0m GPU encode 0.14 ms · 0 ghost clicks · AX tree verified · 0 Hz idle\r\n")
        case "clear":
            emulator.feed("\u{1B}[2J\u{1B}[H")
            emitPrompt()
            return
        default:
            if cmd.hasPrefix("echo ") {
                emulator.feed(String(cmd.dropFirst(5)) + "\r\n")
            } else {
                exitCode = 127
                emulator.feed("\u{1B}[31mzsh: command not found:\u{1B}[0m \(cmd)\r\n")
            }
        }
        emulator.feed("\u{1B}]133;D;\(exitCode)\u{07}")
        emitPrompt()
        isAutoFollow = true
        idleAfterInputSec = 0
    }

    public func draw(
        into ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        focusedID: String?
    ) {
        let pal = ctx.palette
        let pad: CGFloat = 14
        let snap = emulator.snapshot()

        // 1. Header bar
        let barRect = CGRect(x: rect.minX + pad, y: rect.minY + 8, width: max(200, rect.width - pad * 2), height: 36)
        ctx.addRect(barRect, radiusPt: ctx.themeRadius(10), fill: pal.surface, border: pal.border, borderWidthPt: 0.6, clipPt: rect, layer: .baseChrome)

        let titleStr = "\(snap.title) · \(snap.cols)×\(snap.rows) · \(snap.commandBlocks.count) OSC-133 blocks"
        let titleY = ctx.centeredTextOriginY(text: titleStr, centerYPt: barRect.midY, role: .semibold, sizePt: 11.5, applyTextScale: false)
        ctx.drawText(titleStr, xPt: Float(barRect.minX + 12), yPt: titleY, role: .semibold, sizePt: 11.5, color: pal.textPrimary, maxWidthPt: max(80, barRect.width - 280), clipPt: barRect, layer: .baseChrome, applyTextScale: false)

        let presets: [(String, String)] = [("agent", "Agent"), ("build", "Build"), ("colors", "256/RGB"), ("clear", "Clear")]
        var rx = barRect.maxX - 8
        for (pid, label) in presets.reversed() {
            let labelW = ctx.measureWidth(label, role: .medium, sizePt: 11, applyTextScale: true)
            let w: CGFloat = max(52, ceil(labelW) + 20)
            let r = CGRect(x: rx - w, y: barRect.minY + 5, width: w, height: 26)
            let hitID = "term_preset_\(pid)"
            let isSel = (activePreset == pid)
            ButtonAtom.draw(
                into: ctx,
                id: hitID,
                title: label,
                variant: isSel ? .primary : .secondary,
                cornerRadiusPt: 7,
                rectPt: r,
                isHovered: hoveredID == hitID,
                isPressed: ctx.pressedElementID == hitID,
                isFocused: focusedID == hitID,
                isSelected: isSel,
                fontSizePt: 11,
                clipPt: barRect,
                layer: .baseChrome,
                zOrder: 50
            )
            rx = r.minX - 5
        }

        // 2. Pure-Metal Terminal Canvas (adapts cleanly to Light Mode & Light historical eras like classic macOS Terminal.app!)
        let termRect = CGRect(x: rect.minX + pad, y: barRect.maxY + 10, width: max(200, rect.width - pad * 2), height: max(140, rect.maxY - barRect.maxY - 22))
        lastGridRect = termRect
        let termBg = pal.isLight ? pal.surface : SIMD4<Float>(0.055, 0.060, 0.075, 1.0)
        ctx.addRect(termRect, radiusPt: ctx.themeRadius(12), fill: termBg, border: pal.borderStrong, borderWidthPt: 0.75, clipPt: rect, layer: .baseChrome)
        ctx.registerHit(HitRegion(id: "term_canvas", rectPt: termRect, clipRectPt: rect, zOrder: 20, role: .textArea, label: "Pure-Metal VT100 Terminal", isFocused: focusedID == "term_canvas", cursor: .iBeam))

        let gridClip = termRect.insetBy(dx: 12, dy: 10)
        let fontSize: CGFloat = 12.0
        let cellW: Float = max(6.0, Float(ctx.atlas.measureWidth(text: "M", role: .mono, sizePt: fontSize)))
        let lineH: Float = 18.0
        lastCellW = cellW
        lastLineH = lineH

        let fitCols = max(24, Int(floor(Float(gridClip.width - 14) / cellW)))
        let fitRows = max(6, Int(floor(Float(gridClip.height) / lineH)))
        if abs(fitCols - snap.cols) >= 4 || abs(fitRows - snap.rows) >= 2 {
            emulator.resize(cols: fitCols, rows: fitRows)
        }

        let totalH = Float(snap.lines.count) * lineH + (snap.scrollbackCount > 0 ? 10 : 0)
        scroll.updateExtents(content: totalH, viewport: Float(gridClip.height))
        if isAutoFollow {
            scroll.offset = max(0, totalH - Float(gridClip.height))
        }

        let firstRow = max(0, Int(floor(scroll.offset / lineH)) - 1)
        let lastRow = min(snap.lines.count - 1, Int(ceil((scroll.offset + Float(gridClip.height)) / lineH)) + 1)

        // Map OSC 133 command block start rows for semantic gutter rails
        var blockByStartRow: [Int: ZeroKitTerminalCommandBlock] = [:]
        for b in snap.commandBlocks {
            blockByStartRow[b.promptAbsRow - snap.baseAbsRow] = b
        }

        if firstRow <= lastRow && !snap.lines.isEmpty {
            for rowIdx in firstRow...lastRow {
                let rowY = Float(gridClip.minY) + Float(rowIdx) * lineH - scroll.offset
                let row = snap.lines[rowIdx]

                // OSC 133 command block rail & exit code badge
                if let blk = blockByStartRow[rowIdx] {
                    let railColor = (blk.exitCode ?? 0) == 0 ? pal.good : pal.danger
                    let railR = CGRect(x: gridClip.minX - 6, y: CGFloat(rowY + 2), width: 2.5, height: CGFloat(lineH - 4))
                    ctx.addRect(railR, radiusPt: 1.2, fill: railColor, clipPt: termRect, layer: .baseChrome)
                    if let code = blk.exitCode {
                        let badgeR = CGRect(x: gridClip.maxX - 42, y: CGFloat(rowY + 1), width: 34, height: 15)
                        ctx.addRect(badgeR, radiusPt: 4, fill: SIMD4(railColor.x, railColor.y, railColor.z, 0.22), clipPt: gridClip, layer: .baseChrome)
                        ctx.drawText("✓ \(code)", xPt: Float(badgeR.minX + 5), yPt: rowY + 2.5, role: .monoMedium, sizePt: 9.5, color: railColor, clipPt: gridClip, layer: .baseChrome, applyTextScale: false)
                    }
                }

                // Pass A: Coalesced background runs
                var c = 0
                while c < row.count {
                    let cell = row[c]
                    let bg = cell.inverse ? cell.fg : cell.bg
                    if bg.w > 0.01 {
                        var runEnd = c + 1
                        while runEnd < row.count {
                            let nextCell = row[runEnd]
                            let nextBg = nextCell.inverse ? nextCell.fg : nextCell.bg
                            if nextBg == bg { runEnd += 1 } else { break }
                        }
                        let bgR = CGRect(
                            x: gridClip.minX + CGFloat(Float(c) * cellW),
                            y: CGFloat(rowY),
                            width: CGFloat(Float(runEnd - c) * cellW) + 0.5,
                            height: CGFloat(lineH)
                        )
                        ctx.addRect(bgR, radiusPt: 0, fill: bg, clipPt: gridClip, layer: .baseChrome)
                        c = runEnd
                    } else {
                        c += 1
                    }
                }

                // Pass B: Coalesced foreground text runs
                c = 0
                while c < row.count {
                    let cell = row[c]
                    if cell.char == " " && !cell.underline {
                        c += 1
                        continue
                    }
                    let resolvedFg: (ZeroKitTerminalCell) -> SIMD4<Float> = { cell in
                        if cell.inverse { return termBg }
                        if !pal.isLight { return cell.fg }
                        if cell.fg == ZeroKitTerminalCell.defaultFg { return pal.textPrimary }
                        // Deepen bright dark-theme ANSI hues for crisp WCAG contrast on Light Mode / Light-Era paper
                        let lum = 0.2126 * cell.fg.x + 0.7152 * cell.fg.y + 0.0722 * cell.fg.z
                        if lum > 0.42 {
                            let scale = max(0.32, 0.36 / max(lum, 0.01))
                            return SIMD4<Float>(cell.fg.x * scale, cell.fg.y * scale, cell.fg.z * scale, cell.fg.w)
                        }
                        return cell.fg
                    }
                    let fg = resolvedFg(cell)
                    let alpha: Float = cell.dim ? (pal.isLight ? 0.64 : 0.58) : 1.0
                    let role: FontRole = cell.bold ? .monoMedium : .mono
                    var runStr = cell.char
                    let startCol = c
                    c += 1
                    while c < row.count {
                        let nc = row[c]
                        let nfg = resolvedFg(nc)
                        let nRole: FontRole = nc.bold ? .monoMedium : .mono
                        if nfg == fg && nc.dim == cell.dim && nRole == role && nc.underline == cell.underline {
                            runStr += nc.char
                            c += 1
                        } else {
                            break
                        }
                    }
                    // Trim trailing spaces so we don't draw empty tail spans
                    while runStr.last == " " && !cell.underline { runStr.removeLast() }
                    if !runStr.isEmpty {
                        let xPt = Float(gridClip.minX) + Float(startCol) * cellW
                        ctx.drawText(runStr, xPt: xPt, yPt: rowY + 2, role: role, sizePt: fontSize, color: fg, opacity: alpha, clipPt: gridClip, layer: .baseChrome, applyTextScale: false)
                        if cell.underline {
                            let uR = CGRect(x: CGFloat(xPt), y: CGFloat(rowY + lineH - 2), width: CGFloat(Float(runStr.count) * cellW), height: 1)
                            ctx.addRect(uR, radiusPt: 0, fill: fg, opacity: alpha, clipPt: gridClip, layer: .baseChrome)
                        }
                    }
                }
            }
        }

        // Cursor block (settles solid at 0 Hz once idle)
        if snap.cursorVisible {
            let absCursorLine = snap.scrollbackCount + snap.cursorRow
            let cursorY = Float(gridClip.minY) + Float(absCursorLine) * lineH - scroll.offset
            let cursorX = Float(gridClip.minX) + Float(snap.cursorCol) * cellW
            let blinkOn = (idleAfterInputSec >= 3.5) || (Int(cursorBlinkSec * 2.0) % 2 == 0)
            if blinkOn && cursorY + lineH >= Float(gridClip.minY) && cursorY <= Float(gridClip.maxY) {
                let cR = CGRect(x: CGFloat(cursorX), y: CGFloat(cursorY + 1), width: CGFloat(cellW), height: CGFloat(lineH - 2))
                ctx.addRect(cR, radiusPt: 1.5, fill: SIMD4(pal.accent.x, pal.accent.y, pal.accent.z, 0.78), clipPt: gridClip, layer: .cardOverlays)
            }
        }

        // Scrollbar
        if totalH > Float(gridClip.height) + 4 {
            ctx.scrollbar(
                id: "sb_terminal",
                trackRect: CGRect(x: termRect.maxX - 8, y: termRect.minY + 8, width: 6, height: max(24, termRect.height - 16)),
                contentExtent: totalH,
                viewportExtent: Float(gridClip.height),
                scrollOffset: scroll.offset,
                isHovered: hoveredID == "sb_terminal",
                layer: .overlay
            )
        }
    }

    // MARK: - Interaction Handlers

    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("term_preset_") {
            let preset = String(id.dropFirst("term_preset_".count))
            if preset == "clear" {
                emulator.feed("\u{1B}[2J\u{1B}[H")
                emitPrompt()
                commandInput = ""
                idleAfterInputSec = 0
            } else {
                loadPreset(preset)
            }
            return true
        }
        return false
    }

    public func handleScroll(deltaYPt: Float, isMomentum: Bool = false) {
        if !isMomentum {
            scroll.applyDirectDelta(-deltaYPt, allowOverscroll: false)
            let maxOff = max(0, scroll.contentExtent - scroll.viewportExtent)
            isAutoFollow = (maxOff - scroll.offset) <= 12
        }
    }

    public func handleKeyDown(keyCode: UInt16, characters: String?, command: Bool) -> Bool {
        guard !command else { return false }
        idleAfterInputSec = 0
        if keyCode == 36 || keyCode == 76 { // Return / Enter
            let cmd = commandInput
            commandInput = ""
            runCommand(cmd)
            return true
        }
        if keyCode == 51 { // Backspace
            if !commandInput.isEmpty {
                commandInput.removeLast()
                emulator.feed("\u{08} \u{08}")
            }
            return true
        }
        if let chars = characters, !chars.isEmpty {
            let filtered = chars.filter { $0.asciiValue.map { $0 >= 0x20 && $0 != 0x7F } ?? true }
            if !filtered.isEmpty {
                commandInput += filtered
                emulator.feed(filtered)
                isAutoFollow = true
                return true
            }
        }
        return false
    }
}
