import AppKit
import BenchShared
import Foundation
import QuartzCore

@MainActor
final class AppKitMarkdownCell: NSTableCellView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let box = NSView()
    private let quoteBar = NSView()
    private let codeHeader = NSView()
    private let codeLangLabel = NSTextField(labelWithString: "")
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    private var labelTopConstraint: NSLayoutConstraint!
    private var labelLeadingConstraint: NSLayoutConstraint!
    private var codeHeaderHeightConstraint: NSLayoutConstraint!

    private static let syntaxKeywords: Set<String> = [
        "if", "else", "elif", "for", "while", "in", "of", "let", "var", "const", "mut", "fn", "func", "function", "def",
        "return", "struct", "class", "enum", "interface", "type", "protocol", "extension", "trait", "impl", "mod", "pub", "use",
        "public", "private", "protected", "internal", "fileprivate", "static", "readonly", "override", "final", "abstract",
        "import", "export", "from", "as", "new", "delete", "typeof", "instanceof", "extends", "implements", "this", "self", "Self", "super",
        "async", "await", "yield", "try", "catch", "finally", "throw", "throws", "rethrows", "break", "continue", "default", "switch", "case", "match", "guard", "where", "with", "lambda", "pass", "and", "or", "not", "is",
        "string", "number", "boolean", "undefined", "unknown", "any", "never", "void", "null", "nil", "None", "true", "false", "True", "False",
        "float", "float2", "float3", "float4", "half", "half4", "int", "uint", "bool", "kernel", "vertex", "fragment", "device", "constant", "thread"
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.translatesAutoresizingMaskIntoConstraints = false

        quoteBar.wantsLayer = true
        quoteBar.layer?.cornerRadius = 1.5
        quoteBar.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.75).cgColor
        quoteBar.translatesAutoresizingMaskIntoConstraints = false
        quoteBar.isHidden = true

        codeHeader.wantsLayer = true
        codeHeader.layer?.backgroundColor = NSColor(srgbRed: 0.10, green: 0.108, blue: 0.135, alpha: 0.95).cgColor
        codeHeader.translatesAutoresizingMaskIntoConstraints = false
        codeHeader.isHidden = true

        codeLangLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        codeLangLabel.textColor = NSColor(white: 0.56, alpha: 1)
        codeLangLabel.translatesAutoresizingMaskIntoConstraints = false

        copyButton.bezelStyle = .inline
        copyButton.font = .systemFont(ofSize: 10, weight: .medium)
        copyButton.translatesAutoresizingMaskIntoConstraints = false

        codeHeader.addSubview(codeLangLabel)
        codeHeader.addSubview(copyButton)

        label.translatesAutoresizingMaskIntoConstraints = false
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

        codeHeaderHeightConstraint = codeHeader.heightAnchor.constraint(equalToConstant: 0)
        labelTopConstraint = label.topAnchor.constraint(equalTo: codeHeader.bottomAnchor, constant: 6)
        labelLeadingConstraint = label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12)

        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            box.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            box.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            box.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),

            quoteBar.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            quoteBar.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            quoteBar.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
            quoteBar.widthAnchor.constraint(equalToConstant: 3),

            codeHeader.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            codeHeader.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            codeHeader.topAnchor.constraint(equalTo: box.topAnchor),
            codeHeaderHeightConstraint,

            codeLangLabel.leadingAnchor.constraint(equalTo: codeHeader.leadingAnchor, constant: 12),
            codeLangLabel.centerYAnchor.constraint(equalTo: codeHeader.centerYAnchor),
            copyButton.trailingAnchor.constraint(equalTo: codeHeader.trailingAnchor, constant: -10),
            copyButton.centerYAnchor.constraint(equalTo: codeHeader.centerYAnchor),

            labelLeadingConstraint,
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            labelTopConstraint,
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func styleInlineMarkdown(_ text: String, baseFont: NSFont, baseColor: NSColor) -> NSAttributedString {
        guard let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor])
        }
        let out = NSMutableAttributedString(string: "")
        let boldFont = NSFont.systemFont(ofSize: baseFont.pointSize, weight: .bold)
        let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
        let monoFont = NSFont.monospacedSystemFont(ofSize: max(10, baseFont.pointSize - 1), weight: .medium)
        let codeFg = NSColor(srgbRed: 0.54, green: 0.84, blue: 1.0, alpha: 1)
        let codeBg = NSColor(white: 1.0, alpha: 0.095)
        let linkFg = NSColor(srgbRed: 0.36, green: 0.65, blue: 1.0, alpha: 1)

        for run in parsed.runs {
            let str = String(parsed[run.range].characters)
            var attrs: [NSAttributedString.Key: Any] = [.font: baseFont, .foregroundColor: baseColor]
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) {
                    attrs[.font] = monoFont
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

    private static func syntaxHighlightCode(_ code: String, fontSize: CGFloat) -> NSAttributedString {
        let mono = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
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
            if li > 0 { out.append(NSAttributedString(string: "\n", attributes: [.font: mono])) }
            let chars = Array(rawLine)
            let n = chars.count
            var i = 0
            while i < n {
                let ch = chars[i]
                if (ch == "/" && i + 1 < n && chars[i + 1] == "/") || ch == "#" {
                    out.append(NSAttributedString(string: String(chars[i..<n]), attributes: [.font: mono, .foregroundColor: commentCol]))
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
                    out.append(NSAttributedString(string: String(chars[i..<j]), attributes: [.font: mono, .foregroundColor: strCol]))
                    i = j
                    continue
                }
                if ch.isNumber {
                    var j = i + 1
                    while j < n && (chars[j].isNumber || chars[j] == "." || chars[j] == "_" || chars[j] == "x") { j += 1 }
                    out.append(NSAttributedString(string: String(chars[i..<j]), attributes: [.font: mono, .foregroundColor: numCol]))
                    i = j
                    continue
                }
                if ch.isLetter || ch == "_" {
                    var j = i + 1
                    while j < n && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                    let word = String(chars[i..<j])
                    let col: NSColor
                    if syntaxKeywords.contains(word) { col = kwCol }
                    else if j < n && chars[j] == "(" { col = callCol }
                    else if word.first?.isUppercase == true { col = typeCol }
                    else { col = identCol }
                    out.append(NSAttributedString(string: word, attributes: [.font: mono, .foregroundColor: col]))
                    i = j
                    continue
                }
                var j = i + 1
                while j < n && !chars[j].isLetter && !chars[j].isNumber && chars[j] != "_" && chars[j] != "\"" && chars[j] != "'" && chars[j] != "`" && chars[j] != "#" && !(chars[j] == "/" && j + 1 < n && chars[j + 1] == "/") {
                    j += 1
                }
                out.append(NSAttributedString(string: String(chars[i..<j]), attributes: [.font: mono, .foregroundColor: punctCol]))
                i = j
            }
        }
        return out
    }

    func updateColumnWidth(_ colWidth: CGFloat) {
        label.preferredMaxLayoutWidth = max(180, colWidth - 68)
    }

    func configure(block: BenchBlock, text: String, colWidth: CGFloat) {
        let effectiveW = max(180, colWidth - 68)
        label.preferredMaxLayoutWidth = effectiveW
        quoteBar.isHidden = true
        codeHeader.isHidden = true
        codeHeaderHeightConstraint.constant = 0
        labelTopConstraint.constant = 6
        labelLeadingConstraint.constant = 12
        box.layer?.borderWidth = 0
        box.layer?.borderColor = nil

        switch block.kind {
        case .h1:
            box.layer?.backgroundColor = NSColor.clear.cgColor
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            label.attributedStringValue = Self.styleInlineMarkdown(clean, baseFont: .systemFont(ofSize: 20, weight: .bold), baseColor: .white)
        case .h2:
            box.layer?.backgroundColor = NSColor.clear.cgColor
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            label.attributedStringValue = Self.styleInlineMarkdown(clean, baseFont: .systemFont(ofSize: 16, weight: .bold), baseColor: .white)
        case .h3:
            box.layer?.backgroundColor = NSColor.clear.cgColor
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            label.attributedStringValue = Self.styleInlineMarkdown(clean, baseFont: .systemFont(ofSize: 13.5, weight: .semibold), baseColor: NSColor(srgbRed: 0.36, green: 0.65, blue: 1.0, alpha: 1))
        case .codeBlock:
            box.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.075, blue: 0.095, alpha: 0.96).cgColor
            box.layer?.borderWidth = 0.75
            box.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
            codeHeader.isHidden = false
            codeHeaderHeightConstraint.constant = 28
            codeLangLabel.stringValue = block.lang.isEmpty ? "Code" : block.lang
            labelTopConstraint.constant = 8
            label.attributedStringValue = Self.syntaxHighlightCode(text, fontSize: 11.5)
        case .quote:
            box.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.045).cgColor
            quoteBar.isHidden = false
            labelLeadingConstraint.constant = 20
            let clean = String(text.drop(while: { $0 == ">" || $0 == " " }))
            let italicBase = NSFontManager.shared.convert(NSFont.systemFont(ofSize: 12.5), toHaveTrait: .italicFontMask)
            label.attributedStringValue = Self.styleInlineMarkdown(clean, baseFont: italicBase, baseColor: NSColor(white: 0.72, alpha: 1))
        case .divider:
            box.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.12).cgColor
            label.attributedStringValue = NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 2)])
        default:
            box.layer?.backgroundColor = NSColor.clear.cgColor
            label.attributedStringValue = Self.styleInlineMarkdown(text, baseFont: .systemFont(ofSize: 13), baseColor: NSColor(white: 0.78, alpha: 1))
        }
    }
}

