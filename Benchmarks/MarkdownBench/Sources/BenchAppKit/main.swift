import AppKit
import BenchShared
import Foundation
import QuartzCore

private final class FlippedBoxView: NSView {
    override var isFlipped: Bool { true }
}

/// Apple-engineer-grade `NSTableCellView`:
/// - ZERO Auto Layout constraints (`layout()` positions all subviews directly in O(1) with zero Cassowary solver thrash)
/// - Flipped container so code headers sit at top (`y: 0`), single shared text-width geometry function
/// - Receives pre-cached `NSAttributedString` from `AppKitBenchRunner`'s bounded LRU cache (never re-parses Markdown or re-highlights code on cell reuse!)
/// - Paired with `tableView(_:heightOfRow:)` backed by pixel-aligned cached CoreText/NSAttributedString heights (`usesAutomaticRowHeights = false`)
@MainActor
final class AppKitMarkdownCell: NSTableCellView {
    private let box = FlippedBoxView()
    private let quoteBar = NSView()
    private let codeHeader = FlippedBoxView()
    private let codeLangLabel = NSTextField(labelWithString: "")
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    private let label = NSTextField(wrappingLabelWithString: "")

    private var currentKind: BenchBlockKind = .paragraph

    override var isFlipped: Bool { true }

    /// Single source of truth for wrapping text width used by BOTH `AppKitMarkdownStyleCache` measurement and `layout()`.
    static func textWidth(forColumnWidth colWidth: CGFloat, kind: BenchBlockKind) -> CGFloat {
        let boxW = max(40.0, colWidth - 40.0)
        let leadX: CGFloat = (kind == .quote) ? 20.0 : 12.0
        return max(20.0, boxW - leadX - 12.0)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        box.wantsLayer = true
        box.layer?.cornerRadius = 10

        quoteBar.wantsLayer = true
        quoteBar.layer?.cornerRadius = 1.5
        quoteBar.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.75).cgColor
        quoteBar.isHidden = true

        codeHeader.wantsLayer = true
        codeHeader.layer?.backgroundColor = NSColor(srgbRed: 0.10, green: 0.108, blue: 0.135, alpha: 0.95).cgColor
        codeHeader.isHidden = true

        codeLangLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        codeLangLabel.textColor = NSColor(white: 0.56, alpha: 1)

        copyButton.bezelStyle = .inline
        copyButton.font = .systemFont(ofSize: 10, weight: .medium)

        codeHeader.addSubview(codeLangLabel)
        codeHeader.addSubview(copyButton)

        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.drawsBackground = false
        label.isBordered = false
        label.isEditable = false
        label.allowsEditingTextAttributes = true

        addSubview(box)
        box.addSubview(quoteBar)
        box.addSubview(codeHeader)
        box.addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(block: BenchBlock, attributed: NSAttributedString, colWidth: CGFloat) {
        currentKind = block.kind
        label.preferredMaxLayoutWidth = Self.textWidth(forColumnWidth: colWidth, kind: block.kind)
        quoteBar.isHidden = true
        codeHeader.isHidden = true
        box.layer?.borderWidth = 0
        box.layer?.borderColor = nil

        switch block.kind {
        case .h1, .h2, .h3:
            box.layer?.backgroundColor = NSColor.clear.cgColor
        case .codeBlock:
            box.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.075, blue: 0.095, alpha: 0.96).cgColor
            box.layer?.borderWidth = 0.75
            box.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
            codeHeader.isHidden = false
            codeLangLabel.stringValue = block.lang.isEmpty ? "Code" : block.lang
        case .quote:
            box.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.045).cgColor
            quoteBar.isHidden = false
        case .divider:
            box.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.12).cgColor
        default:
            box.layer?.backgroundColor = NSColor.clear.cgColor
        }
        label.attributedStringValue = attributed
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let b = bounds
        let boxRect = NSRect(x: 20, y: 4, width: max(40, b.width - 40), height: max(4, b.height - 8))
        box.frame = boxRect

        let isCode = (currentKind == .codeBlock)
        let isQuote = (currentKind == .quote)
        let headerH: CGFloat = isCode ? 28 : 0
        if isCode {
            codeHeader.frame = NSRect(x: 0, y: 0, width: boxRect.width, height: headerH)
            codeLangLabel.frame = NSRect(x: 12, y: 6, width: max(40, boxRect.width - 78), height: 16)
            copyButton.frame = NSRect(x: max(12, boxRect.width - 58), y: 5, width: 48, height: 18)
        }
        if isQuote {
            quoteBar.frame = NSRect(x: 8, y: 6, width: 3, height: max(4, boxRect.height - 12))
        }
        let leadX: CGFloat = isQuote ? 20 : 12
        let topY: CGFloat = isCode ? (headerH + 8) : 6
        let textW = Self.textWidth(forColumnWidth: b.width, kind: currentKind)
        if abs(label.preferredMaxLayoutWidth - textW) > 0.25 {
            label.preferredMaxLayoutWidth = textW
        }
        label.frame = NSRect(
            x: leadX,
            y: topY,
            width: textW,
            height: max(4, boxRect.height - topY - 8)
        )
    }
}