@MainActor
final class AppKitBenchRunner: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let processStart = CACurrentMediaTime()
    private let fixtureURL: URL
    private let outputJSON: URL?
    private let stageConfig = BenchTelemetry.windowStageConfig()
    private var doc: BenchMarkdownDoc?
    private var window: NSWindow?
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private var displayLink: CADisplayLink?

    private enum Phase { case scrub, resize, settle }
    private var phase: Phase = .scrub
    private var phaseStart: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var scrubIntervals: [Double] = []
    private var scrubWork: [Double] = []
    private var resizeIntervals: [Double] = []
    private var resizeWork: [Double] = []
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
            win.title = "MarkdownBench — AppKit"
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
            tableView.usesAutomaticRowHeights = true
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
            tableView.reloadData()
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

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let doc else { return nil }
        let id = NSUserInterfaceItemIdentifier("md_cell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? AppKitMarkdownCell) ?? {
            let c = AppKitMarkdownCell(frame: .zero)
            c.identifier = id
            return c
        }()
        cell.configure(block: doc.blocks[row], text: doc.decodeBlock(row), colWidth: tableView.bounds.width)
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
            if elapsed >= 3.0 {
                scrubDur = elapsed
                phase = .resize
                phaseStart = now
                lastTick = now
                tickIndex = 0
                return
            }
            if tickIndex > 1 { scrubIntervals.append(dtMs) }
            let frac: Float = (elapsed < 1.5) ? Float(0.5 - 0.5 * cos(elapsed * 4.2)) : teleports[max(0, Int((elapsed - 1.5) / 0.033333)) % teleports.count]
            let w0 = CACurrentMediaTime()
            let targetRow = min(max(0, doc.blocks.count - 1), Int(frac * Float(max(1, doc.blocks.count - 1))))
            tableView.scrollRowToVisible(targetRow)
            tableView.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            scrubWork.append((CACurrentMediaTime() - w0) * 1000.0)
            if tableView.rows(in: tableView.visibleRect).length == 0 { blankFrames += 1 }

        case .resize:
            let elapsed = now - phaseStart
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
            if tickIndex > 1 { resizeIntervals.append(dtMs) }
            let targetW = round(stageConfig.resizeMinW + wave * (stageConfig.resizeMaxW - stageConfig.resizeMinW))
            let f = win.frame
            let baseH = stageConfig.frame?.height ?? 760
            let w0 = CACurrentMediaTime()
            win.setFrame(NSRect(x: stageConfig.frame?.minX ?? f.minX, y: stageConfig.frame?.minY ?? f.minY, width: targetW, height: baseH), display: true, animate: false)
            let colW = max(200, scrollView.contentSize.width)
            tableView.tableColumns.first?.width = colW
            // Update visible row wrap widths and invalidate only visible row heights (standard NSTableView resize pattern)
            let vis = tableView.rows(in: tableView.visibleRect)
            if vis.location != NSNotFound && vis.length > 0 {
                let visRange = vis.location..<NSMaxRange(vis)
                for r in visRange {
                    if let c = tableView.view(atColumn: 0, row: r, makeIfNecessary: false) as? AppKitMarkdownCell {
                        c.updateColumnWidth(colW)
                    }
                }
                tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: visRange))
            }
            tableView.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            resizeWork.append((CACurrentMediaTime() - w0) * 1000.0)

        case .settle:
            break
        }
    }

    private func finishAndExit() {
        guard let doc else { exit(1) }
        let settled = BenchTelemetry.physicalFootprintMiB()
        let report = BenchRunReport(
            framework: "AppKit",
            fixturePath: fixtureURL.path,
            fixtureBytes: doc.rawUTF8.count,
            blockCount: doc.blocks.count,
            coldOpenToFirstFrameMs: firstFrameMs,
            indexMs: doc.indexMs,
            scrubPhase: FrameStats.compute(intervalsMs: scrubIntervals, workMs: scrubWork, durationSec: scrubDur, vsyncMs: vsyncMs),
            blankFrames: blankFrames,
            resizePhase: FrameStats.compute(intervalsMs: resizeIntervals, workMs: resizeWork, durationSec: resizeDur, vsyncMs: vsyncMs),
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