/// Shared Markdown styling & height engine backed by bounded caches so AppKit never re-parses
/// or re-measures blocks needlessly during scrubbing or live resize.
@MainActor
final class AppKitMarkdownStyleCache {
    private static let syntaxKeywords: Set<String> = [
        "if", "else", "elif", "for", "while", "in", "of", "let", "var", "const", "mut", "fn", "func", "function", "def",
        "return", "struct", "class", "enum", "interface", "type", "protocol", "extension", "trait", "impl", "mod", "pub", "use",
        "public", "private", "protected", "internal", "fileprivate", "static", "readonly", "override", "final", "abstract",
        "import", "export", "from", "as", "new", "delete", "typeof", "instanceof", "extends", "implements", "this", "self", "Self", "super",
        "async", "await", "yield", "try", "catch", "finally", "throw", "throws", "rethrows", "break", "continue", "default", "switch", "case", "match", "guard", "where", "with", "lambda", "pass", "and", "or", "not", "is",
        "string", "number", "boolean", "undefined", "unknown", "any", "never", "void", "null", "nil", "None", "true", "false", "True", "False",
        "float", "float2", "float3", "float4", "half", "half4", "int", "uint", "bool", "kernel", "vertex", "fragment", "device", "constant", "thread"
    ]

    private let attrCache = NSCache<NSNumber, NSAttributedString>()
    private var exactHeightCache: [Int: CGFloat] = [:]
    private var suppliedHeightCache: [Int: CGFloat] = [:]
    private var cachedWidthKey: Int = -1

    private let h1Font = NSFont.systemFont(ofSize: 20, weight: .bold)
    private let h2Font = NSFont.systemFont(ofSize: 16, weight: .bold)
    private let h3Font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    private let bodyFont = NSFont.systemFont(ofSize: 13)
    private let quoteFont = NSFontManager.shared.convert(NSFont.systemFont(ofSize: 12.5), toHaveTrait: .italicFontMask)
    private let codeFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    private let boldFontCache: [CGFloat: NSFont] = [
        20: .systemFont(ofSize: 20, weight: .bold),
        16: .systemFont(ofSize: 16, weight: .bold),
        13.5: .systemFont(ofSize: 13.5, weight: .bold),
        13: .systemFont(ofSize: 13, weight: .bold),
        12.5: .systemFont(ofSize: 12.5, weight: .bold)
    ]
    private let monoInlineFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
    private let h3Color = NSColor(srgbRed: 0.36, green: 0.65, blue: 1.0, alpha: 1)
    private let bodyColor = NSColor(white: 0.78, alpha: 1)
    private let quoteColor = NSColor(white: 0.72, alpha: 1)
    private let codeFg = NSColor(srgbRed: 0.54, green: 0.84, blue: 1.0, alpha: 1)
    private let codeBg = NSColor(white: 1.0, alpha: 0.095)
    private let linkFg = NSColor(srgbRed: 0.36, green: 0.65, blue: 1.0, alpha: 1)

    init() {
        attrCache.countLimit = 2048
        exactHeightCache.reserveCapacity(4096)
        suppliedHeightCache.reserveCapacity(4096)
    }

    func attributedString(for row: Int, block: BenchBlock, doc: BenchMarkdownDoc) -> NSAttributedString {
        let key = NSNumber(value: row)
        if let hit = attrCache.object(forKey: key) {
            return hit
        }
        let text = doc.decodeBlock(row)
        let built: NSAttributedString
        switch block.kind {
        case .h1:
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            built = styleInlineMarkdown(clean, baseFont: h1Font, baseColor: .white)
        case .h2:
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            built = styleInlineMarkdown(clean, baseFont: h2Font, baseColor: .white)
        case .h3:
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            built = styleInlineMarkdown(clean, baseFont: h3Font, baseColor: h3Color)
        case .codeBlock:
            built = syntaxHighlightCode(text)
        case .quote:
            let clean = String(text.drop(while: { $0 == ">" || $0 == " " }))
            built = styleInlineMarkdown(clean, baseFont: quoteFont, baseColor: quoteColor)
        case .divider:
            built = NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 2)])
        default:
            built = styleInlineMarkdown(text, baseFont: bodyFont, baseColor: bodyColor)
        }
        attrCache.setObject(built, forKey: key)
        return built
    }

    private func syncWidthKey(for colWidth: CGFloat) {
        // Backing-pixel-aligned key (0.5 pt resolution) so wrapping boundaries are never smeared across widths
        let widthKey = Int((colWidth * 2.0).rounded())
        if widthKey != cachedWidthKey {
            exactHeightCache.removeAll(keepingCapacity: true)
            cachedWidthKey = widthKey
        }
    }

    private func estimatedHeight(block: BenchBlock, textW: CGFloat) -> CGFloat {
        if block.kind == .divider { return 18 }
        let charsPerLine = max(24.0, Double(textW) / (block.kind == .codeBlock ? 7.0 : 7.4))
        let estLines = max(Double(block.lineCount), ceil(Double(block.byteLength) / charsPerLine))
        let h: CGFloat
        switch block.kind {
        case .h1: h = CGFloat(estLines * 26.0 + 24.0)
        case .h2: h = CGFloat(estLines * 22.0 + 22.0)
        case .h3: h = CGFloat(estLines * 19.0 + 20.0)
        case .codeBlock: h = CGFloat(Double(max(1, block.lineCount)) * 15.5 + 52.0)
        default: h = CGFloat(estLines * 18.0 + 22.0)
        }
        return max(24, ceil(h))
    }

    /// O(1) cached height lookup for `NSTableViewDelegate.tableView(_:heightOfRow:)`.
    /// Never accesses `NSTableView` geometry; returns exact cached height when reconciled, or fast O(1) estimate otherwise.
    func rowHeightForDelegate(row: Int, block: BenchBlock, colWidth: CGFloat) -> CGFloat {
        syncWidthKey(for: colWidth)
        if let exact = exactHeightCache[row] {
            suppliedHeightCache[row] = exact
            return exact
        }
        let textW = AppKitMarkdownCell.textWidth(forColumnWidth: colWidth, kind: block.kind)
        let est = estimatedHeight(block: block, textW: textW)
        if suppliedHeightCache.count < 8192 {
            suppliedHeightCache[row] = est
        }
        return est
    }

    /// Measures exact `NSAttributedString.boundingRect` for visible rows outside `heightOfRow:` and returns
    /// only the subset of row indices whose measured height actually changed from what `NSTableView` last received.
    func reconcileExactHeights(rows: Range<Int>, doc: BenchMarkdownDoc, colWidth: CGFloat) -> IndexSet {
        syncWidthKey(for: colWidth)
        var changed = IndexSet()
        for row in rows where row >= 0 && row < doc.blocks.count {
            let block = doc.blocks[row]
            let exact: CGFloat
            if let hit = exactHeightCache[row] {
                exact = hit
            } else if block.kind == .divider {
                exact = 18
                exactHeightCache[row] = exact
            } else {
                let textW = AppKitMarkdownCell.textWidth(forColumnWidth: colWidth, kind: block.kind)
                let attr = attributedString(for: row, block: block, doc: doc)
                let rect = attr.boundingRect(
                    with: NSSize(width: textW, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                )
                let chromePad: CGFloat = (block.kind == .codeBlock) ? 52 : 24
                exact = max(24, ceil(rect.height) + chromePad)
                if exactHeightCache.count >= 4096 {
                    exactHeightCache.removeAll(keepingCapacity: true)
                }
                exactHeightCache[row] = exact
            }
            let prev = suppliedHeightCache[row]
            if prev == nil || abs((prev ?? 0) - exact) > 0.5 {
                suppliedHeightCache[row] = exact
                changed.insert(row)
            }
        }
        return changed
    }

    private func styleInlineMarkdown(_ text: String, baseFont: NSFont, baseColor: NSColor) -> NSAttributedString {
        // Fast path when no inline markdown syntax characters appear
        if !text.contains("*") && !text.contains("`") && !text.contains("[") && !text.contains("_") {
            return NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor])
        }
        guard let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor])
        }
        let out = NSMutableAttributedString(string: "")
        let boldFont = boldFontCache[baseFont.pointSize] ?? NSFont.systemFont(ofSize: baseFont.pointSize, weight: .bold)
        let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
        for run in parsed.runs {
            let str = String(parsed[run.range].characters)
            var attrs: [NSAttributedString.Key: Any] = [.font: baseFont, .foregroundColor: baseColor]
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) {
                    attrs[.font] = monoInlineFont
                    attrs[.foregroundColor] = codeFg
                    attrs[.backgroundColor] = codeBg
                } else if intent.contains(.stronglyEmphasized) {
                    attrs[.font] = boldFont
                    attrs[.foregroundColor] = NSColor.white
                } else if intent.contains(.emphasized) {
                    attrs[.font] = italicFont
                }
            }
            if run.link != nil {
                attrs[.foregroundColor] = linkFg
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            out.append(NSAttributedString(string: str, attributes: attrs))
        }
        return out
    }

    private func syntaxHighlightCode(_ code: String) -> NSAttributedString {
        let kwCol = NSColor(srgbRed: 0.98, green: 0.42, blue: 0.56, alpha: 1)
        let typeCol = NSColor(srgbRed: 0.42, green: 0.78, blue: 1.0, alpha: 1)
        let callCol = NSColor(srgbRed: 0.44, green: 0.88, blue: 0.62, alpha: 1)
        let strCol = NSColor(srgbRed: 0.98, green: 0.70, blue: 0.38, alpha: 1)
        let numCol = NSColor(srgbRed: 0.74, green: 0.58, blue: 1.0, alpha: 1)
        let commentCol = NSColor(white: 0.52, alpha: 1)
        let identCol = NSColor(white: 0.92, alpha: 1)
        let punctCol = NSColor(white: 0.72, alpha: 1)

        let out = NSMutableAttributedString()
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        for (li, rawLine) in lines.enumerated() {
            if li > 0 { out.append(NSAttributedString(string: "\n", attributes: [.font: codeFont])) }
            let chars = Array(rawLine)
            let n = chars.count
            var i = 0
            while i < n {
                let ch = chars[i]
                if (ch == "/" && i + 1 < n && chars[i + 1] == "/") || ch == "#" {
                    out.append(NSAttributedString(string: String(chars[i..<n]), attributes: [.font: codeFont, .foregroundColor: commentCol]))
                    break
                }
                if ch == "\"" || ch == "'" || ch == "`" {
                    let q = ch
                    var j = i + 1
                    while j < n {
                        if chars[j] == "\\" && j + 1 < n { j += 2; continue }
                        if chars[j] == q { j += 1; break }
                        j += 1
                    }
                    out.append(NSAttributedString(string: String(chars[i..<j]), attributes: [.font: codeFont, .foregroundColor: strCol]))
                    i = j
                    continue
                }
                if ch.isNumber {
                    var j = i + 1
                    while j < n && (chars[j].isNumber || chars[j] == "." || chars[j] == "_" || chars[j] == "x") { j += 1 }
                    out.append(NSAttributedString(string: String(chars[i..<j]), attributes: [.font: codeFont, .foregroundColor: numCol]))
                    i = j
                    continue
                }
                if ch.isLetter || ch == "_" {
                    var j = i + 1
                    while j < n && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                    let word = String(chars[i..<j])
                    let col: NSColor
                    if Self.syntaxKeywords.contains(word) { col = kwCol }
                    else if j < n && chars[j] == "(" { col = callCol }
                    else if word.first?.isUppercase == true { col = typeCol }
                    else { col = identCol }
                    out.append(NSAttributedString(string: word, attributes: [.font: codeFont, .foregroundColor: col]))
                    i = j
                    continue
                }
                var j = i + 1
                while j < n && !chars[j].isLetter && !chars[j].isNumber && chars[j] != "_" && chars[j] != "\"" && chars[j] != "'" && chars[j] != "`" && chars[j] != "#" && !(chars[j] == "/" && j + 1 < n && chars[j + 1] == "/") {
                    j += 1
                }
                out.append(NSAttributedString(string: String(chars[i..<j]), attributes: [.font: codeFont, .foregroundColor: punctCol]))
                i = j
            }
        }
        return out
    }
}

@MainActor
final class AppKitBenchRunner: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let processStart = CACurrentMediaTime()
    private let fixtureURL: URL
    private let outputJSON: URL?
    private let stageConfig = BenchTelemetry.windowStageConfig()
    private var doc: BenchMarkdownDoc?
    private let styleCache = AppKitMarkdownStyleCache()
    private var window: NSWindow?
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private var displayLink: CADisplayLink?
    private var currentContentWidth: CGFloat = 1120

    private enum Phase { case scrub, resize, settle }
    private var phase: Phase = .scrub
    private var phaseStart: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var scrubIntervals: [Double] = []
    private var scrubWork: [Double] = []
    private var scrubCPUWork: [Double] = []
    private var resizeIntervals: [Double] = []
    private var resizeWork: [Double] = []
    private var resizeCPUWork: [Double] = []
    private var vsyncMs: Double = 16.667
    private var scrubDur: Double = 0
    private var resizeDur: Double = 0
    private var firstFrameMs: Double = 0
    private var peakMiB: Double = 0
    private var searchMatches: Int = 0
    private var searchMs: Double = 0
    private var tickIndex: Int = 0
    private var blankFrames: Int = 0

    private let teleports: [Float] = [
        0.0, 0.99, 0.12, 0.87, 0.50, 0.995, 0.03, 0.94,
        0.25, 0.78, 0.36, 0.64, 0.01, 0.97, 0.44, 0.56
    ]

    init(fixtureURL: URL, outputJSON: URL?) {
        self.fixtureURL = fixtureURL
        self.outputJSON = outputJSON
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let loaded = try BenchMarkdownDoc(fileURL: fixtureURL)
            self.doc = loaded

            let initW = stageConfig.frame?.width ?? 1120
            let initH = stageConfig.frame?.height ?? 760
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: initW, height: initH),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "MarkdownBench — AppKit (Tuned Manual Layout)"
            win.appearance = NSAppearance(named: .darkAqua)
            win.backgroundColor = NSColor(srgbRed: 0.055, green: 0.060, blue: 0.075, alpha: 1)

            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("md"))
            col.width = max(200, initW - 16)
            col.minWidth = 200
            col.maxWidth = 4000
            col.resizingMask = .autoresizingMask
            tableView.addTableColumn(col)
            tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            tableView.headerView = nil
            tableView.backgroundColor = NSColor(srgbRed: 0.055, green: 0.060, blue: 0.075, alpha: 1)
            // Apple-engineer-grade AppKit: disable Auto Layout automatic row heights & supply cached O(1) heights!
            tableView.usesAutomaticRowHeights = false
            tableView.rowHeight = 64
            tableView.intercellSpacing = .zero
            tableView.selectionHighlightStyle = .none
            tableView.dataSource = self
            tableView.delegate = self

            scrollView.documentView = tableView
            scrollView.hasVerticalScroller = true
            scrollView.drawsBackground = true
            scrollView.backgroundColor = NSColor(srgbRed: 0.055, green: 0.060, blue: 0.075, alpha: 1)
            win.contentView = scrollView
            self.window = win

            if let stageFrame = stageConfig.frame {
                win.setFrame(stageFrame, display: false, animate: false)
            } else {
                win.center()
            }
            win.orderFrontRegardless()
            if !stageConfig.skipActivate {
                win.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            currentContentWidth = max(200, scrollView.contentSize.width > 0 ? scrollView.contentSize.width : initW)
            tableView.tableColumns.first?.width = currentContentWidth
            tableView.reloadData()
            if let loadedDoc = doc { reconcileVisibleRowHeights(doc: loadedDoc) }
            tableView.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            firstFrameMs = (CACurrentMediaTime() - processStart) * 1000.0
            peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB())

            phase = .scrub
            phaseStart = CACurrentMediaTime()
            lastTick = phaseStart
            let dl = scrollView.displayLink(target: self, selector: #selector(onVSync(_:)))
            dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            if let fps = win.screen?.maximumFramesPerSecond, fps > 0 { vsyncMs = 1000.0 / Double(fps) }
            dl.add(to: .main, forMode: .common)
            self.displayLink = dl
        } catch {
            fputs("BenchAppKit error: \(error)\n", stderr)
            exit(1)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { doc?.blocks.count ?? 0 }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let doc, row >= 0 && row < doc.blocks.count else { return 48 }
        // Never touch tableView.bounds inside heightOfRow: (per Apple NSTableViewDelegate docs)
        return styleCache.rowHeightForDelegate(row: row, block: doc.blocks[row], colWidth: currentContentWidth)
    }

    private func reconcileVisibleRowHeights(doc: BenchMarkdownDoc) {
        let vis = tableView.rows(in: tableView.visibleRect)
        guard vis.location != NSNotFound, vis.length > 0 else { return }
        let changed = styleCache.reconcileExactHeights(rows: vis.location..<NSMaxRange(vis), doc: doc, colWidth: currentContentWidth)
        if !changed.isEmpty {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                ctx.allowsImplicitAnimation = false
                tableView.noteHeightOfRows(withIndexesChanged: changed)
            }
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let doc, row >= 0 && row < doc.blocks.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("md_cell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? AppKitMarkdownCell) ?? {
            let c = AppKitMarkdownCell(frame: .zero)
            c.identifier = id
            return c
        }()
        let block = doc.blocks[row]
        let attr = styleCache.attributedString(for: row, block: block, doc: doc)
        cell.configure(block: block, attributed: attr, colWidth: currentContentWidth)
        return cell
    }

    @objc private func onVSync(_ link: CADisplayLink) {
        guard let doc, let win = window else { return }
        let now = CACurrentMediaTime()
        let dtMs = (now - lastTick) * 1000.0
        lastTick = now
        tickIndex += 1
        if tickIndex % 15 == 0 { peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB()) }

        switch phase {
        case .scrub:
            let elapsed = now - phaseStart
            if tickIndex > 1 { scrubIntervals.append(dtMs) }
            if elapsed >= 3.0 {
                scrubDur = elapsed
                phase = .resize
                phaseStart = now
                lastTick = now
                tickIndex = 0
                return
            }
            let frac: Float = (elapsed < 1.5) ? Float(0.5 - 0.5 * cos(elapsed * 4.2)) : teleports[max(0, Int((elapsed - 1.5) / 0.033333)) % teleports.count]
            let w0 = CACurrentMediaTime()
            let c0 = BenchTelemetry.threadCPUTimeMs()
            let targetRow = min(max(0, doc.blocks.count - 1), Int(frac * Float(max(1, doc.blocks.count - 1))))
            tableView.scrollRowToVisible(targetRow)
            reconcileVisibleRowHeights(doc: doc)
            tableView.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            scrubWork.append((CACurrentMediaTime() - w0) * 1000.0)
            scrubCPUWork.append(max(0.0, BenchTelemetry.threadCPUTimeMs() - c0))
            if tableView.rows(in: tableView.visibleRect).length == 0 { blankFrames += 1 }

        case .resize:
            let elapsed = now - phaseStart
            if tickIndex > 1 { resizeIntervals.append(dtMs) }
            if elapsed >= 3.0 {
                resizeDur = elapsed
                let f = win.frame
                let baseW = stageConfig.frame?.width ?? 1120
                let baseH = stageConfig.frame?.height ?? 760
                win.setFrame(NSRect(x: stageConfig.frame?.minX ?? f.minX, y: stageConfig.frame?.minY ?? f.minY, width: baseW, height: baseH), display: true, animate: false)
                let (hits, ms) = doc.searchASCIIICase("pageCache")
                searchMatches = hits.count
                searchMs = ms
                peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB())
                link.invalidate()
                displayLink = nil
                phase = .settle
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.finishAndExit()
                }
                return
            }
            let wave = 0.5 - 0.5 * cos(elapsed * 3.4)
            let targetW = round(stageConfig.resizeMinW + wave * (stageConfig.resizeMaxW - stageConfig.resizeMinW))
            let f = win.frame
            let baseH = stageConfig.frame?.height ?? 760
            let w0 = CACurrentMediaTime()
            let c0 = BenchTelemetry.threadCPUTimeMs()
            win.setFrame(NSRect(x: stageConfig.frame?.minX ?? f.minX, y: stageConfig.frame?.minY ?? f.minY, width: targetW, height: baseH), display: true, animate: false)
            currentContentWidth = max(200, scrollView.contentSize.width)
            tableView.tableColumns.first?.width = currentContentWidth
            reconcileVisibleRowHeights(doc: doc)
            tableView.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            resizeWork.append((CACurrentMediaTime() - w0) * 1000.0)
            resizeCPUWork.append(max(0.0, BenchTelemetry.threadCPUTimeMs() - c0))

        case .settle:
            break
        }
    }

    private func finishAndExit() {
        guard let doc else { exit(1) }
        let settled = BenchTelemetry.physicalFootprintMiB()
        let report = BenchRunReport(
            framework: "AppKit (Tuned)",
            fixturePath: fixtureURL.path,
            fixtureBytes: doc.rawUTF8.count,
            blockCount: doc.blocks.count,
            coldOpenToFirstFrameMs: firstFrameMs,
            indexMs: doc.indexMs,
            scrubPhase: FrameStats.compute(intervalsMs: scrubIntervals, workMs: scrubWork, cpuWorkMs: scrubCPUWork, durationSec: scrubDur, vsyncMs: vsyncMs),
            blankFrames: blankFrames,
            resizePhase: FrameStats.compute(intervalsMs: resizeIntervals, workMs: resizeWork, cpuWorkMs: resizeCPUWork, durationSec: resizeDur, vsyncMs: vsyncMs),
            searchMatches: searchMatches,
            searchMs: searchMs,
            nsViewCount: BenchTelemetry.countNSViews(in: window),
            peakFootprintMiB: max(peakMiB, settled),
            settledFootprintMiB: settled
        )
        BenchTelemetry.writeReport(report, to: outputJSON)
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let (fileURL, outURL) = BenchTelemetry.parseArgs()
    let app = NSApplication.shared
    let runner = AppKitBenchRunner(fixtureURL: fileURL, outputJSON: outURL)
    app.delegate = runner
    app.setActivationPolicy(.regular)
    app.run()
}
